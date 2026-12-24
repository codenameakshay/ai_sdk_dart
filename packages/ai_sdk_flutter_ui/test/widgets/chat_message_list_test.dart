import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

class _TrackingScrollController extends ScrollController {
  int animateCallCount = 0;
  int jumpCallCount = 0;

  void resetCounts() {
    animateCallCount = 0;
    jumpCallCount = 0;
  }

  @override
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  }) {
    animateCallCount += 1;
    return super.animateTo(offset, duration: duration, curve: curve);
  }

  @override
  void jumpTo(double value) {
    jumpCallCount += 1;
    super.jumpTo(value);
  }
}

Widget _scrollHarness({
  required ChatController controller,
  required ScrollController scrollController,
  bool disableAnimations = false,
  double viewportHeight = 240,
  double rowHeight = 72,
  Widget? emptyState,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(
        body: SizedBox(
          height: viewportHeight,
          child: ChatMessageList(
            controller: controller,
            scrollController: scrollController,
            emptyState: emptyState,
            messageBuilder: (context, message, isStreaming) => SizedBox(
              height: rowHeight,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${isStreaming ? 'stream:' : 'msg:'}${message.content}',
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('ChatMessageList', () {
    testWidgets('keeps row state across streaming, commit, and updates', (
      tester,
    ) async {
      var nextId = 0;
      final controller = ChatController(generateId: () => 'm${++nextId}');
      addTearDown(controller.dispose);
      final model = HoldingTextModel('answer');
      addTearDown(model.finish);
      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: controller,
            chatMessageBuilder: (context, entry, streaming) =>
                entry.message.role == ModelMessageRole.user
                ? Text(entry.message.content!)
                : TextField(key: ValueKey(entry.id)),
          ),
        ),
      );
      await tester.runAsync(() async {
        await controller.sendMessage(
          agent: ToolLoopAgent(model: model),
          text: 'q',
        );
        await pumpUntil(() => controller.streamingContent.isNotEmpty);
      });
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'edited while streaming');
      await tester.runAsync(() async {
        model.finish();
        await pumpUntil(() => controller.status == ChatStatus.ready);
      });
      await tester.pump();
      expect(find.text('edited while streaming'), findsOneWidget);
      await tester.pump();
      expect(find.text('edited while streaming'), findsOneWidget);
      controller.updateMessage(
        'm2',
        const ModelMessage(
          role: ModelMessageRole.assistant,
          content: 'answer with saved state',
        ),
      );
      await tester.pump();
      expect(find.text('edited while streaming'), findsOneWidget);
    });

    testWidgets('renders existing messages', (tester) async {
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'first user'),
          ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'first assistant',
          ),
        ],
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
      await tester.pumpAndSettle();

      expect(find.text('first user'), findsOneWidget);
      expect(find.text('first assistant'), findsOneWidget);
    });

    testWidgets('has no row for an answer without content', (tester) async {
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'Hello'),
          ModelMessage.parts(role: ModelMessageRole.assistant, parts: []),
          ModelMessage.parts(
            role: ModelMessageRole.tool,
            parts: [
              LanguageModelV4ToolResultPart(
                toolCallId: 'c1',
                toolName: 'book',
                output: ToolResultOutputText('Booked'),
              ),
            ],
          ),
          ModelMessage(role: ModelMessageRole.assistant, content: 'Hi'),
        ],
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
      expect(find.byType(AssistantMessageView), findsOneWidget);
      expect(find.text('Hi'), findsOneWidget);
    });

    testWidgets('shows that a conversation answer has begun before its first '
        'word', (tester) async {
      // A fake backend: a real one ends an answer that it does not write.
      final backend = FakeConversationBackend();
      final controller = ConversationChatController(
        ConversationController(backend),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
      backend.publish(
        Conversation(
          id: 'chat',
          messages: [
            ConversationMessage(
              id: 'u',
              role: ConversationRole.user,
              parts: [TextPart(id: 't', text: 'Hello')],
            ),
            ConversationMessage(
              id: 'a',
              role: ConversationRole.assistant,
              status: ConversationMessageStatus.streaming,
              parts: const [],
            ),
          ],
        ),
      );
      await tester.pump();
      expect(find.byType(TypingIndicator), findsOneWidget);
      expect(find.byType(AssistantMessageView), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('announces user and assistant message roles', (tester) async {
      final semantics = tester.ensureSemantics();
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'first user'),
          ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'first assistant',
          ),
        ],
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
      await tester.pumpAndSettle();

      final userNode = tester
          .getSemantics(find.byType(ChatMessageBubble))
          .getSemanticsData();
      final assistantNode = tester
          .getSemantics(
            find.byKey(const ValueKey('assistant-message-semantics')),
          )
          .getSemanticsData();
      expect(userNode.label, 'User message');
      expect(userNode.value, 'first user');
      expect(assistantNode.label, 'Assistant message');
      expect(assistantNode.value, 'first assistant');
      semantics.dispose();
    });

    testWidgets('shows the optimistic streaming bubble', (tester) async {
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'ask'),
        ],
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
      expect(find.text('ask'), findsOneWidget);

      // Use a model that holds the stream open after emitting text, so the
      // optimistic in-flight bubble is observable while streaming.
      final model = HoldingTextModel('streamed reply');
      controller.sendMessage(
        agent: ToolLoopAgent(model: model),
        text: 'ask again',
      );

      // Pump frames until the streaming content appears.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (controller.streamingContent.isNotEmpty) break;
      }

      expect(controller.streamingContent.isNotEmpty, isTrue);
      // The optimistic assistant turn renders flush via StreamingTextView
      // (no bubble), carrying the live buffer.
      expect(find.byType(StreamingTextView), findsOneWidget);
      expect(
        tester.widget<StreamingTextView>(find.byType(StreamingTextView)).text,
        'streamed reply',
      );

      // Release the stream and let it settle so no timers dangle.
      model.finish();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (controller.status == ChatStatus.ready) break;
      }
    });

    testWidgets('removes a failed partial from the live assistant row', (
      tester,
    ) async {
      final controller = ChatController();
      addTearDown(controller.dispose);
      final agent = RecordingStreamAgent();

      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: controller,
            messageBuilder: (context, message, isStreaming) => Text(
              '${message.role.name}:${isStreaming ? 'live' : 'committed'}:${message.content ?? ''}',
            ),
          ),
        ),
      );

      await controller.sendMessage(agent: agent, text: 'question');
      final invocation = agent.invocations.single;
      invocation.emitText('partial answer');
      await pumpTesterUntil(
        tester,
        () => controller.streamingContent == 'partial answer',
        maxPumps: 30,
        step: const Duration(milliseconds: 10),
      );

      expect(find.text('assistant:live:partial answer'), findsOneWidget);
      invocation.emitError(StateError('network drop'));
      await pumpTesterUntil(
        tester,
        () => controller.status == ChatStatus.error,
        step: const Duration(milliseconds: 10),
      );
      expect(controller.status, ChatStatus.error);
      await tester.pump();

      expect(controller.errorPartialContent, 'partial answer');
      expect(controller.streamingContent, isEmpty);
      expect(controller.messages, hasLength(1));
      expect(controller.messages.single.role, ModelMessageRole.user);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data?.startsWith('assistant:live:') == true,
        ),
        findsNothing,
      );
      expect(find.text('assistant:committed:partial answer'), findsNothing);
    });

    testWidgets(
      'renders a conversation adapter answer once while streaming and after completion',
      (tester) async {
        final backend = FakeConversationBackend();
        final conversation = ConversationController(backend);
        final controller = ConversationChatController(conversation);
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrap(ChatMessageList(controller: controller)));
        final streaming = Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'assistant-1',
              role: ConversationRole.assistant,
              status: ConversationMessageStatus.streaming,
              parts: [TextPart(id: 'text-1', text: 'conversation reply')],
            ),
          ],
        );
        backend.publish(streaming);
        await tester.pump();
        expect(find.text('conversation reply'), findsOneWidget);

        backend.publish(
          Conversation(
            id: 'chat-1',
            messages: [
              ConversationMessage(
                id: 'assistant-1',
                role: ConversationRole.assistant,
                status: ConversationMessageStatus.complete,
                parts: [TextPart(id: 'text-1', text: 'conversation reply')],
              ),
            ],
          ),
        );
        await tester.pump();
        expect(find.text('conversation reply'), findsOneWidget);
      },
    );

    testWidgets('renders the empty state when provided and empty', (
      tester,
    ) async {
      final controller = ChatController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: controller,
            emptyState: const Text('Start chatting'),
          ),
        ),
      );
      expect(find.text('Start chatting'), findsOneWidget);
    });

    testWidgets('uses a custom messageBuilder when provided', (tester) async {
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'raw'),
        ],
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: controller,
            messageBuilder: (context, message, isStreaming) =>
                Text('custom:${message.content}'),
          ),
        ),
      );
      expect(find.text('custom:raw'), findsOneWidget);
    });

    testWidgets('chatMessageBuilder keys the live row by its committed id', (
      tester,
    ) async {
      var n = 0;
      final controller = ChatController(generateId: () => 'm${++n}');
      addTearDown(controller.dispose);
      final agent = RecordingStreamAgent();

      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: controller,
            messageBuilder: (context, message, isStreaming) =>
                const Text('unused'),
            chatMessageBuilder: (context, entry, isStreaming) => Text(
              '${entry.id}:${isStreaming ? 'live' : 'done'}:'
              '${entry.message.content}',
            ),
          ),
        ),
      );

      await controller.sendMessage(agent: agent, text: 'q');
      agent.invocations.single.emitText('ans');
      await pumpTesterUntil(
        tester,
        () => controller.streamingContent == 'ans',
        step: const Duration(milliseconds: 10),
      );
      expect(find.text('m1:done:q'), findsOneWidget);
      expect(find.text('m2:live:ans'), findsOneWidget);
      expect(find.text('unused'), findsNothing);

      await agent.invocations.single.finish(finalText: 'ans');
      await pumpTesterUntil(
        tester,
        () => controller.status == ChatStatus.ready,
        step: const Duration(milliseconds: 10),
      );
      await tester.pump();
      expect(find.text('m2:done:ans'), findsOneWidget);
    });

    testWidgets('chatMessageBuilder marks a streaming conversation row live', (
      tester,
    ) async {
      final backend = FakeConversationBackend(
        initial: Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'a-1',
              role: ConversationRole.assistant,
              status: ConversationMessageStatus.streaming,
              parts: [TextPart(id: 'p1', text: 'par')],
            ),
          ],
        ),
      );
      final chat = ConversationChatController(ConversationController(backend));
      addTearDown(chat.dispose);

      await tester.pumpWidget(
        _wrap(
          ChatMessageList(
            controller: chat,
            chatMessageBuilder: (context, entry, isStreaming) =>
                Text('${entry.id}:${isStreaming ? 'live' : 'done'}'),
          ),
        ),
      );
      expect(find.text('a-1:live'), findsOneWidget);
    });

    testWidgets('swapping the controller re-subscribes to the new one', (
      tester,
    ) async {
      final first = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'from first'),
        ],
      );
      addTearDown(first.dispose);
      final second = ChatController(
        initialMessages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'from second'),
        ],
      );
      addTearDown(second.dispose);

      await tester.pumpWidget(_wrap(ChatMessageList(controller: first)));
      expect(find.text('from first'), findsOneWidget);

      // Rebuild with a different controller -> didUpdateWidget swaps listeners.
      await tester.pumpWidget(_wrap(ChatMessageList(controller: second)));
      expect(find.text('from second'), findsOneWidget);
      expect(find.text('from first'), findsNothing);

      // The new controller is the live one: its changes drive rebuilds.
      second.append(
        const ModelMessage(role: ModelMessageRole.user, content: 'later'),
      );
      await tester.pump();
      expect(find.text('later'), findsOneWidget);
    });

    testWidgets('keeps pinned readers at the bottom while streaming', (
      tester,
    ) async {
      final controller = ChatController(
        initialMessages: List.generate(
          14,
          (index) => ModelMessage(
            role: ModelMessageRole.user,
            content: 'message $index',
          ),
        ),
      );
      addTearDown(controller.dispose);
      final scrollController = _TrackingScrollController();
      addTearDown(scrollController.dispose);
      final model = HoldingTextModel('streamed reply');

      await tester.pumpWidget(
        _scrollHarness(
          controller: controller,
          scrollController: scrollController,
        ),
      );

      scrollController.jumpTo(scrollController.position.maxScrollExtent);
      await tester.pump();
      scrollController.resetCounts();

      controller.sendMessage(
        agent: ToolLoopAgent(model: model),
        text: 'ask',
      );
      await pumpTesterUntil(
        tester,
        () => controller.streamingContent.isNotEmpty,
        maxPumps: 30,
        step: const Duration(milliseconds: 10),
      );
      await tester.pumpAndSettle();

      expect(
        scrollController.position.pixels,
        scrollController.position.maxScrollExtent,
      );
      expect(
        scrollController.animateCallCount + scrollController.jumpCallCount,
        greaterThan(0),
      );

      model.finish();
      await tester.pumpAndSettle();
    });

    testWidgets('does not yank scrolled-up readers during streaming', (
      tester,
    ) async {
      final controller = ChatController(
        initialMessages: List.generate(
          16,
          (index) => ModelMessage(
            role: ModelMessageRole.user,
            content: 'message $index',
          ),
        ),
      );
      addTearDown(controller.dispose);
      final scrollController = _TrackingScrollController();
      addTearDown(scrollController.dispose);
      final model = HoldingTextModel('streamed reply');

      await tester.pumpWidget(
        _scrollHarness(
          controller: controller,
          scrollController: scrollController,
        ),
      );

      controller.sendMessage(
        agent: ToolLoopAgent(model: model),
        text: 'ask',
      );
      await tester.pumpAndSettle();
      final maxExtent = scrollController.position.maxScrollExtent;
      final initialOffset = (maxExtent - 220).clamp(0.0, maxExtent);
      scrollController.jumpTo(initialOffset);
      await tester.pump();
      scrollController.resetCounts();

      model.add(' goes on');
      // Part of the stream runs on the real event loop.
      for (var i = 0; !controller.streamingContent.endsWith('goes on'); i++) {
        expect(i, lessThan(50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();

      expect(scrollController.position.pixels, initialOffset);
      expect(scrollController.animateCallCount, 0);
      expect(scrollController.jumpCallCount, 0);

      model.finish();
      await tester.pumpAndSettle();
    });

    testWidgets('manual return to bottom resumes auto-pinning', (tester) async {
      final controller = ChatController(
        initialMessages: List.generate(
          16,
          (index) => ModelMessage(
            role: ModelMessageRole.user,
            content: 'message $index',
          ),
        ),
      );
      addTearDown(controller.dispose);
      final scrollController = _TrackingScrollController();
      addTearDown(scrollController.dispose);
      final firstModel = HoldingTextModel('first reply');
      final secondModel = HoldingTextModel('second reply');

      await tester.pumpWidget(
        _scrollHarness(
          controller: controller,
          scrollController: scrollController,
        ),
      );

      controller.sendMessage(
        agent: ToolLoopAgent(model: firstModel),
        text: 'first ask',
      );
      await tester.pumpAndSettle();
      final maxExtent = scrollController.position.maxScrollExtent;
      scrollController.jumpTo((maxExtent - 220).clamp(0.0, maxExtent));
      await tester.pump();
      firstModel.add(' goes on');
      // Part of the stream runs on the real event loop.
      for (var i = 0; !controller.streamingContent.endsWith('goes on'); i++) {
        expect(i, lessThan(50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();

      expect(
        scrollController.position.pixels,
        lessThan(scrollController.position.maxScrollExtent),
      );

      scrollController.jumpTo(scrollController.position.maxScrollExtent);
      await tester.pump();
      scrollController.resetCounts();

      firstModel.finish();
      await tester.pumpAndSettle();

      controller.sendMessage(
        agent: ToolLoopAgent(model: secondModel),
        text: 'second ask',
      );
      await pumpTesterUntil(
        tester,
        () => controller.streamingContent.isNotEmpty,
        maxPumps: 30,
        step: const Duration(milliseconds: 10),
      );
      await tester.pumpAndSettle();

      expect(
        scrollController.position.pixels,
        scrollController.position.maxScrollExtent,
      );
      expect(
        scrollController.animateCallCount + scrollController.jumpCallCount,
        greaterThan(0),
      );

      secondModel.finish();
      await tester.pumpAndSettle();
    });

    testWidgets('uses an instant jump for auto-pin when motion is reduced', (
      tester,
    ) async {
      final controller = ChatController(
        initialMessages: List.generate(
          14,
          (index) => ModelMessage(
            role: ModelMessageRole.user,
            content: 'message $index',
          ),
        ),
      );
      addTearDown(controller.dispose);
      final scrollController = _TrackingScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        _scrollHarness(
          controller: controller,
          scrollController: scrollController,
          disableAnimations: true,
        ),
      );

      scrollController.jumpTo(scrollController.position.maxScrollExtent);
      await tester.pump();
      scrollController.resetCounts();

      controller.append(
        const ModelMessage(role: ModelMessageRole.user, content: 'newest'),
      );
      await tester.pump();

      expect(scrollController.jumpCallCount, 1);
      expect(scrollController.animateCallCount, 0);
      expect(
        scrollController.position.pixels,
        scrollController.position.maxScrollExtent,
      );
    });

    testWidgets(
      'coalesces multiple content changes into one scroll per frame',
      (tester) async {
        final controller = ChatController(
          initialMessages: List.generate(
            14,
            (index) => ModelMessage(
              role: ModelMessageRole.user,
              content: 'message $index',
            ),
          ),
        );
        addTearDown(controller.dispose);
        final scrollController = _TrackingScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _scrollHarness(
            controller: controller,
            scrollController: scrollController,
            disableAnimations: true,
          ),
        );

        scrollController.jumpTo(scrollController.position.maxScrollExtent);
        await tester.pump();
        scrollController.resetCounts();

        controller.append(
          const ModelMessage(role: ModelMessageRole.user, content: 'one'),
        );
        controller.append(
          const ModelMessage(role: ModelMessageRole.user, content: 'two'),
        );
        controller.append(
          const ModelMessage(role: ModelMessageRole.user, content: 'three'),
        );
        await tester.pump();

        expect(scrollController.jumpCallCount, 1);
        expect(scrollController.animateCallCount, 0);
      },
    );

    testWidgets(
      'uses a replacement scroll controller for future auto-scrolls',
      (tester) async {
        final controller = ChatController(
          initialMessages: List.generate(
            14,
            (index) => ModelMessage(
              role: ModelMessageRole.user,
              content: 'message $index',
            ),
          ),
        );
        addTearDown(controller.dispose);
        final firstScrollController = _TrackingScrollController();
        final secondScrollController = _TrackingScrollController();
        addTearDown(firstScrollController.dispose);
        addTearDown(secondScrollController.dispose);

        await tester.pumpWidget(
          _scrollHarness(
            controller: controller,
            scrollController: firstScrollController,
            disableAnimations: true,
          ),
        );
        await tester.pumpWidget(
          _scrollHarness(
            controller: controller,
            scrollController: secondScrollController,
            disableAnimations: true,
          ),
        );

        secondScrollController.jumpTo(
          secondScrollController.position.maxScrollExtent,
        );
        await tester.pump();
        firstScrollController.resetCounts();
        secondScrollController.resetCounts();

        controller.append(
          const ModelMessage(
            role: ModelMessageRole.user,
            content: 'replacement',
          ),
        );
        await tester.pump();

        expect(secondScrollController.jumpCallCount, 1);
        expect(firstScrollController.jumpCallCount, 0);
      },
    );

    testWidgets(
      'first streamed response auto-pins after empty state attaches',
      (tester) async {
        final controller = ChatController();
        addTearDown(controller.dispose);
        final scrollController = _TrackingScrollController();
        addTearDown(scrollController.dispose);
        final model = HoldingTextModel('streamed reply');

        await tester.pumpWidget(
          _scrollHarness(
            controller: controller,
            scrollController: scrollController,
            viewportHeight: 120,
            rowHeight: 100,
            emptyState: const Center(child: Text('Start chatting')),
          ),
        );
        await tester.pump();

        expect(find.text('Start chatting'), findsOneWidget);
        expect(scrollController.hasClients, isFalse);

        controller.sendMessage(
          agent: ToolLoopAgent(model: model),
          text: 'ask',
        );
        await pumpTesterUntil(
          tester,
          () => controller.streamingContent.isNotEmpty,
          maxPumps: 30,
          step: const Duration(milliseconds: 10),
        );
        await tester.pumpAndSettle();

        expect(scrollController.hasClients, isTrue);
        expect(
          scrollController.position.pixels,
          scrollController.position.maxScrollExtent,
        );
        expect(
          scrollController.animateCallCount + scrollController.jumpCallCount,
          greaterThan(0),
        );

        model.finish();
        await tester.pumpAndSettle();
      },
    );
  });
}
