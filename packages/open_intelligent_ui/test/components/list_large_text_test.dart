import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/pump.dart';

// The test font draws each character as a square, so the texts are short.
void main() {
  Future<void> pumpList(WidgetTester tester, double scale, String list) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpProgram(tester, 'root = $list');
    await tester.pumpAndSettle();
  }

  /// The size that [text] needs on one line, at the scale it is shown at.
  Size needed(WidgetTester tester, String text) {
    final shown = tester.widget<RichText>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    );
    final painter = TextPainter(
      text: shown.text,
      textScaler: shown.textScaler,
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    return painter.size;
  }

  final circles = find.byWidgetPredicate(
    (widget) =>
        widget is Container &&
        widget.decoration is BoxDecoration &&
        (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
  );

  for (final scale in [1.0, 1.3, 2.0, 3.0]) {
    testWidgets('times and numbers in a list show whole at $scale times the '
        'text size', (tester) async {
      await pumpList(
        tester,
        scale,
        'Col([List([ListItem("Eat", null, "9:30")]), '
        'List([ListItem("Press", null, "A")]), '
        'List([ListItem("Mix")], "number")])',
      );
      for (final marker in ['9:30', 'A', '1']) {
        final size = tester.getSize(find.text(marker));
        final whole = needed(tester, marker);
        expect(size.height, greaterThanOrEqualTo(whole.height), reason: marker);
        expect(size.width, greaterThanOrEqualTo(whole.width), reason: marker);
      }
      final number = tester.getRect(find.text('1'));
      final circle = tester.getRect(circles);
      expect(circle.expandToInclude(number), circle);
    });

    testWidgets('the ring of a timeline is beside its line of text and on the '
        'connecting line at $scale times the text size', (tester) async {
      await pumpList(
        tester,
        scale,
        'List([ListItem("Go", null, "9:30"), '
        'ListItem("See", null, "11:00")], "none", true)',
      );
      final ring = tester.getRect(circles.first);
      final title = tester.getRect(find.text('Go'));
      final time = tester.getRect(find.text('9:30'));
      final line = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.width == 1,
        ),
      );
      expect(ring.center.dy, closeTo(title.center.dy, 2 + scale));
      expect(time.center.dy, closeTo(title.center.dy, 2 + scale));
      expect(line.center.dx, closeTo(ring.center.dx, 1.5));
      expect(line.top, greaterThan(ring.bottom));
      expect(ring.left, greaterThan(time.left));
      expect(title.left, greaterThan(ring.right));
    });
  }

  for (final scale in [1.3, 2.0, 3.0]) {
    testWidgets('the text of a list in half of a phone has room beside its '
        'times at $scale times the text size', (tester) async {
      Future<double> room(double scale) async {
        await pumpList(
          tester,
          scale,
          'Grid([Card([List([ListItem("Go home", null, "9:30"), '
          'ListItem("Eat", null, "11:00")], "none", true)]), Text("x")], 2)',
        );
        return tester.getSize(find.text('Go home')).width;
      }

      final before = await room(1);
      // A row that is too narrow for its parts is an exception as well.
      expect(await room(scale), greaterThanOrEqualTo(before));
    });
  }
}
