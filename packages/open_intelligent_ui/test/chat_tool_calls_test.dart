import 'dart:async';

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
  String? approvalId = 'ask',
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
        approvalId: approvalId == null ? null : '$id-$approvalId',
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

  testWidgets('an approval that was saved without its own id can be answered', (
    tester,
  ) async {
    final controller = await _pump(tester, [
      _user('u', 'Add it'),
      _answer(approval: ApprovalStatus.pending, approvalId: null),
    ]);
    final backend = controller.conversationController.backend;
    final answered = backend.changes.first;
    await tester.tap(find.text('add_to_calendar pending open'));
    expect(tester.takeException(), isNull);
    final approval = (await answered).messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    expect(approval.status, ApprovalStatus.rejected);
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

  group('a provider that uses one id again', () {
    Future<void> pump(
      WidgetTester tester,
      ChatController controller,
      ToolLoopAgent agent,
    ) async {
      final chat = OpenUiChat(
        controller: controller,
        agent: agent,
        toolCallBuilder: (context, message, call) {
          final output = call.result?.output as ToolResultOutputText?;
          return Text('${call.call.input} ${output?.text}');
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
      await tester.pump(const Duration(seconds: 1));
    }

    ToolLoopAgent agentOf(List<List<LanguageModelV4ContentPart>> responses) =>
        ToolLoopAgent(
          model: MockLanguageModelV4(responses: responses),
          tools: {
            'weather': tool(
              description: 'Weather.',
              inputSchema: jsonSchema(const {'type': 'object'}),
              execute: (input, _) async =>
                  (input as Map)['city'] == 'Porto' ? 'rain' : 'sun',
            ),
          },
          maxSteps: 3,
        );

    LanguageModelV4ToolCallPart call(String city) => mockToolCall(
      toolName: 'weather',
      toolCallId: 'call_0',
      input: {'city': city},
    );

    testWidgets('in one answer shows each call with its own result', (
      tester,
    ) async {
      final agent = agentOf([
        [call('Porto')],
        [call('Lisbon')],
        [mockText(_page)],
      ]);
      final controller = ChatController();
      await pump(tester, controller, agent);
      await tester.runAsync(
        () => controller.sendMessage(agent: agent, text: 'Weather?'),
      );
      await _until(tester, () => controller.status == ChatStatus.ready);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('{city: Porto} rain'), findsOneWidget);
      expect(find.text('{city: Lisbon} sun'), findsOneWidget);
    });

    testWidgets('in a history of the app does the same', (tester) async {
      ModelMessage result(String text) => ModelMessage.parts(
        role: ModelMessageRole.tool,
        parts: [
          LanguageModelV4ToolResultPart(
            toolCallId: 'call_0',
            toolName: 'weather',
            output: ToolResultOutputText(text),
          ),
        ],
      );
      ModelMessage ask(String city) => ModelMessage.parts(
        role: ModelMessageRole.assistant,
        parts: [call(city)],
      );
      final controller = ChatController(
        initialMessages: [
          const ModelMessage(role: ModelMessageRole.user, content: 'One'),
          ask('Porto'),
          result('rain'),
          const ModelMessage(role: ModelMessageRole.user, content: 'Two'),
          ask('Lisbon'),
          result('sun'),
        ],
      );
      await pump(tester, controller, agentOf([[]]));
      expect(find.text('{city: Porto} rain'), findsOneWidget);
      expect(find.text('{city: Lisbon} sun'), findsOneWidget);
    });
  });

  testWidgets('a plain controller has the calls of each answer', (
    tester,
  ) async {
    final agent = ToolLoopAgent(
      model: MockLanguageModelV4(
        responses: [
          [
            mockToolCall(toolName: 'weather', input: {'city': 'Porto'}),
          ],
          [mockText(_page)],
          [mockText('root = Text("Welcome")')],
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

    await tester.runAsync(
      () => controller.sendMessage(agent: agent, text: 'Thanks'),
    );
    await _until(tester, () => controller.status == ChatStatus.ready);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Welcome'), findsOneWidget);
    expect(find.text('call weather'), findsOneWidget);
  });

  testWidgets('an answer that did not finish keeps its calls in the next '
      'turn', (tester) async {
    final slow = Completer<String>();
    final agent = ToolLoopAgent(
      model: MockLanguageModelV4(
        responses: [
          [
            mockText('A moment.'),
            mockToolCall(toolName: 'slow', toolCallId: 's', input: const {}),
          ],
          [
            mockText('Your turn.'),
            mockToolCall(toolName: 'open', toolCallId: 'o', input: const {}),
          ],
          [mockText('Welcome')],
        ],
      ),
      tools: {
        'slow': tool(
          inputSchema: jsonSchema(const {'type': 'object'}),
          execute: (_, _) => slow.future,
        ),
        'open': tool<Map<String, dynamic>, String>(
          inputSchema: jsonSchema(const {'type': 'object'}),
        ),
      },
      stopOnToolWithoutExecute: true,
      maxSteps: 3,
    );
    final controller = ChatController();
    final chat = OpenUiChat(
      controller: controller,
      agent: agent,
      toolCallBuilder: (context, message, call) => Text(
        '${call.call.toolName}: '
        '${(call.result?.output as ToolResultOutputText?)?.text}',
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
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    unawaited(controller.sendMessage(agent: agent, text: 'One'));
    await settle();
    unawaited(controller.stop());
    await settle();
    slow.complete('late');
    expect(find.text('slow: null'), findsOneWidget);

    unawaited(controller.sendMessage(agent: agent, text: 'Two'));
    await settle();
    expect(find.text('slow: null'), findsOneWidget);
    expect(find.text('open: null'), findsOneWidget);

    controller.append(
      const ModelMessage.parts(
        role: ModelMessageRole.tool,
        parts: [
          LanguageModelV4ToolResultPart(
            toolCallId: 'o',
            toolName: 'open',
            output: ToolResultOutputText('from the app'),
          ),
        ],
      ),
    );
    unawaited(controller.reload());
    await settle();
    expect(find.text('Welcome'), findsOneWidget);
    expect(find.text('slow: null'), findsOneWidget);
    expect(find.text('open: from the app'), findsOneWidget);
  });
}
