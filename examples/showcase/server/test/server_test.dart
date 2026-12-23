import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:http/http.dart' as http;
import 'package:showcase_server/server.dart';
import 'package:test/test.dart';

const _token = 'a-token-of-the-test';

/// Asks for the calendar when the question names it, breaks on "fail", and
/// otherwise says who it is.
class _FakeModel extends LanguageModelV4 {
  _FakeModel(this.modelId);
  @override
  final String modelId;
  @override
  String get provider => 'fake';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnsupportedError('stream only');

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(stream: _answer(options));

  Stream<LanguageModelV4StreamPart> _answer(
    LanguageModelV4CallOptions options,
  ) async* {
    final last = options.prompt.messages.last;
    final question = last.content
        .whereType<LanguageModelV4TextPart>()
        .map((part) => part.text)
        .join();
    if (question.contains('fail')) {
      throw AiApiCallError(
        'refused',
        statusCode: 529,
        responseBody: 'You asked: $question',
        url: 'https://provider.test/?key=provider-key',
      );
    }
    if (question.contains('calendar')) {
      yield const StreamPartToolCall(
        toolCall: LanguageModelV4ToolCallPart(
          toolCallId: 'call',
          toolName: 'add_to_calendar',
          input: {
            'events': [
              {'day': 'Saturday', 'time': '10:00', 'title': 'Ribeira Square'},
              {'day': 'Sunday', 'time': '11:00', 'title': 'Clérigos Tower'},
            ],
          },
        ),
      );
      yield const StreamPartFinish(
        finishReason: LanguageModelV4FinishReason.toolCalls,
      );
      return;
    }
    yield const StreamPartTextStart(id: 't');
    yield StreamPartTextDelta(id: 't', delta: 'I am $modelId');
    yield const StreamPartTextEnd(id: 't');
    yield const StreamPartFinish(
      finishReason: LanguageModelV4FinishReason.stop,
    );
  }
}

void main() {
  late HttpServer server;
  late Uri url;
  final log = <String>[];

  setUp(() async {
    log.clear();
    server = await startShowcaseServer(
      models: {'claude': _FakeModel('c'), 'gemini': _FakeModel('g')},
      token: _token,
      port: 0,
      log: log.add,
    );
    url = Uri.parse('http://127.0.0.1:${server.port}/chat');
  });
  tearDown(() => server.close(force: true));

  Stream<Conversation> send(Conversation chat, {String model = 'claude'}) {
    final transport = RemoteConversationTransport(
      endpoint: url,
      authHeaders: () => {
        'authorization': 'Bearer $_token',
        modelHeader: model,
      },
    );
    addTearDown(transport.dispose);
    return transport.send(chat);
  }

  Future<http.Response> post({Map<String, String> headers = const {}}) =>
      http.post(
        url,
        headers: {'content-type': 'application/json', ...headers},
        body: jsonEncode({
          'messages': [
            {
              'id': 'u',
              'role': 'user',
              'parts': [
                {'type': 'text', 'text': 'Hello'},
              ],
            },
          ],
        }),
      );

  test('listens on this machine only', () {
    expect(server.address, InternetAddress.loopbackIPv4);
  });

  test('refuses a request without the token', () async {
    expect((await post()).statusCode, 401);
    expect(
      (await post(headers: {'authorization': 'Bearer wrong'})).statusCode,
      401,
    );
    expect(
      (await post(headers: {'authorization': 'Bearer $_token'})).statusCode,
      200,
    );
  });

  test('refuses to start with a short token', () {
    expect(
      startShowcaseServer(models: const {}, token: 'short', port: 0),
      throwsArgumentError,
    );
  });

  test('refuses to start with a short secret', () {
    expect(
      startShowcaseServer(
        models: const {},
        token: _token,
        secret: 'short',
        port: 0,
      ),
      throwsArgumentError,
    );
  });

  test('refuses a page from another site, and serves a local one', () async {
    final auth = {'authorization': 'Bearer $_token'};
    final foreign = await post(
      headers: {...auth, 'origin': 'https://other.test'},
    );
    expect(foreign.statusCode, 403);
    final local = await post(
      headers: {...auth, 'origin': 'http://localhost:5000'},
    );
    expect(local.statusCode, 200);
    expect(
      local.headers['access-control-allow-origin'],
      'http://localhost:5000',
    );
  });

  test('the header picks the model', () async {
    for (final (name, id) in [('claude', 'c'), ('gemini', 'g')]) {
      final chat = await send(_ask('Hello'), model: name).last;
      expect(_text(chat), 'I am $id');
      expect(chat.messages.last.metadata['model'], id);
    }
    final unknown = await post(
      headers: {'authorization': 'Bearer $_token', modelHeader: 'other'},
    );
    expect(unknown.statusCode, 400);
  });

  test('adds events only after approval, also when the model has changed '
      'since', () async {
    final asked = await send(_ask('Add it to my calendar')).last;
    expect(
      asked.messages.last.status,
      ConversationMessageStatus.pendingApproval,
    );
    expect(asked.messages.last.parts.whereType<ToolResultPart>(), isEmpty);

    final approved = await send(
      _decide(asked, ApprovalStatus.approved),
      model: 'gemini',
    ).last;
    expect(
      approved.messages.last.parts.whereType<ToolResultPart>().single.output,
      {'calendar': 'Sample calendar', 'added': 2},
    );
    expect(_text(approved), 'I am g');
  });

  test('a denied call adds nothing', () async {
    final asked = await send(_ask('Add it to my calendar')).last;
    final denied = await send(_decide(asked, ApprovalStatus.rejected)).last;
    final result = denied.messages.last.parts
        .whereType<ToolResultPart>()
        .single;
    expect(result.outputKind, 'execution_denied');
  });

  test('an error reaches neither the client nor the log in detail', () async {
    final chat = await send(_ask('Please fail with my secret')).last;
    expect(
      chat.messages.last.metadata['error'],
      'The model did not answer. Try again in a moment.',
    );
    expect(log, isNotEmpty);
    expect(log.join(), contains('529'));
    expect(log.join(), isNot(matches('secret|provider-key')));
  });
}

Conversation _ask(String text) => Conversation(
  id: 'trip',
  messages: [
    ConversationMessage(
      id: 'user',
      role: ConversationRole.user,
      parts: [TextPart(id: 'text', text: text)],
    ),
  ],
);

String _text(Conversation chat) => chat.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join();

Conversation _decide(Conversation chat, ApprovalStatus status) {
  final last = chat.messages.last;
  return Conversation(
    id: chat.id,
    messages: [
      ...chat.messages.take(chat.messages.length - 1),
      ConversationMessage(
        id: last.id,
        role: last.role,
        parts: [
          for (final part in last.parts)
            if (part is ApprovalPart)
              ApprovalPart(
                id: part.id,
                callId: part.callId,
                approvalId: part.approvalId,
                status: status,
              )
            else
              part,
        ],
      ),
    ],
  );
}
