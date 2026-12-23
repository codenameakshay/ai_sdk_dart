import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final _chat = Conversation(
  id: 'chat-1',
  messages: [
    ConversationMessage(
      id: 'u',
      role: ConversationRole.user,
      parts: [TextPart(id: 'p', text: 'Hello')],
    ),
  ],
);

void main() {
  late List<Map<String, dynamic>> bodies;

  RemoteConversationTransport transport(
    FutureOr<Map<String, Object?>> Function(Conversation conversation)? body, {
    Map<String, String> Function()? authHeaders,
  }) {
    bodies = [];
    return RemoteConversationTransport(
      endpoint: Uri.parse('https://example.com/chat'),
      body: body,
      authHeaders: authHeaders,
      client: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          'data: {"type":"start","messageId":"a"}\n\n'
          'data: {"type":"finish"}\n\ndata: [DONE]\n\n',
          200,
          headers: {
            'content-type': 'text/event-stream',
            'x-vercel-ai-ui-message-stream': 'v1',
          },
        );
      }),
    );
  }

  test('a request has only the messages by default', () async {
    await transport(null).send(_chat).drain<void>();
    expect(bodies.single.keys, ['messages']);
  });

  test('a request has the fields that body returns', () async {
    var calls = 0;
    final remote = transport(
      (conversation) async => {'id': conversation.id, 'call': ++calls},
    );
    await remote.send(_chat).drain<void>();
    await remote.send(_chat).drain<void>();
    expect(bodies.map((body) => (body['id'], body['call'])), [
      ('chat-1', 1),
      ('chat-1', 2),
    ]);
    expect(bodies.last['messages'], hasLength(1));
  });

  test('an error of body arrives on the stream and sends nothing', () async {
    var signIns = 0;
    final failing = <FutureOr<Map<String, Object?>> Function(Conversation)>[
      (_) => throw StateError('no choice'),
      (_) async => throw StateError('no choice'),
    ];
    for (final body in failing) {
      final remote = transport(
        body,
        authHeaders: () {
          signIns++;
          return const {};
        },
      );
      await expectLater(remote.send(_chat).drain<void>(), throwsStateError);
      expect(bodies, isEmpty);
    }
    expect(signIns, 0);
  });

  test('body cannot replace the messages', () async {
    await expectLater(
      transport((_) => {'messages': const []}).send(_chat).drain<void>(),
      throwsArgumentError,
    );
    expect(bodies, isEmpty);
  });
}
