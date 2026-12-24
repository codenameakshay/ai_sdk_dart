import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

ConversationMessage _user(String id, String text) => ConversationMessage(
  id: id,
  role: ConversationRole.user,
  parts: [TextPart(id: '$id-text', text: text)],
);

/// An answer that was saved while it streamed, with a tool that ran.
ConversationMessage _half(
  String id, {
  ConversationMessageStatus status = ConversationMessageStatus.streaming,
}) => ConversationMessage(
  id: id,
  role: ConversationRole.assistant,
  status: status,
  metadata: const {'model': 'm'},
  extra: const {'rating': 1},
  parts: [
    TextPart(id: '$id-text', text: 'Let me'),
    ToolCallPart(
      id: '$id-part',
      callId: '$id-call',
      name: 'book',
      arguments: const {'seat': 4},
    ),
    if (status == ConversationMessageStatus.pendingApproval)
      ApprovalPart(
        id: '$id-approval',
        approvalId: '$id-approval',
        callId: '$id-call',
        status: ApprovalStatus.pending,
      ),
  ],
);

Conversation _chat(List<ConversationMessage> messages) =>
    Conversation(id: 'chat', messages: messages, metadata: const {'v': 1});

void main() {
  late MockLanguageModelV4 model;
  late int bookings;

  ConversationBackend local(Conversation initial) => LocalConversationBackend(
    agent: ToolLoopAgent(
      model: model,
      maxSteps: 3,
      tools: {
        'book': tool<Map<String, dynamic>, String>(
          inputSchema: jsonSchema({'type': 'object'}),
          approvalPolicy: ToolApprovalPolicy.always,
          execute: (_, _) async => 'booking ${++bookings}',
        ),
      },
    ),
    initial: initial,
  );
  ConversationBackend remote(Conversation initial) => RemoteConversationBackend(
    transport: RemoteConversationTransport(
      endpoint: Uri.parse('https://chat.test'),
    ),
    initial: initial,
  );

  setUp(() {
    bookings = 0;
    model = MockLanguageModelV4(
      responses: [
        [mockText('Hi again.')],
      ],
    );
  });

  for (final (name, make) in [('local', local), ('remote', remote)]) {
    for (final restores in [false, true]) {
      test(
        'an answer that was saved while it streamed is a stopped one in a '
        '$name backend, ${restores ? 'restored' : 'from the start'}',
        () async {
          // Saved twice: an older turn was cut off in the same way.
          final saved = _chat([
            _user('u1', 'Book'),
            _half('a1'),
            _user('u2', 'Again'),
            _half('a2'),
          ]);
          final before = ConversationCodec.encode(saved);
          final backend = make(restores ? _chat(const []) : saved);
          final chat = ConversationChatController(
            ConversationController(backend),
          );
          addTearDown(chat.dispose);
          if (restores) {
            await backend.restore(before);
            await pumpUntil(() => chat.messages.isNotEmpty);
          }
          expect(chat.status, ChatStatus.ready);
          expect(chat.error, isNull);
          expect(backend.conversation.messages.map((m) => m.status), [
            ConversationMessageStatus.complete,
            ConversationMessageStatus.interrupted,
            ConversationMessageStatus.complete,
            ConversationMessageStatus.interrupted,
          ]);
          // Nothing else of it changes, and the app's own copy stays as it was.
          final shown = ConversationCodec.encode(backend.conversation);
          for (final message in shown['messages'] as List) {
            if ((message as Map)['role'] == 'assistant') {
              message['status'] = 'streaming';
            }
          }
          expect(shown, before);
          expect(ConversationCodec.encode(saved), before);
        },
      );
    }

    test('a question that was saved can still be answered in a $name '
        'backend', () {
      final chat = ConversationChatController(
        ConversationController(
          make(
            _chat([
              _user('u1', 'Book'),
              _half('a1', status: ConversationMessageStatus.pendingApproval),
            ]),
          ),
        ),
      );
      addTearDown(chat.dispose);
      expect(chat.status, ChatStatus.awaitingApproval);
      expect(chat.pendingApprovalRequests, hasLength(1));
    });
  }

  test('the chat goes on after a saved half answer, and the model hears that '
      'its tool may have run', () async {
    final chat = ConversationChatController(
      ConversationController(local(_chat([_user('u1', 'Book'), _half('a1')]))),
    );
    addTearDown(chat.dispose);
    await chat.sendText('And now?');
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(chat.messages.last.text, 'Hi again.');
    final results = model.streamCalls.single.prompt.messages
        .expand((message) => message.content)
        .whereType<LanguageModelV4ToolResultPart>();
    expect(
      (results.single.output as ToolResultOutputText).text,
      contains('It is not known whether it ran'),
    );
    expect(bookings, 0);
  });
}
