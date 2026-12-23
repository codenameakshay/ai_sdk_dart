import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import 'support/pump.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// The color that is filled right behind [element], blended down to [box].
Color _fillBehind(Element element, Color box) {
  final layers = <Color>[];
  element.visitAncestorElements((ancestor) {
    final decoration = switch (ancestor.widget) {
      DecoratedBox(
        :final decoration,
        position: DecorationPosition.background,
      ) =>
        decoration,
      _ => null,
    };
    if (decoration case BoxDecoration(:final color?)) {
      layers.add(color);
      if (color.a == 1) return false;
    }
    return true;
  });
  return layers.reversed.fold(box, (below, layer) {
    return Color.alphaBlend(layer, below);
  });
}

void main() {
  for (final (name, theme, box) in [
    ('dark box in the light theme', OpenUiTheme.light, '#1E3A8A'),
    ('light box in the dark theme', OpenUiTheme.dark, '#FFE0B2'),
  ]) {
    final painted = theme.bg(box)!;

    testWidgets('everything in a $name can be read', (tester) async {
      await pumpProgram(
        tester,
        '''
root = Box([Button("Solid", @ToAssistant("a")), Button("Outline", @ToAssistant("a"), "outline"), Button("Danger", @ToAssistant("a"), "solid", "danger"), IconButton("plus", @ToAssistant("a"), "Add", "solid"), IconButton("minus", @ToAssistant("a"), "Less", "outline"), RadioGroup(\$a, ["Pill", "Other"], "Pills", "pills"), Checkbox(\$on, "Packed"), SegmentedControl(\$b, ["Segment", "Next"]), Input(\$t, "Name"), Select(\$c, ["Chosen", "Else"], "Pick"), DatePicker("2030-05-17", "Due"), Card([Text("In a card")]), List([ListItem("Step", null, "1")])], "col", 3, 4, "$box")
\$a = "Pill"
\$b = "Segment"
\$c = "Chosen"
\$on = true
\$t = "Ada"''',
        theme: theme,
        brightness: theme.brightness,
      );
      await tester.pumpAndSettle();

      void expectReadable(Finder finder, double least, Color? Function() ink) {
        expect(finder, findsWidgets);
        final element = finder.evaluate().first;
        final color =
            ink() ?? DefaultTextStyle.of(element).style.color ?? theme.ink;
        final fill = _fillBehind(element, painted);
        expect(
          _contrast(Color.alphaBlend(color, fill), fill),
          greaterThanOrEqualTo(least),
          reason: '$finder',
        );
      }

      for (final label in [
        'Solid',
        'Outline',
        'Danger',
        'Pill',
        'Other',
        'Segment',
        'Next',
        'Chosen',
        '05/17/2030',
        'In a card',
        'Step',
      ]) {
        final text = find.text(label);
        expectReadable(
          text,
          4.5,
          () => tester.widget<Text>(text.first).style?.color,
        );
      }
      final field = find.byType(EditableText);
      expectReadable(
        field,
        4.5,
        () => tester.widget<EditableText>(field).style.color,
      );
      for (final icon in ['plus', 'minus', 'check']) {
        final glyph = find.byWidgetPredicate(
          (widget) => widget is Glyph && widget.name == icon,
        );
        expectReadable(glyph, 3, () => tester.widget<Glyph>(glyph.first).color);
      }

      await tester.ensureVisible(find.text('05/17/2030'));
      await tester.tap(find.text('05/17/2030'));
      await tester.pumpAndSettle();
      final day = Theme.of(tester.element(find.text('17'))).colorScheme;
      expect(_contrast(day.onPrimary, day.primary), greaterThan(4.5));
      expect(_contrast(day.primary, day.surface), greaterThan(3));
      expect(_contrast(day.onSurface, day.surface), greaterThan(4.5));
    });

    testWidgets('a chosen Pressable that is a $name shows its mark', (
      tester,
    ) async {
      await pumpProgram(
        tester,
        'root = Pressable([Text("Pick")], @ToAssistant("a"), true, 4, "$box")',
        theme: theme,
        brightness: theme.brightness,
      );
      await tester.pumpAndSettle();
      final dot = [
        for (final widget in tester.widgetList<Container>(
          find.byType(Container),
        ))
          if (widget.decoration case BoxDecoration(
            shape: BoxShape.circle,
            :final color?,
          ))
            color,
      ].single;
      expect(_contrast(dot, painted), greaterThan(3));
      final onBox = OpenUiTheme.of(tester.element(find.text('Pick')));
      expect(dot, onBox.ink);
      expect(_contrast(onBox.checkInk, dot), greaterThan(3));
    });
  }

  testWidgets('a box that the page ink can be read on keeps the canvas', (
    tester,
  ) async {
    await pumpProgram(
      tester,
      'root = Box([Text("Hi")], "col", 2, 4, "#FFE0B2")',
      theme: OpenUiTheme.light,
    );
    final onBox = OpenUiTheme.of(tester.element(find.text('Hi')));
    expect(onBox.canvas, OpenUiTheme.light.canvas);
    expect(onBox.onInk, OpenUiTheme.light.onInk);
  });

  test("an app's own colors on the ink stay while they can be read", () {
    const cream = Color(0xFFFFF8E1), navy = Color(0xFF0D1B4C);
    final theme = OpenUiTheme.light.copyWith(onAccent: cream, checkInk: cream);
    final kept = theme.withInk(navy);
    expect((kept.onAccent, kept.checkInk), (cream, cream));
    final replaced = theme.withInk(const Color(0xFFFFFFFF));
    const black = Color(0xFF000000);
    expect((replaced.onAccent, replaced.checkInk), (black, black));
    expect(replaced.onTone, theme.onTone);
  });
}
