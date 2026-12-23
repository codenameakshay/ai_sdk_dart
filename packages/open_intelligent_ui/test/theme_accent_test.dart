import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import 'support/pump.dart';

const _teal = Color(0xFF00695C);
const _program = '''
root = Col([Button("Go", @ToAssistant("go")), IconButton("plus", @ToAssistant("go"), "Add", "solid"), Slider(\$n, 0, 10, 1, "Count"), Checkbox(\$on, "Pack"), RadioGroup(\$a, ["One", "Two"], "Pills", "pills"), RadioGroup(\$a, ["One", "Two"], "Cards", "cards"), RadioGroup(\$a, ["One", "Two"], "List", "list"), Pressable([Text("Pick me")], @ToAssistant("go"), true)])
\$n = 4
\$on = true
\$a = "One"''';

/// Every color that a box of the page is filled with.
Set<Color> _fills(WidgetTester tester) => {
  for (final widget in tester.allWidgets)
    if (switch (widget) {
          Container(:final decoration) => decoration,
          DecoratedBox(:final decoration) => decoration,
          _ => null,
        }
        case BoxDecoration(:final color?))
      color,
};

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  testWidgets('an accent colors what is chosen and what acts', (tester) async {
    await pumpProgram(
      tester,
      _program,
      theme: OpenUiTheme.light.copyWith(accent: _teal),
    );
    await tester.pumpAndSettle();
    expect(_fills(tester), contains(_teal));
    expect(_fills(tester), isNot(contains(OpenUiTheme.light.ink)));
    expect(
      tester.widget<SliderTheme>(find.byType(SliderTheme)).data.thumbColor,
      _teal,
    );
    for (final text in ['Go', 'One']) {
      final style = DefaultTextStyle.of(tester.element(find.text(text).first));
      final color =
          tester.widget<Text>(find.text(text).first).style?.color ??
          style.style.color;
      expect(color, const Color(0xFFFFFFFF), reason: text);
    }
    // Text that is not chosen stays as it is.
    expect(
      tester.widget<Text>(find.text('Two').first).style!.color,
      OpenUiTheme.light.ink,
    );
  });

  testWidgets('the date picker marks the day in the accent', (tester) async {
    await pumpProgram(
      tester,
      'root = DatePicker("2030-05-17", "Due")',
      theme: OpenUiTheme.light.copyWith(accent: _teal),
    );
    await tester.tap(find.text('05/17/2030'));
    await tester.pumpAndSettle();
    final scheme = Theme.of(tester.element(find.text('17'))).colorScheme;
    expect(scheme.primary, _teal);
    expect(scheme.onPrimary, const Color(0xFFFFFFFF));
  });

  for (final (box, accent, shown) in [
    // The same color, and one that is close to it: the ink of the box.
    ('#00695C', _teal, const Color(0xFFFFFFFF)),
    ('rgb(0, 95, 88)', _teal, const Color(0xFFFFFFFF)),
    ('#FFD54F', const Color(0xFFFFC107), const Color(0xFF0D0D0D)),
    ('#00695CFF', _teal, OpenUiTheme.light.ink),
    // Colors that the accent stands out from, the app's own, and a gradient.
    ('#E0F2F1', _teal, _teal),
    ('#000000', const Color(0xFFFFC107), const Color(0xFFFFC107)),
    ('surface', const Color(0xFFFFC107), const Color(0xFFFFC107)),
    ('linear-gradient(#00695C, #004D40)', _teal, _teal),
  ]) {
    testWidgets('what acts stands out from a $box box', (tester) async {
      await pumpProgram(tester, """
root = Box([Button("Go", @ToAssistant("go")), Slider(\$n, 0, 10, 1, "Count"), Checkbox(\$on, "Pack")], "col", 2, 4, "$box")
\$n = 4
\$on = true""", theme: OpenUiTheme.light.copyWith(accent: accent));
      await tester.pumpAndSettle();
      expect(_fills(tester), contains(shown));
      if (shown != accent) {
        final painted = OpenUiTheme.light.bg(box);
        expect(_fills(tester).difference({painted}), isNot(contains(accent)));
      }
      expect(
        tester.widget<SliderTheme>(find.byType(SliderTheme)).data.thumbColor,
        shown,
      );
      final go = tester.element(find.text('Go'));
      expect(
        _contrast(
          tester.widget<Text>(find.text('Go')).style?.color ??
              DefaultTextStyle.of(go).style.color!,
          shown,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  testWidgets('a chosen Pressable in the color of the accent shows its mark', (
    tester,
  ) async {
    Set<Color> marks() => {
      for (final box in tester.widgetList<Container>(find.byType(Container)))
        if (box.decoration case BoxDecoration(
          shape: BoxShape.circle,
          :final color?,
        ))
          color,
    };
    final theme = OpenUiTheme.light.copyWith(accent: _teal);
    for (final (box, shown) in [
      ('#00695C', const Color(0xFFFFFFFF)),
      ('#E0F2F1', _teal),
    ]) {
      await pumpProgram(
        tester,
        'root = Pressable([Text("Pick me")], @ToAssistant("go"), true, 4, "$box")',
        theme: theme,
      );
      await tester.pumpAndSettle();
      expect(marks(), {shown}, reason: box);
    }
  });

  test('without an accent the theme is as it was', () {
    for (final theme in [OpenUiTheme.light, OpenUiTheme.dark]) {
      expect(theme.accent, theme.ink);
      expect(theme.onAccent, theme.onInk);
      expect(theme.accentHover, theme.inkHover);
      final onBlue = theme.withInk(const Color(0xFF0000FF));
      expect(onBlue.accent, const Color(0xFF0000FF));
      // What is drawn on the ink follows it, where it could not be read.
      const white = Color(0xFFFFFFFF);
      final isDark = theme.brightness == Brightness.dark;
      final onInk = isDark ? white : theme.onInk;
      expect(onBlue.onAccent, onInk);
      expect(onBlue.checkInk, white);
    }
  });

  test('text on any accent can be read', () {
    for (final base in [OpenUiTheme.light, OpenUiTheme.dark]) {
      for (var hue = 0.0; hue < 360; hue += 15) {
        for (var lightness = 0.0; lightness <= 1; lightness += 0.05) {
          final accent = HSLColor.fromAHSL(1, hue, 1, lightness).toColor();
          final theme = base.copyWith(accent: accent);
          expect(
            _contrast(theme.onAccent, accent),
            greaterThanOrEqualTo(4.5),
            reason: '$accent',
          );
          expect(theme.checkInk, theme.onAccent);
        }
      }
    }
  });

  test('copyWith and lerp keep the accent', () {
    const white = Color(0xFFFFFFFF), pink = Color(0xFFFFC0CB);
    final theme = OpenUiTheme.light.copyWith(accent: _teal, onAccent: pink);
    expect(theme.copyWith(ink: white).accent, _teal);
    expect(theme.copyWith(ink: white).onAccent, pink);
    expect(theme.copyWith(accent: const Color(0xFF000080)).onAccent, white);
    expect(OpenUiTheme.light.lerp(theme, 0.999).accent, isNot(_teal));
    expect(
      OpenUiTheme.light.lerp(theme, 0.5).accent,
      Color.lerp(OpenUiTheme.light.ink, _teal, 0.5),
    );
    final textOnly = OpenUiTheme.light.copyWith(onAccent: pink);
    expect(textOnly.lerp(textOnly, 0.5).onAccent, pink);
    final plain = OpenUiTheme.light.lerp(OpenUiTheme.dark, 0.5);
    expect(plain.accent, plain.ink);
  });
}
