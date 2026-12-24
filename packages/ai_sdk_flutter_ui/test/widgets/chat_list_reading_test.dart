import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A chat whose answer grows by a line when the test says so.
class _Answering extends ChatController {
  _Answering({int messages = 30})
    : super(
        initialMessages: [
          for (var i = 0; i < messages; i++)
            ModelMessage(
              role: i.isEven
                  ? ModelMessageRole.user
                  : ModelMessageRole.assistant,
              content: 'message $i\n\n',
            ),
        ],
      );

  final _lines = ['answer'];

  @override
  String get streamingContent => _lines.join('\n');

  void addLine() {
    _lines.add('line ${_lines.length}');
    notifyListenersSafely(immediate: true, content: true);
  }

  void ask(String question) {
    append(ModelMessage(role: ModelMessageRole.user, content: question));
  }
}

void main() {
  late _Answering chat;
  late ScrollController scroll;
  final list = find.byType(ChatMessageList);

  setUp(() {
    chat = _Answering();
    scroll = ScrollController();
  });
  tearDown(() {
    chat.dispose();
    scroll.dispose();
  });

  Future<void> open(WidgetTester tester, {bool reducesMotion = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            disableAnimations: reducesMotion,
          ),
          child: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: ChatMessageList(
                    controller: chat,
                    scrollController: scroll,
                    messageBuilder: (_, message, _) => Focus(
                      autofocus: message.text == 'message 29\n\n',
                      // Until a finger on it moves, it can be a tap too.
                      child: GestureDetector(
                        onTap: () {},
                        child: Text(message.text),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 60,
                  child: ScrollToBottomButton(controller: scroll),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, 0);
  }

  /// 25 updates a second, as an answer arrives from a fast model. Calls
  /// [onUpdate] after each.
  Future<void> answer(
    WidgetTester tester, {
    int updates = 25,
    Future<void> Function()? onUpdate,
  }) async {
    for (var i = 0; i < updates; i++) {
      chat.addLine();
      await tester.pump(const Duration(milliseconds: 16));
      await onUpdate?.call();
      await tester.pump(const Duration(milliseconds: 24));
    }
  }

  Future<void> expectFollows(WidgetTester tester) async {
    await answer(tester);
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, lessThan(1));
    expect(find.textContaining('line'), findsOneWidget);
  }

  Future<void> expectStays(WidgetTester tester) async {
    final offset = scroll.offset;
    await answer(tester, onUpdate: () async => expect(scroll.offset, offset));
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
  }

  /// Moves [gesture] by [distance] while the answer arrives, and checks that the
  /// list moves with the finger and with nothing else.
  Future<void> drag(
    WidgetTester tester,
    TestGesture gesture,
    double distance,
  ) async {
    // The first piece only wins the gesture.
    await gesture.moveBy(Offset(0, 20 * distance.sign));
    await tester.pump();
    final start = scroll.offset;
    var moved = 0.0;
    await answer(
      tester,
      updates: 10,
      onUpdate: () async {
        await gesture.moveBy(Offset(0, distance / 10));
        moved += distance / 10;
        expect(scroll.offset, moreOrLessEquals(start - moved, epsilon: 0.01));
      },
    );
  }

  for (final distance in [30.0, 100.0, 350.0]) {
    testWidgets('a reader who drags $distance up while an answer arrives stays '
        'there', (tester) async {
      await open(tester);
      await answer(tester, updates: 5);
      final gesture = await tester.startGesture(tester.getCenter(list));
      await drag(tester, gesture, distance);
      await gesture.up();
      await expectStays(tester);

      // Again from there, which can be near the end.
      final again = await tester.startGesture(tester.getCenter(list));
      await drag(tester, again, distance);
      await again.up();
      await expectStays(tester);
    });
  }

  testWidgets(
    'a finger that slips back a little before it leaves is not on its '
    'way to the end',
    (tester) async {
      await open(tester);
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, 20));
      await gesture.moveBy(const Offset(0, 40));
      await gesture.moveBy(const Offset(0, -3));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump();
      expect(scroll.position.extentAfter, 37);
      await expectStays(tester);
    },
  );

  testWidgets('a reader 100 above the end can drag further up', (tester) async {
    await open(tester);
    scroll.jumpTo(scroll.position.maxScrollExtent - 100);
    await tester.pump();
    final gesture = await tester.startGesture(tester.getCenter(list));
    await drag(tester, gesture, 60);
    await gesture.up();
    await expectStays(tester);
  });

  testWidgets('a drag down that ends at the end follows the answer again', (
    tester,
  ) async {
    await open(tester);
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
    await expectStays(tester);

    final gesture = await tester.startGesture(tester.getCenter(list));
    await gesture.moveBy(const Offset(0, -20));
    await gesture.moveBy(Offset(0, -scroll.position.extentAfter - 50));
    // The answer goes on under the finger, and the list waits for it.
    final offset = scroll.offset;
    await answer(
      tester,
      updates: 5,
      onUpdate: () async => expect(scroll.offset, offset),
    );
    expect(scroll.position.extentAfter, greaterThan(0));
    await gesture.up();
    await expectFollows(tester);
  });

  for (final reducesMotion in [false, true]) {
    testWidgets('a finger that rests on the end holds the list, which catches '
        'up when it leaves'
        '${reducesMotion ? ', with reduced motion' : ''}', (tester) async {
      await open(tester, reducesMotion: reducesMotion);
      final gesture = await tester.startGesture(tester.getCenter(list));
      await expectStays(tester);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, lessThan(1));
      await expectFollows(tester);
    });
  }

  testWidgets('a mouse wheel stops and starts it too', (tester) async {
    await open(tester);
    await answer(tester, updates: 5);
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(list));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -30)));
    await expectStays(tester);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 10)));
    await expectStays(tester);
    await tester.sendEventToBinding(
      mouse.scroll(Offset(0, scroll.position.extentAfter + 100)),
    );
    await expectFollows(tester);
  });

  testWidgets('so does a trackpad', (tester) async {
    await open(tester);
    await answer(tester, updates: 5);
    Future<void> pan(double distance) async {
      final fingers = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final center = tester.getCenter(list);
      await fingers.panZoomStart(center);
      for (var i = 1; i <= 10; i++) {
        await fingers.panZoomUpdate(center, pan: Offset(0, distance * i / 10));
        await answer(tester, updates: 1);
      }
      await fingers.panZoomEnd();
    }

    await pan(80);
    await tester.pumpAndSettle();
    await expectStays(tester);
    await pan(-scroll.position.extentAfter - 1000);
    await expectFollows(tester);
  });

  testWidgets('so does the keyboard, whenever its key is pressed', (
    tester,
  ) async {
    await open(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    await answer(tester, updates: 5);
    final before = scroll.offset;
    await press(LogicalKeyboardKey.arrowUp);
    // The next piece of the answer comes before the key has moved anything.
    await answer(tester, updates: 5);
    expect(scroll.offset, lessThan(before));
    await tester.pumpAndSettle();
    await expectStays(tester);
    while (scroll.position.extentAfter > 0) {
      await press(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await expectFollows(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('the button to the end starts it, although the end moves on', (
    tester,
  ) async {
    await open(tester);
    await tester.fling(list, const Offset(0, 300), 2000);
    await tester.pump(const Duration(milliseconds: 100));
    // While the list still flies up.
    await tester.tap(find.byKey(const ValueKey('scroll-to-bottom')));
    await expectFollows(tester);
  });

  testWidgets('on the way to a sent message, a finger holds the list and a '
      'drag up stops it', (tester) async {
    await open(tester);
    Future<TestGesture> askAndTouch(String question) async {
      await tester.drag(list, const Offset(0, 400));
      await tester.pumpAndSettle();
      chat.ask(question);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(scroll.position.isScrollingNotifier.value, isTrue);
      final gesture = await tester.startGesture(tester.getCenter(list));
      await expectStays(tester);
      expect(scroll.position.extentAfter, greaterThan(100));
      return gesture;
    }

    final touch = await askAndTouch('first');
    await touch.up();
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter, lessThan(1));
    await expectFollows(tester);

    final gesture = await askAndTouch('second');
    await drag(tester, gesture, 40);
    await gesture.up();
    await expectStays(tester);
  });

  testWidgets('a bounce at the start of a short chat does not go to its end', (
    tester,
  ) async {
    chat.dispose();
    chat = _Answering(messages: 0);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: ChatMessageList(
            controller: chat,
            scrollController: scroll,
            messageBuilder: (_, message, _) => Text(message.text),
          ),
        ),
      ),
    );
    while (scroll.position.maxScrollExtent < 60) {
      chat.addLine();
      await tester.pumpAndSettle();
    }
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    await expectStays(tester);
  });
}
