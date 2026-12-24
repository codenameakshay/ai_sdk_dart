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
  var count = 0;
  setUp(() {
    slow = Completer<String>();
    count = 0;
  });

  ToolLoopAgent agentWith(
    List<List<LanguageModelV4ContentPart>> responses, {
    Set<int> failingCalls = const {},
  }) => ToolLoopAgent(
    model: _Model(responses, failingCalls),
    maxSteps: 5,
    stopOnToolWithoutExecute: true,
    tools: {
      'count': tool(
        inputSchema: jsonSchema({'type': 'object'}),
        execute: (_, _) async => 'Number ${++count}',
      ),
      'open': tool<Map<String, dynamic>, String>(
        inputSchema: jsonSchema({'type': 'object'}),
      ),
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

  /// Each card as `tool=result`.
  List<String> cards(WidgetTester tester) => [
    for (final card in tester.widgetList<ToolCallCard>(
      find.byType(ToolCallCard),
    ))
      '${card.call.toolName}=${switch (card.result?.output) {
        ToolResultOutputText(:final text) => text,
        _ => '',
      }}',
  ];

  Future<void> open(
    WidgetTester tester,
    ChatController controller,
    ToolLoopAgent agent, {
    ChatToolCallBuilder? toolCallBuilder,
  }) {
    addTearDown(controller.dispose);
    return tester.pumpWidget(
      _wrap(
        AiChatScaffold(
          controller: controller,
          agent: agent,
          toolCallBuilder: toolCallBuilder,
        ),
      ),
    );
  }

  testWidgets('cards of calls with the same id show their own results', (
    tester,
  ) async {
    await open(
      tester,
      ChatController(),
      agentWith(
        [
          [call('count')],
          [call('count')],
          [mockText('Counted.')],
        ],
        failingCalls: {3},
      ),
    );
    await say(tester, 'Count');
    expect(cards(tester), ['count=Number 1', 'count=Number 2']);
    await tester.tap(find.byKey(const ValueKey('chat-error-retry')));
    await settle(tester);
    expect(find.text('Counted.'), findsOneWidget);
    expect(cards(tester), ['count=Number 1', 'count=Number 2']);
  });

  testWidgets('a turn that goes on after a result of the app keeps its cards '
      'when it fails', (tester) async {
    final controller = ChatController();
    await open(
      tester,
      controller,
      agentWith(
        [
          [call('open')],
          [call('open')],
          [call('count', 'b')],
          [mockText('Done.')],
        ],
        failingCalls: {4},
      ),
    );
    await say(tester, 'Go');
    for (final text in ['First', 'Second']) {
      controller.append(
        ModelMessage.parts(
          role: ModelMessageRole.tool,
          parts: [
            LanguageModelV4ToolResultPart(
              toolCallId: 'a',
              toolName: 'open',
              output: ToolResultOutputText(text),
            ),
          ],
        ),
      );
      unawaited(controller.reload());
      await settle(tester);
    }
    expect(controller.status, ChatStatus.error);
    expect(cards(tester), ['open=First', 'open=Second', 'count=Number 1']);
  });

  for (final (name, controller) in [
    ('messages', _OwnMessages.new),
    ('chatMessages', _OwnChatMessages.new),
  ]) {
    testWidgets('a controller with its own $name still has the cards of the '
        'last turn', (tester) async {
      await open(
        tester,
        controller(),
        agentWith([
          [call('weather')],
          [mockText('Go out.')],
        ]),
      );
      await say(tester, 'Weather?');
      expect(cards(tester), ['weather=Sunny']);
    });
  }

  testWidgets('a card keeps its state when the chat goes on', (tester) async {
    await open(
      tester,
      ChatController(),
      agentWith([
        [call('weather')],
        [mockText('Go out.')],
        [mockText('Welcome.')],
      ]),
      toolCallBuilder: (_, _, _) => const ExpansionTile(
        title: Text('More'),
        children: [Text('24 degrees')],
      ),
    );
    await say(tester, 'Weather?');
    await tester.tap(find.text('More'));
    await settle(tester);
    await say(tester, 'Thanks');
    expect(find.text('Welcome.'), findsOneWidget);
    expect(find.text('24 degrees'), findsOneWidget);
  });

  testWidgets('a toolCallBuilder that throws leaves the answer', (
    tester,
  ) async {
    await open(
      tester,
      ChatController(),
      agentWith([
        [call('weather')],
        [mockText('Go out.')],
      ]),
      toolCallBuilder: (_, _, _) => throw StateError('no card'),
    );
    await say(tester, 'Weather?');
    expect(tester.takeException(), isStateError);
    expect(find.text('Go out.'), findsOneWidget);
  });

  testWidgets('a message view and a list in an own card have their own '
      'cards', (tester) async {
    final other = ChatController();
    addTearDown(other.dispose);
    await other.sendMessage(
      agent: agentWith([
        [call('time')],
        [mockText('Other answer.')],
      ]),
      text: 'Other question',
    );
    await settle(tester);
    await open(
      tester,
      ChatController(),
      agentWith([
        [call('weather')],
        [mockText('Go out.')],
      ]),
      toolCallBuilder: (context, call, _) =>
          // Ends here when a card gets the builder too. It would not end alone.
          context.findAncestorWidgetOfExactType<_OwnCard>() != null
          ? const Text('nested')
          : _OwnCard(call: call, other: other),
    );
    await say(tester, 'Weather?');
    expect(find.text('Other answer.'), findsOneWidget);
    expect(find.text('nested'), findsNothing);
    expect(cards(tester), ['weather=']);
  });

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

/// Fails the calls with the numbers in [failing].
class _Model extends MockLanguageModelV4 {
  _Model(List<List<LanguageModelV4ContentPart>> responses, this.failing)
    : super(responses: responses);

  final Set<int> failing;
  var _calls = 0;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) {
    if (failing.contains(++_calls)) throw StateError('connection lost');
    return super.doStream(options);
  }
}

/// A card with a message view for [call] and the list of an [other] chat.
class _OwnCard extends StatelessWidget {
  const _OwnCard({required this.call, required this.other});

  final LanguageModelV4ToolCallPart call;
  final ChatController other;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      AssistantMessageView(
        message: ModelMessage.parts(
          role: ModelMessageRole.assistant,
          parts: [call],
        ),
      ),
      SizedBox(height: 400, child: ChatMessageList(controller: other)),
    ],
  );
}

class _OwnMessages extends ChatController {
  @override
  List<ModelMessage> get messages => [
    for (final message in super.messages)
      ModelMessage(role: message.role, content: message.text),
  ];
}

class _OwnChatMessages extends ChatController {
  @override
  List<ChatMessage> get chatMessages => [
    for (final entry in super.chatMessages)
      if (entry.message.role != ModelMessageRole.user) entry,
  ];
}
