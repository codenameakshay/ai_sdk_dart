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

  Future<HttpClientResponse> fromPage(String? origin, String method) async {
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}/chat'),
    );
    if (origin != null) request.headers.set('origin', origin);
    request.headers.contentType = ContentType.json;
    if (method == 'POST') {
      request.write(
        jsonEncode({
          'messages': [
            {
              'id': 'u',
              'role': 'user',
              'parts': [
                {'type': 'text', 'text': 'Hi'},
              ],
            },
          ],
        }),
      );
    }
    final response = await request.close();
    await response.drain<void>();
    return response;
  }

  for (final origin in [
    'http://localhost:5173',
    'http://127.0.0.1:8080',
    'http://[::1]:3000',
  ]) {
    test('lets a page on $origin in', () async {
      final preflight = await fromPage(origin, 'OPTIONS');
      expect(preflight.statusCode, HttpStatus.noContent);
      final answer = await fromPage(origin, 'POST');
      expect(answer.statusCode, HttpStatus.ok);
      for (final MapEntry(:key, :value) in {
        'access-control-allow-origin': origin,
        'vary': 'origin',
        'access-control-expose-headers': 'x-vercel-ai-ui-message-stream',
      }.entries) {
        expect(preflight.headers.value(key), value);
        expect(answer.headers.value(key), value);
      }
      expect(
        preflight.headers.value('access-control-allow-methods'),
        contains('POST'),
      );
    });
  }

  for (final origin in [
    'https://evil.test',
    'http://localhost.evil.test',
    'http://127.0.0.1.evil.test:8080',
    'null',
    // Forms that a URL parser reads as the host `localhost`.
    'file://localhost',
    '//localhost',
    r'http://localhost\@evil.test',
    'http://local%68ost',
  ]) {
    test('keeps a page on $origin out', () async {
      for (final method in ['OPTIONS', 'POST']) {
        final response = await fromPage(origin, method);
        expect(response.statusCode, HttpStatus.forbidden, reason: method);
        expect(response.headers.value('access-control-allow-origin'), isNull);
        expect(response.headers.value('vary'), 'origin');
      }
    });
  }

  test('refuses a request with two Origin headers', () async {
    // HttpClient would join them into one line.
    final socket = await Socket.connect('127.0.0.1', server.port);
    addTearDown(socket.destroy);
    socket.write(
      'POST /chat HTTP/1.1\r\nhost: chat.test\r\nconnection: close\r\n'
      'origin: http://localhost\r\norigin: https://evil.test\r\n'
      'content-length: 0\r\n\r\n',
    );
    final answer = await utf8
        .decodeStream(socket)
        .timeout(const Duration(seconds: 5));
    expect(answer, startsWith('HTTP/1.1 403'));
    expect(answer, isNot(contains('access-control-allow-origin')));
  });

  test('answers an app that is not a web page', () async {
    final response = await fromPage(null, 'POST');
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.value('access-control-allow-origin'), isNull);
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
