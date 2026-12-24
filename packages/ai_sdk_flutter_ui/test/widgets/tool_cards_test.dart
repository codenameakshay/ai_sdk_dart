import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  late Completer<String> slow;
  setUp(() => slow = Completer<String>());

  ToolLoopAgent agentWith(List<List<LanguageModelV4ContentPart>> responses) =>
      ToolLoopAgent(
        model: MockLanguageModelV4(responses: responses),
        maxSteps: 5,
        tools: {
          'weather': tool(
            inputSchema: jsonSchema({'type': 'object'}),
            execute: (_, _) async => 'Sunny',
          ),
          'time': tool(
            inputSchema: jsonSchema({'type': 'object'}),
            execute: (_, _) async => 'Noon',
          ),
          'slow': tool(
            inputSchema: jsonSchema({'type': 'object'}),
            execute: (_, _) => slow.future,
          ),
          'fail': tool<Map<String, dynamic>, String>(
            inputSchema: jsonSchema({'type': 'object'}),
            execute: (_, _) => throw StateError('no luck'),
          ),
        },
      );

  LanguageModelV4ContentPart call(String name, [String id = 'a']) =>
      mockToolCall(toolName: name, toolCallId: id, input: const {});

  /// An own card for each tool but "time".
  Widget? ownCard(
    BuildContext context,
    LanguageModelV4ToolCallPart call,
    LanguageModelV4ToolResultPart? result,
  ) => call.toolName == 'time'
      ? null
      : Text(switch (result) {
          null => '${call.toolName} runs',
          LanguageModelV4ToolResultPart(isError: true) =>
            '${call.toolName} failed',
          _ => '${call.toolName} is done',
        });

  // Cancelling a stream ends on the real event loop, not on the fake one.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> say(WidgetTester tester, String text) async {
    // High enough for every row, because the list builds only what shows.
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settle(tester);
  }

  testWidgets('a card stands before its answer and stays there, also after '
      'the page was left', (tester) async {
    final controller = ChatController();
    addTearDown(controller.dispose);
    final agent = agentWith([
      [call('weather')],
      [mockText('Go out.')],
      [call('time')],
      [mockText('Lunch.')],
    ]);
    final page = _wrap(AiChatScaffold(controller: controller, agent: agent));
    await tester.pumpWidget(page);
    await say(tester, 'Weather?');
    await say(tester, 'And the time?');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.byType(ToolCallCard), findsNWidgets(2));
    expect(
      [
        for (final text in [
          'Weather?',
          'weather',
          'Sunny',
          'Go out.',
          'And the time?',
          'time',
          'Noon',
          'Lunch.',
        ])
          top(text),
      ],
      orderedEquals(
        [
          for (final text in [
            'Weather?',
            'weather',
            'Sunny',
            'Go out.',
            'And the time?',
            'time',
            'Noon',
            'Lunch.',
          ])
            top(text),
        ]..sort(),
      ),
    );
  });

  testWidgets('a call that a stop cut off stays after its question', (
    tester,
  ) async {
    final controller = ChatController();
    addTearDown(controller.dispose);
    final agent = agentWith([
      [call('slow')],
      [mockText('Welcome.')],
    ]);
    await tester.pumpWidget(
      _wrap(AiChatScaffold(controller: controller, agent: agent)),
    );
    await say(tester, 'Take your time');
    unawaited(controller.stop());
    await settle(tester);
    slow.complete('late');
    await settle(tester);
    expect(find.byType(ToolCallCard), findsOneWidget);
    expect(find.text('Result'), findsNothing);
    await say(tester, 'Thanks');
    expect(find.byType(ToolCallCard), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(ToolCallCard)).dy,
      inExclusiveRange(
        tester.getTopLeft(find.text('Take your time')).dy,
        tester.getTopLeft(find.text('Thanks')).dy,
      ),
    );
  });

  testWidgets('a list or a row of the app gets no card on its own', (
    tester,
  ) async {
    final controller = ChatController();
    addTearDown(controller.dispose);
    final agent = agentWith([
      [call('weather')],
      [mockText('Go out.')],
    ]);
    await tester.pumpWidget(
      _wrap(
        AiChatScaffold(
          controller: controller,
          agent: agent,
          chatMessageBuilder: (context, message, _) =>
              Text('own: ${message.message.text}'),
          toolCallBuilder: (_, _, _) => fail('A whole row is drawn.'),
        ),
      ),
    );
    await say(tester, 'Weather?');
    expect(find.text('own: Go out.'), findsOneWidget);
    expect(find.byType(ToolCallCard), findsNothing);
    expect(controller.chatMessages.last.toolCalls, hasLength(1));

    await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
    await tester.pumpAndSettle();
    expect(find.text('Go out.'), findsOneWidget);
    expect(find.byType(ToolCallCard), findsNothing);

    await tester.pumpWidget(
      _wrap(ChatMessageList(controller: controller, toolCallBuilder: ownCard)),
    );
    await tester.pumpAndSettle();
    expect(find.text('weather is done'), findsOneWidget);
  });

  for (final kind in ['a ChatController', 'a conversation']) {
    group('toolCallBuilder with $kind', () {
      Future<void> Function() open(
        WidgetTester tester,
        List<List<LanguageModelV4ContentPart>> responses,
      ) {
        final agent = agentWith(responses);
        if (kind == 'a ChatController') {
          final controller = ChatController();
          addTearDown(controller.dispose);
          return () => tester.pumpWidget(
            _wrap(
              AiChatScaffold(
                controller: controller,
                agent: agent,
                toolCallBuilder: ownCard,
              ),
            ),
          );
        }
        final conversation = ConversationController(
          LocalConversationBackend(
            agent: agent,
            initial: Conversation(id: 'chat', messages: const []),
          ),
        );
        return () => tester.pumpWidget(
          _wrap(
            AiChatScaffold.conversation(
              conversationController: conversation,
              toolCallBuilder: ownCard,
            ),
          ),
        );
      }

      testWidgets('draws one tool and leaves the default card to another', (
        tester,
      ) async {
        await open(tester, [
          [call('weather', 'a'), call('time', 'b')],
          [mockText('Go out.')],
        ])();
        await say(tester, 'Weather and time?');
        expect(find.text('weather is done'), findsOneWidget);
        expect(find.byType(ToolCallCard), findsOneWidget);
        expect(find.text('Noon'), findsOneWidget);
        expect(find.text('Go out.'), findsOneWidget);
        expect(find.byType(ChatMessageBubble), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('hears of an error', (tester) async {
        await open(tester, [
          [call('fail')],
          [mockText('Sorry.')],
        ])();
        await say(tester, 'Try');
        expect(find.text('fail failed'), findsOneWidget);
        expect(find.byType(ToolCallCard), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    });
  }

  testWidgets('toolCallBuilder has no result while a tool runs', (
    tester,
  ) async {
    final conversation = ConversationController(
      LocalConversationBackend(
        agent: agentWith([
          [call('slow')],
          [mockText('Done.')],
        ]),
        initial: Conversation(id: 'chat', messages: const []),
      ),
    );
    await tester.pumpWidget(
      _wrap(
        AiChatScaffold.conversation(
          conversationController: conversation,
          toolCallBuilder: ownCard,
        ),
      ),
    );
    await say(tester, 'Take your time');
    expect(find.text('slow runs'), findsOneWidget);
    slow.complete('at last');
    await settle(tester);
    expect(find.text('Done.'), findsOneWidget);
    expect(find.text('slow is done'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
