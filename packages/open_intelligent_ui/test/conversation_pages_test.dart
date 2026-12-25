import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui_chat/src/tool_call.dart' show toolCallsOf;

const _page =
    r'root = Col([Input($name), Text("Hi " + $name)])'
    '\n'
    r'$name = "Ana"';

ConversationMessage _user(String id) => ConversationMessage(
  id: id,
  role: ConversationRole.user,
  parts: [TextPart(id: '$id-text', text: 'Hello')],
);

ConversationMessage _answer(
  String id, {
  ConversationMessageStatus status = ConversationMessageStatus.complete,
  ApprovalStatus? approval,
}) => ConversationMessage(
  id: id,
  role: ConversationRole.assistant,
  status: status,
  parts: [
    TextPart(id: '$id-page', text: _page),
    if (approval != null) ...[
      ToolCallPart(
        id: '$id-call',
        callId: 'c1-$id',
        name: 'book',
        arguments: const {},
      ),
      ApprovalPart(
        id: '$id-approval',
        approvalId: 'ask-$id',
        callId: 'c1-$id',
        status: approval,
      ),
    ],
  ],
);

Conversation _chat(String id, ConversationMessage answer) =>
    Conversation(id: id, messages: [_user('message-1'), answer]);

Future<ConversationChatController> _pump(
  WidgetTester tester,
  Conversation initial, {
  List<LanguageModelV4ContentPart> response = const [],
  bool savesFail = false,
}) async {
  final controller = ConversationChatController(
    ConversationController(
      (savesFail ? _NoSaves.new : LocalConversationBackend.new)(
        agent: ToolLoopAgent(
          model: MockLanguageModelV4(response: response),
          tools: {
            'book': tool(
              inputSchema: jsonSchema(const {'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, _) async => 'booked',
            ),
          },
        ),
        initial: initial,
      ),
    ),
  );
  final chat = OpenUiChat(controller: controller, send: (_) async {});
  addTearDown(() {
    chat.dispose();
    controller.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ChatMessageList(
          controller: controller,
          chatMessageBuilder: chat.buildMessage,
        ),
      ),
    ),
  );
  await tester.enterText(find.byType(TextField), 'Bob');
  await tester.pump();
  expect(find.text('Hi Bob'), findsOneWidget);
  return controller;
}

/// Waits for [done] on the real event loop.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

class _NoSaves extends LocalConversationBackend {
  _NoSaves({required super.agent, required super.initial});

  @override
  Future<void> updateMessage(ConversationMessage message) async =>
      throw StateError('The disk is full.');
}

void main() {
  for (final (name, id, throughBackend) in [
    ('another chat', 'chat-2', false),
    ('another chat, restored in the backend,', 'chat-2', true),
    ('an older state of the chat', 'chat-1', false),
  ]) {
    testWidgets('$name with the same message ids starts from its own state', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        _chat('chat-1', _answer('message-2')),
      );
      final conversation = controller.conversationController;
      final saved = ConversationCodec.encode(_chat(id, _answer('message-2')));
      await tester.runAsync(
        () => throughBackend
            ? conversation.backend.restore(saved)
            : conversation.restore(saved),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hi Bob'), findsNothing);
      expect(find.text('Hi Ana'), findsOneWidget);
    });
  }

  testWidgets('a retried answer does not start from the state of the failed '
      'one', (tester) async {
    final controller = await _pump(
      tester,
      _chat(
        'chat',
        _answer('message-2', status: ConversationMessageStatus.failed),
      ),
      response: [mockText(_page)],
    );
    await tester.runAsync(controller.conversationController.retryLastTurn);
    await _until(tester, () => controller.status == ChatStatus.ready);
    await tester.pumpAndSettle();
    expect(find.text('Hi Ana'), findsOneWidget);
  });

  for (final savesFail in [false, true]) {
    testWidgets('a page keeps its state when the answer goes on after an '
        'approval${savesFail ? ', also when it was not saved' : ''}', (
      tester,
    ) async {
      final controller = await _pump(
        tester,
        _chat(
          'chat',
          _answer(
            'message-2',
            status: ConversationMessageStatus.pendingApproval,
            approval: ApprovalStatus.pending,
          ),
        ),
        response: [mockText('\nnote = Text("Done")')],
        savesFail: savesFail,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(controller.error, savesFail ? isNotNull : isNull);
      // The saved question has no fingerprint, so the chat asks once more.
      for (var i = 0; i < 2; i++) {
        await _until(
          tester,
          () => controller.pendingApprovalRequests.isNotEmpty,
        );
        await tester.runAsync(
          () async => controller.addToolApprovalResponse(
            approvalId: controller.pendingApprovalRequests.single.approvalId,
            approved: true,
          ),
        );
      }
      await _until(tester, () => controller.status == ChatStatus.ready);
      await tester.pumpAndSettle();
      expect(controller.chatMessages.last.message.text, contains('Done'));
      expect(find.text('Hi Bob'), findsOneWidget);
    });
  }

  test('the calls of a message that is not in the chat have no result', () {
    final controller = ChatController();
    addTearDown(controller.dispose);
    final calls = toolCallsOf(
      controller,
      ChatMessage(
        id: 'elsewhere',
        message: ModelMessage.parts(
          role: ModelMessageRole.assistant,
          parts: const [
            LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'book',
              input: {},
            ),
          ],
        ),
      ),
    );
    expect(calls.single.result, isNull);
  });

  test('a call takes no result or approval from elsewhere', () {
    const call = LanguageModelV4ToolCallPart(
      toolCallId: 'c1-a',
      toolName: 'book',
      input: {},
    );
    final asked = ModelMessage.parts(
      role: ModelMessageRole.assistant,
      parts: const [call],
    );
    final plain = ChatController(
      initialMessages: [
        const ModelMessage(role: ModelMessageRole.user, content: 'One'),
        asked,
        const ModelMessage(role: ModelMessageRole.user, content: 'Two'),
        ModelMessage.parts(
          role: ModelMessageRole.tool,
          parts: const [
            LanguageModelV4ToolResultPart(
              toolCallId: 'c1-a',
              toolName: 'book',
              output: ToolResultOutputText('of the second turn'),
            ),
          ],
        ),
      ],
    );
    addTearDown(plain.dispose);
    expect(toolCallsOf(plain, plain.chatMessages[1]).single.result, isNull);

    final conversation = ConversationChatController(
      ConversationController(
        LocalConversationBackend(
          agent: ToolLoopAgent(model: MockLanguageModelV4()),
          initial: _chat(
            'chat',
            _answer('a', approval: ApprovalStatus.rejected),
          ),
        ),
      ),
    );
    addTearDown(conversation.dispose);
    final other = ChatMessage(id: 'elsewhere', message: asked);
    expect(toolCallsOf(conversation, other).single.approvalId, isNull);
  });
}
