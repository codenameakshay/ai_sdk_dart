import 'dart:async';
import 'dart:math' as math;

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers.dart';

class _Counting extends ScrollController {
  _Counting({super.initialScrollOffset});

  var animations = 0;
  var jumps = 0;

  @override
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  }) {
    animations++;
    return super.animateTo(offset, duration: duration, curve: curve);
  }

  @override
  void jumpTo(double value) {
    jumps++;
    super.jumpTo(value);
  }
}

/// A long chat, whose questions and answers take turns.
List<ModelMessage> _messages(int count, {String of = ''}) => [
  for (var i = 0; i < count; i++)
    ModelMessage(
      role: i.isEven ? ModelMessageRole.user : ModelMessageRole.assistant,
      content: '${of}message $i',
    ),
];

/// Rows from 20 to 900 pixels, so that the list cannot guess its length.
Widget _row(BuildContext context, ModelMessage message, bool isStreaming) =>
    SizedBox(
      height: 20 + math.Random(message.text.hashCode).nextInt(880).toDouble(),
      child: Text(message.text),
    );

void main() {
  late _Counting scroll;

  Widget page(
    ChatController controller, {
    ScrollController? scrollController,
    bool reducesMotion = false,
    Key? key,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(400, 600),
        disableAnimations: reducesMotion,
      ),
      child: Scaffold(
        body: ChatMessageList(
          key: key,
          controller: controller,
          scrollController: scrollController ?? scroll,
          messageBuilder: _row,
        ),
      ),
    ),
  );

  ChatController chatWith(List<ModelMessage> messages) {
    final controller = ChatController(initialMessages: messages);
    addTearDown(controller.dispose);
    return controller;
  }

  setUp(() {
    scroll = _Counting();
    addTearDown(scroll.dispose);
  });

  void expectAtEnd(WidgetTester tester, String last) {
    expect(scroll.position.extentAfter, lessThan(1));
    expect(
      tester.getBottomLeft(find.text(last)).dy,
      lessThanOrEqualTo(tester.getSize(find.byType(ChatMessageList)).height),
    );
    // What the list believes is its real end: it has built the last row.
    expect(find.text(last), findsOneWidget);
  }

  testWidgets('a saved long chat opens at its newest message, without an '
      'animation', (tester) async {
    final controller = chatWith(_messages(200));
    await tester.pumpWidget(page(controller));
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'message 199');
    expect(scroll.animations, 0);
    // It stays there: another look at the list changes nothing.
    final jumps = scroll.jumps;
    await tester.pumpWidget(page(controller));
    await tester.pumpAndSettle();
    expect(scroll.jumps, jumps);
  });

  testWidgets('a chat that arrives later in an open list does too', (
    tester,
  ) async {
    final backend = LocalConversationBackend(
      agent: textAgent('Hello.'),
      initial: Conversation(id: 'chat', messages: const []),
    );
    final controller = ConversationChatController(
      ConversationController(backend),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(page(controller));
    await tester.runAsync(
      () => backend.restore(
        ConversationCodec.encode(
          Conversation(
            id: 'chat',
            messages: [
              for (final (i, message) in _messages(80).indexed)
                ConversationMessage(
                  id: 'm$i',
                  role: message.role == ModelMessageRole.user
                      ? ConversationRole.user
                      : ConversationRole.assistant,
                  parts: [TextPart(id: 't$i', text: message.text)],
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'message 79');
    expect(scroll.animations, 0);
  });

  testWidgets('another chat in the same list opens at its newest message', (
    tester,
  ) async {
    await tester.pumpWidget(page(chatWith(_messages(100))));
    await tester.pumpAndSettle();
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    scroll.animations = 0;
    await tester.pumpWidget(page(chatWith(_messages(60, of: 'other '))));
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'other message 59');
    expect(scroll.animations, 0);
  });

  for (final reducesMotion in [false, true]) {
    testWidgets('a sent message comes into view when the user had scrolled up'
        '${reducesMotion ? ', at once with reduced motion' : ''}', (
      tester,
    ) async {
      final controller = chatWith(_messages(100));
      await tester.pumpWidget(page(controller, reducesMotion: reducesMotion));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ChatMessageList), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, greaterThan(200));
      scroll.animations = 0;

      final model = HoldingTextModel('reply');
      unawaited(
        controller.sendMessage(
          agent: ToolLoopAgent(model: model),
          text: 'my question',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('my question'), findsOneWidget);
      expect(scroll.position.extentAfter, lessThan(1));
      expect(scroll.animations, reducesMotion ? 0 : greaterThan(0));

      // The user reads back while the answer goes on.
      await tester.drag(find.byType(ChatMessageList), const Offset(0, 500));
      await tester.pumpAndSettle();
      final offset = scroll.offset;
      model.add(' goes on');
      // Part of the stream runs on the real event loop.
      for (var i = 0; !controller.streamingContent.endsWith('goes on'); i++) {
        expect(i, lessThan(50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pumpAndSettle();
      expect(scroll.offset, offset);
      model.finish();
      await tester.pumpAndSettle();
      expect(scroll.offset, offset);
    });
  }

  testWidgets('an offset of the app stays, and so does one that it jumps to '
      'while the list opens', (tester) async {
    final offset = _Counting(initialScrollOffset: 700);
    addTearDown(offset.dispose);
    await tester.pumpWidget(
      page(chatWith(_messages(100)), scrollController: offset),
    );
    await tester.pumpAndSettle();
    expect(offset.offset, 700);
    expect(offset.jumps + offset.animations, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(chatWith(_messages(100, of: 'new '))));
    scroll.jumpTo(300);
    await tester.pumpAndSettle();
    expect(scroll.offset, 300);
  });

  testWidgets('an offset that a PageStorage kept stays', (tester) async {
    final controller = chatWith(_messages(100));
    final bucket = PageStorageBucket();
    Widget kept(Widget child) => PageStorage(bucket: bucket, child: child);
    Widget list() => MaterialApp(
      home: kept(
        Scaffold(
          body: ChatMessageList(
            key: const PageStorageKey('chat'),
            controller: controller,
            messageBuilder: _row,
          ),
        ),
      ),
    );
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    ScrollPosition position() =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    expect(position().extentAfter, lessThan(1));
    await tester.drag(find.byType(ChatMessageList), const Offset(0, 900));
    await tester.pumpAndSettle();
    final offset = position().pixels;
    await tester.pumpWidget(MaterialApp(home: kept(const SizedBox())));
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(position().pixels, offset);
    expect(position().extentAfter, greaterThan(200));
  });

  testWidgets('a short or an empty chat does not move', (tester) async {
    for (final messages in [
      const <ModelMessage>[],
      const [ModelMessage(role: ModelMessageRole.user, content: 'Hi')],
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatMessageList(
              controller: chatWith(messages),
              scrollController: scroll,
              emptyState: const Text('Empty'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(scroll.jumps + scroll.animations, 0);
      expect(
        find.text('Empty'),
        messages.isEmpty ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('a scaffold opens a saved conversation at its newest message, '
      'without the button to go there', (tester) async {
    final conversation = ConversationController(
      LocalConversationBackend(
        agent: textAgent('Hello.'),
        initial: Conversation(
          id: 'chat',
          messages: [
            for (final (i, message) in _messages(60).indexed)
              ConversationMessage(
                id: 'm$i',
                role: message.role == ModelMessageRole.user
                    ? ConversationRole.user
                    : ConversationRole.assistant,
                parts: [
                  TextPart(
                    id: 't$i',
                    text: '${message.text} ${'word ' * (i % 7) * 30}',
                  ),
                ],
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold.conversation(
            conversationController: conversation,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('message 59'), findsOneWidget);
    expect(find.textContaining('message 0 '), findsNothing);
    expect(find.byKey(const ValueKey('scroll-to-bottom')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening the keyboard keeps the newest message visible when at '
      'the end, and does not pull a reader down', (tester) async {
    final controller = chatWith(_messages(40));
    Widget withKeyboard(double inset) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 600),
          viewInsets: EdgeInsets.only(bottom: inset),
        ),
        child: Scaffold(
          body: ChatMessageList(
            controller: controller,
            scrollController: scroll,
            messageBuilder: (_, message, _) =>
                SizedBox(height: 60, child: Text(message.text)),
          ),
        ),
      ),
    );

    await tester.pumpWidget(withKeyboard(0));
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'message 39');

    // Keyboard opens while pinned to the bottom.
    await tester.pumpWidget(withKeyboard(250));
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'message 39');

    // Keyboard closes, user scrolls up to read earlier messages.
    await tester.pumpWidget(withKeyboard(0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ChatMessageList), const Offset(0, 400));
    await tester.pumpAndSettle();
    final offset = scroll.offset;
    expect(scroll.position.extentAfter, greaterThan(200));

    // Keyboard opens while reading back: reader stays put.
    await tester.pumpWidget(withKeyboard(250));
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
  });

  testWidgets('a card that grows at the end stays where the user opened it', (
    tester,
  ) async {
    final controller = chatWith(_messages(40));
    var open = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageList(
            controller: controller,
            scrollController: scroll,
            messageBuilder: (_, message, _) => message.text != 'message 39'
                ? SizedBox(height: 60, child: Text(message.text))
                : StatefulBuilder(
                    builder: (_, set) => GestureDetector(
                      onTap: () => set(() => open = true),
                      child: SizedBox(
                        height: open ? 2000 : 60,
                        child: Text(message.text),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'message 39');
    final offset = scroll.offset;
    await tester.tap(find.text('message 39'));
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
    // Reading on in the card does not jump to its end.
    final list = tester.getCenter(find.byType(ChatMessageList));
    final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(list);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 100)));
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(offset + 100, 1));
    await tester.drag(find.byType(ChatMessageList), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(offset + 200, 21));
  });

  testWidgets('a rotation keeps the newest message in view', (tester) async {
    final controller = chatWith([
      for (final message in _messages(40))
        ModelMessage(
          role: message.role,
          content: '${message.content} ${'wrapping words ' * 18}',
        ),
    ]);
    Widget page(Size size) => MaterialApp(
      home: Scaffold(
        body: SizedBox.fromSize(
          size: size,
          child: ChatMessageList(
            controller: controller,
            scrollController: scroll,
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in const [Size(800, 400), Size(400, 800), Size(800, 400)]) {
      await tester.pumpWidget(page(size));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
    }
  });

  testWidgets('switching from a scrolled-up chat to a single-message chat '
      'opens at its end and follows new assistant messages', (tester) async {
    final first = chatWith(_messages(40));
    Widget fixedPage(ChatController controller) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 600)),
        child: Scaffold(
          body: ChatMessageList(
            controller: controller,
            scrollController: scroll,
            messageBuilder: (_, message, _) =>
                SizedBox(height: 400, child: Text(message.text)),
          ),
        ),
      ),
    );
    await tester.pumpWidget(fixedPage(first));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ChatMessageList), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, greaterThan(200));

    // Switch to a single-message chat (1 user message, fits in viewport ->
    // no scroll notification clears the stale _pinnedToBottom = false).
    final second = chatWith(const [
      ModelMessage(role: ModelMessageRole.user, content: 'Hi'),
    ]);
    await tester.pumpWidget(fixedPage(second));
    await tester.pumpAndSettle();

    // Now an assistant reply arrives (overflowing the 600px viewport).
    second.append(
      const ModelMessage(role: ModelMessageRole.assistant, content: 'Reply 1'),
    );
    second.append(
      const ModelMessage(role: ModelMessageRole.assistant, content: 'Reply 2'),
    );
    await tester.pumpAndSettle();
    expectAtEnd(tester, 'Reply 2');
  });
}
