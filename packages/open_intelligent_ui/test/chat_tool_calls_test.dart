import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';

const _page = 'root = Col([Text("Before you go")])';

ConversationMessage _user(String id, String text) => ConversationMessage(
  id: id,
  role: ConversationRole.user,
  parts: [TextPart(id: '$id-text', text: text)],
);

ConversationMessage _answer({
  String id = 'a',
  ApprovalStatus? approval,
  Object? result,
  String? text,
}) => ConversationMessage(
  id: id,
  role: ConversationRole.assistant,
  status: approval == ApprovalStatus.pending
      ? ConversationMessageStatus.pendingApproval
      : ConversationMessageStatus.complete,
  parts: [
    ToolCallPart(
      id: '$id-call',
      callId: '$id-1',
      name: 'add_to_calendar',
      arguments: const {'stops': 6},
    ),
    if (approval != null)
      ApprovalPart(
        id: '$id-approval',
        callId: '$id-1',
        approvalId: '$id-ask',
        status: approval,
      ),
    if (result != null)
      ToolResultPart(
        id: '$id-result',
        callId: '$id-1',
        toolName: 'add_to_calendar',
        output: result,
      ),
    if (text != null) TextPart(id: '$id-page', text: text),
  ],
);

/// Shows the chat [messages] with a line for each tool call.
Future<ConversationChatController> _pump(
  WidgetTester tester,
  List<ConversationMessage> messages, {
  bool withBuilder = true,
}) async {
  final controller = ConversationChatController(
    ConversationController(
      LocalConversationBackend(
        agent: ToolLoopAgent(
          model: MockLanguageModelV4(
            responses: [
              [
                mockToolCall(toolName: 'add_to_calendar', input: {'stops': 6}),
              ],
              [mockText(_page)],
            ],
          ),
          maxSteps: 3,
          tools: {
            'add_to_calendar': tool(
              description: 'Adds stops.',
              inputSchema: jsonSchema(const {'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, _) async => 'added',
            ),
          },
        ),
        initial: Conversation(id: 'c', messages: const []),
      ),
    ),
  );
  await tester.runAsync(
    () => controller.conversationController.backend.restore(
      ConversationCodec.encode(Conversation(id: 'c', messages: messages)),
    ),
  );
  final chat = OpenUiChat(
    controller: controller,
    send: controller.sendText,
    toolCallBuilder: !withBuilder
        ? null
        : (context, message, call) => TextButton(
            onPressed: call.approvalStatus != ApprovalStatus.pending
                ? null
                : () => controller.addToolApprovalResponse(
                    approvalId: call.approvalId!,
                    approved: false,
                  ),
            child: Text(
              '${call.call.toolName} ${call.approvalStatus?.name} '
              '${call.result == null ? 'open' : 'done'}',
            ),
          ),
  );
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
  await tester.pump(const Duration(seconds: 1));
  return controller;
}

/// Waits for [done] on the real event loop.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  testWidgets('a call and its result show above the page', (tester) async {
    await _pump(tester, [
      _user('u', 'Add it'),
      _answer(approval: ApprovalStatus.approved, result: 6, text: _page),
    ]);
    final call = find.text('add_to_calendar approved done');
    expect(call, findsOneWidget);
    expect(
      tester.getBottomLeft(call).dy,
      lessThan(tester.getTopLeft(find.text('Before you go')).dy),
    );
  });

  testWidgets('a waiting question shows although it has no text', (
    tester,
  ) async {
    final controller = await _pump(tester, const []);
    await tester.runAsync(() => controller.sendText('Add it'));
    await _until(
      tester,
      () => controller.status == ChatStatus.awaitingApproval,
    );
    expect(find.text('Before you go'), findsNothing);

    // On the real event loop: the model's answer starts from the tap.
    await tester.runAsync(
      () => tester.tap(find.text('add_to_calendar pending open')),
    );
    await _until(tester, () => controller.status == ChatStatus.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('add_to_calendar rejected'), findsOneWidget);
    expect(find.text('Before you go'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every answer has its own calls, also one without approval', (
    tester,
  ) async {
    await _pump(tester, [
      _user('u1', 'One'),
      _answer(id: 'a1', result: 1, text: _page),
      _user('u2', 'Two'),
      _answer(id: 'a2', approval: ApprovalStatus.rejected, text: _page),
    ]);
    expect(find.text('add_to_calendar null done'), findsOneWidget);
    expect(find.text('add_to_calendar rejected open'), findsOneWidget);
  });

  testWidgets('without the builder a page shows alone, as before', (
    tester,
  ) async {
    await _pump(tester, [
      _user('u', 'Add it'),
      _answer(result: 6, text: _page),
    ], withBuilder: false);
    expect(find.text('Before you go'), findsOneWidget);
    expect(find.textContaining('add_to_calendar'), findsNothing);
  });

  testWidgets('a plain controller has the calls of its last answer', (
    tester,
  ) async {
    final agent = ToolLoopAgent(
      model: MockLanguageModelV4(
        responses: [
          [
            mockToolCall(toolName: 'weather', input: {'city': 'Porto'}),
          ],
          [mockText(_page)],
        ],
      ),
      tools: {
        'weather': tool(
          description: 'Weather.',
          inputSchema: jsonSchema(const {'type': 'object'}),
          execute: (_, _) async => 'sunny',
        ),
      },
      maxSteps: 3,
    );
    final controller = ChatController();
    final seen = <OpenUiToolCall>[];
    final chat = OpenUiChat(
      controller: controller,
      agent: agent,
      toolCallBuilder: (context, message, call) {
        seen.add(call);
        return Text('call ${call.call.toolName}');
      },
    );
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
    await tester.runAsync(
      () => controller.sendMessage(agent: agent, text: 'Weather?'),
    );
    await _until(tester, () => controller.status == ChatStatus.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('call weather'), findsOneWidget);
    expect(find.text('Before you go'), findsOneWidget);
    expect((seen.last.result!.output as ToolResultOutputText).text, 'sunny');
    expect(seen.last.approvalStatus, isNull);
  });
}
