import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:test/test.dart';

import '../bin/server.dart' as fixture;

void main() {
  late HttpServer server;

  setUp(() async {
    server = await fixture.startRemoteBackendServer(port: 0);
  });

  tearDown(() => server.close(force: true));

  test(
    'serves a validated SSE response through RemoteConversationTransport',
    () async {
      final transport = RemoteConversationTransport(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat'),
      );
      addTearDown(transport.dispose);
      final snapshots = await transport
          .send(
            Conversation(
              id: 'example-chat',
              messages: [
                ConversationMessage(
                  id: 'user-1',
                  role: ConversationRole.user,
                  parts: [TextPart(id: 'user-part', text: 'Say hello.')],
                ),
              ],
            ),
          )
          .toList();
      expect(
        snapshots.last.messages.last.status,
        ConversationMessageStatus.complete,
      );
      expect(
        snapshots.last.messages.last.parts.whereType<TextPart>().single.text,
        'Hello from the trusted backend.',
      );
    },
  );

  test('a second turn keeps the reply to the first', () async {
    final transport = RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    addTearDown(transport.dispose);
    ConversationMessage user(String id) => ConversationMessage(
      id: id,
      role: ConversationRole.user,
      parts: [TextPart(id: '$id-part', text: 'Say hello.')],
    );
    final first = await transport
        .send(Conversation(id: 'example-chat', messages: [user('user-1')]))
        .last;
    final second = await transport
        .send(
          Conversation(
            id: 'example-chat',
            messages: [...first.messages, user('user-2')],
          ),
        )
        .last;
    expect(second.messages.map((message) => message.role), [
      ConversationRole.user,
      ConversationRole.assistant,
      ConversationRole.user,
      ConversationRole.assistant,
    ]);
  });

  test('rejects malformed bodies with an explicit JSON error', () async {
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.postUrl(
      Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'messages': [
          {'role': 'user'},
        ],
      }),
    );
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();

    expect(response.statusCode, HttpStatus.badRequest);
    expect(jsonDecode(body), {
      'error': 'Invalid request: messages[0] needs a string "id".',
    });
  });

  test('answers CORS preflight requests for browser development', () async {
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.openUrl(
      'OPTIONS',
      Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    final response = await request.close();

    expect(response.statusCode, HttpStatus.noContent);
    expect(response.headers.value('access-control-allow-origin'), '*');
    expect(
      response.headers.value('access-control-allow-methods'),
      contains('POST'),
    );
    expect(
      response.headers.value('access-control-expose-headers'),
      'x-vercel-ai-ui-message-stream',
    );
  });

  test('survives invalid UTF-8 and serves the next valid request', () async {
    final client = HttpClient();
    addTearDown(client.close);
    final invalid = await client.postUrl(
      Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    invalid.headers.contentType = ContentType.json;
    invalid.add([0xc3, 0x28]);
    final invalidResponse = await invalid.close();
    expect(invalidResponse.statusCode, HttpStatus.badRequest);
    await invalidResponse.drain<void>();

    final transport = RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    addTearDown(transport.dispose);
    final snapshots = await transport
        .send(
          Conversation(
            id: 'after-invalid',
            messages: [
              ConversationMessage(
                id: 'user-1',
                role: ConversationRole.user,
                parts: [TextPart(id: 'user-part', text: 'hello')],
              ),
            ],
          ),
        )
        .toList();
    expect(
      snapshots.last.messages.last.status,
      ConversationMessageStatus.complete,
    );
  });

  /// Sends one turn, and answers each approval request with [approve].
  Future<ConversationMessage> ask(
    String text, {
    bool? approve,
    Map<String, String> headers = const {},
  }) async {
    final transport = RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat'),
      headers: headers,
    );
    addTearDown(transport.dispose);
    final question = ConversationMessage(
      id: 'user-1',
      role: ConversationRole.user,
      parts: [TextPart(id: 'user-part', text: text)],
    );
    final answer =
        (await transport
                .send(Conversation(id: 'chat', messages: [question]))
                .last)
            .messages
            .last;
    if (approve == null) return answer;
    expect(answer.status, ConversationMessageStatus.pendingApproval);
    final answered = ConversationMessage(
      id: answer.id,
      role: answer.role,
      parts: [
        for (final part in answer.parts)
          if (part is ApprovalPart)
            ApprovalPart(
              id: part.id,
              callId: part.callId,
              approvalId: part.approvalId,
              status: approve
                  ? ApprovalStatus.approved
                  : ApprovalStatus.rejected,
            )
          else
            part,
      ],
    );
    return (await transport
            .send(Conversation(id: 'chat', messages: [question, answered]))
            .last)
        .messages
        .last;
  }

  String textOf(ConversationMessage message) =>
      message.parts.whereType<TextPart>().map((part) => part.text).join('|');

  test('runs a tool and answers from its result', () async {
    final answer = await ask('Show my notes');
    final result = answer.parts.whereType<ToolResultPart>().single;
    expect((result.output as Map)['notes'], hasLength(2));
    expect(textOf(answer), startsWith('Done: {"notes":'));
    expect(answer.metadata['outputTokens'], 14);
  });

  test('deletes a note only after approval', () async {
    final denied = await ask('Please delete a note', approve: false);
    expect(textOf(denied), contains('The user denied this tool call.'));
    final approved = await ask('Please delete a note', approve: true);
    expect(textOf(approved), endsWith('Done: {"deleted":"Shopping"}'));
    final again = await ask('Please delete a note', approve: true);
    expect(textOf(again), endsWith('It did not work: There is no such note.'));
  });

  test('streams reasoning, and hides why a run failed', () async {
    final thought = await ask('Think first');
    expect(thought.parts.whereType<ReasoningPart>().single.text, 'A greeting.');
    final failed = await ask('Please fail');
    expect(failed.status, ConversationMessageStatus.failed);
    expect(failed.metadata['error'], 'An error occurred.');
  });

  test('asks for the token when one is set', () async {
    await server.close(force: true);
    server = await fixture.startRemoteBackendServer(port: 0, token: 't');
    await expectLater(ask('Hi'), throwsA(isA<RemoteProtocolException>()));
    final answer = await ask('Hi', headers: {'authorization': 'Bearer t'});
    expect(answer.status, ConversationMessageStatus.complete);
  });

  test('chooses the model from the provider key', () {
    expect(fixture.modelFrom({}), isNull);
    expect(
      fixture.modelFrom({'ANTHROPIC_API_KEY': 'x'})!.modelId,
      'claude-haiku-5-5',
    );
    expect(
      fixture.modelFrom({'GOOGLE_API_KEY': 'x'})!.modelId,
      'gemini-3.5-flash-lite',
    );
  });
}
