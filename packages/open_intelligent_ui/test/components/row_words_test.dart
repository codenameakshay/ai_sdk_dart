// ignore_for_file: implementation_imports
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';
import 'package:open_intelligent_ui_core/src/components/flex_row.dart';

import '../support/pump.dart';

const _long =
    'Harder to change quickly, but house sharing or refinancing are long-term '
    'options.';

/// On how many lines the text [text] stands.
int _lines(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: find.text(text), matching: find.byType(RichText)),
  );
  return {
    for (final box in paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    ))
      box.top.round(),
  }.length;
}

Future<void> _pump(
  WidgetTester tester,
  String root, {
  double width = 390,
  double textScale = 1,
  TextDirection textDirection = TextDirection.ltr,
}) async {
  tester.view.physicalSize = Size(width, 2000);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await pumpProgram(tester, 'root = $root', textDirection: textDirection);
  expect(tester.takeException(), isNull);
  // Nothing but what scrolls sideways stands out of the page.
  final view = tester.getRect(find.byType(OpenUiView));
  for (final text in find.byType(RichText).evaluate()) {
    if (Scrollable.maybeOf(text, axis: Axis.horizontal) != null) continue;
    final box = text.renderObject! as RenderBox;
    final left = box.localToGlobal(Offset.zero).dx;
    expect(left, greaterThanOrEqualTo(view.left - 0.5));
    expect(left + box.size.width, lessThanOrEqualTo(view.right + 0.5));
  }
}

String _rent([String amount = 'Text("€640", "md", null, "semibold")']) =>
    'Row([Icon("home", "sm"), Col([Text("Rent", "md", null, "semibold"), '
    'Text("$_long", "sm", "muted")], 1), Spacer(), $amount], 3, "center")';

/// Counts how often its height is asked for.
class _Counted extends SingleChildRenderObjectWidget {
  const _Counted({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCounted();
}

class _RenderCounted extends RenderProxyBox {
  static int asked = 0;

  @override
  double computeMaxIntrinsicHeight(double width) {
    asked++;
    return super.computeMaxIntrinsicHeight(width);
  }
}

void main() {
  group('an amount beside a long text stays on one line', () {
    for (final (place, program) in [
      ('in a Card', 'Card([${_rent()}])'),
      ('in a Box', 'Card([${_rent('Box([Text("€640")], null, null, 2)')}])'),
      ('in a Col', 'Card([${_rent('Col([Text("€640"), Text("due")])')}])'),
      (
        'in a Row in a Row',
        'Card([${_rent('Row([Text("€640"), Icon("check", "sm")], 1)')}])',
      ),
      ('in a Grid', 'Grid([Card([${_rent()}]), Card([Text("x")])], 1)'),
      ('in a Carousel', 'Carousel([Card([${_rent()}]), Text("x")], 300)'),
      (
        'beside a flex Box',
        'Row([Box([Text("$_long")], null, null, null, null, null, null, null, '
            'null, 5), Box([Text("€640")], null, null, null, null, null, '
            'null, null, null, 0.2)])',
      ),
    ]) {
      testWidgets(place, (tester) async {
        await _pump(tester, program);
        expect(_lines(tester, '€640'), 1);
        expect(_lines(tester, _long), greaterThan(1));
      });
    }

    testWidgets('at 200% text size', (tester) async {
      await _pump(tester, 'Card([${_rent()}])', textScale: 2);
      expect(_lines(tester, '€640'), 1);
    });

    testWidgets('from right to left', (tester) async {
      await _pump(
        tester,
        'Card([${_rent()}])',
        textDirection: TextDirection.rtl,
      );
      expect(_lines(tester, '€640'), 1);
      expect(
        tester.getRect(find.text('€640')).right,
        lessThan(tester.getRect(find.text(_long)).left),
      );
    });

    testWidgets('also when it has more than one word', (tester) async {
      await _pump(
        tester,
        'Row([Text("$_long"), Text("\$1,404.00"), Text("12 Dec")], 2)',
      );
      expect(_lines(tester, r'$1,404.00'), 1);
      expect(_lines(tester, '12 Dec'), lessThanOrEqualTo(2));
    });
  });

  testWidgets('a word longer than the row breaks, and a short one beside it '
      'does not', (tester) async {
    final word = 'Donaudampfschifffahrt' * 4;
    await _pump(tester, 'Row([Text("$word"), Text("€640")], 2)');
    expect(_lines(tester, '€640'), 1);
    expect(_lines(tester, word), greaterThan(1));
  });

  testWidgets('many amounts that do not fit share the row', (tester) async {
    await _pump(
      tester,
      'Row([${[for (var i = 0; i < 9; i++) 'Text("\$1,40$i.00")'].join(', ')}])',
    );
    final widths = {
      for (var i = 0; i < 9; i++)
        tester.getSize(find.text('\$1,40$i.00')).width.toStringAsFixed(1),
    };
    expect(widths, hasLength(1));
  });

  testWidgets('a row that wraps starts a line before a flex Box breaks a word', (
    tester,
  ) async {
    String box(String text) =>
        'Box([Text("$text")], null, null, null, null, null, null, null, null, 1)';
    await _pump(
      tester,
      'Row([${box('Refinancing')}, ${box('Responsibility')}, '
      '${box('Straightforward')}], 2, null, null, true)',
      width: 260,
    );
    for (final text in ['Refinancing', 'Responsibility', 'Straightforward']) {
      expect(_lines(tester, text), 1, reason: text);
    }
  });

  testWidgets('choices that scroll leave the room to the title', (
    tester,
  ) async {
    await _pump(
      tester,
      'Row([Title("Responsibilities", "md"), SegmentedControl("Monday", '
      '["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"])], 2)',
    );
    expect(_lines(tester, 'Responsibilities'), 1);
    expect(find.byType(SingleChildScrollView), findsWidgets);
  });

  testWidgets('a spacer takes no room that a word in a flex Box needs', (
    tester,
  ) async {
    await _pump(
      tester,
      'Row([Box([Text("Responsibility")], null, null, null, null, null, null, '
      'null, null, 1), Spacer(), Button("Go")])',
    );
    expect(_lines(tester, 'Responsibility'), 1);
  });

  // Their longest word counts as 0, so they were squeezed to nothing.
  for (final (name, program) in [
    ('a Map', 'Map([])'),
    ('a Grid with a minimum width', 'Grid([Text("a"), Text("b")], 2, 100)'),
    ('a Table', 'Table(["A", "B"], [["a", "b"]])'),
    ('choices', 'SegmentedControl("Monday", ["Monday", "Tuesday", "Sunday"])'),
    ('a field', 'Input("", "Name")'),
  ]) {
    testWidgets('$name keeps half of a row beside a word that breaks', (
      tester,
    ) async {
      final word = 'https://example.com/${'a' * 60}';
      await _pump(tester, 'Row([$program, Text("$word")], 2)');
      final row = tester.renderObject<RenderFlexRow>(
        find.byType(FlexRow).first,
      );
      final widths = <double>[];
      row.visitChildren((c) => widths.add((c as RenderBox).size.width));
      expect(widths, hasLength(2));
      expect(widths.first, closeTo(widths.last, 0.1));
    });
  }

  testWidgets('a long word in a field takes no room from what is beside it', (
    tester,
  ) async {
    await _pump(tester, 'Row([Input("", "Name"), Input("", "City")], 2)');
    final before = tester.getSize(find.byType(TextField).last);
    await tester.enterText(find.byType(TextField).first, 'w' * 15);
    await tester.pump();
    expect(tester.getSize(find.byType(TextField).last), before);
  });

  for (final (textScale, direction) in [
    (1.0, TextDirection.ltr),
    (1.3, TextDirection.rtl),
  ]) {
    testWidgets(
      'badges that leave a checkbox no room go to the next line, at a '
      'text scale of $textScale',
      (tester) async {
        const label = 'Clean the old house';
        await _pump(
          tester,
          'Card([Row([Checkbox(false, "$label"), Spacer(), Badge("Moving"), '
          'Badge("4 weeks out")], 2)])',
          width: 300,
          textScale: textScale,
          textDirection: direction,
        );
        final row = tester.renderObject<RenderFlexRow>(find.byType(FlexRow));
        // No word breaks, and nothing stands out: _pump checks that.
        expect(_lines(tester, label), lessThanOrEqualTo(4));
        expect(
          tester.getRect(find.text('4 weeks out')).top,
          greaterThan(tester.getRect(find.text(label)).bottom),
        );
        // A row or a table around it asks before it lays it out.
        expect(row.getDryLayout(row.constraints), row.size);
        expect(row.getMaxIntrinsicHeight(row.size.width), row.size.height);
      },
    );
  }

  testWidgets('a small icon stays beside a word that is too long', (
    tester,
  ) async {
    await _pump(tester, 'Row([Icon("home"), Text("${'a' * 60}")], 2)');
    final icon = tester.getRect(find.byType(FlexRowItem).first);
    final text = tester.getRect(find.byType(FlexRowItem).last);
    expect(text.left, greaterThan(icon.right));
  });

  testWidgets('a rounding error does not cut the longest word', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          child: SizedBox(
            width: 133.7,
            child: FlexRow(
              gap: 8,
              children: [
                FlexRowItem(spacer: true, child: SizedBox.shrink()),
                FlexRowItem(
                  grow: 0.2,
                  zeroBasis: true,
                  child: SizedBox(key: Key('word'), width: 51.6, height: 9),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final word = tester.renderObject<RenderBox>(find.byKey(const Key('word')));
    expect(word.size.width, greaterThanOrEqualTo(51.6));
  });

  testWidgets('rows in rows are not measured again and again', (tester) async {
    Widget rows = const _Counted(child: SizedBox(width: 9, height: 9));
    for (var i = 0; i < 12; i++) {
      rows = FlexRow(
        children: [
          FlexRowItem(
            grow: 1,
            zeroBasis: true,
            child: Column(children: [rows]),
          ),
          const FlexRowItem(child: SizedBox(width: 9, height: 9)),
        ],
      );
    }
    _RenderCounted.asked = 0;
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: rows),
    );
    expect(_RenderCounted.asked, inInclusiveRange(1, 500));
  });

  testWidgets('a child that cannot be measured does not throw in a full row', (
    tester,
  ) async {
    await _pump(
      tester,
      'Row([Grid([Text("a"), Text("b")], 2, 100), Text("$_long"), '
      'Text("€640")], 2)',
    );
    expect(_lines(tester, '€640'), 1);
  });

  testWidgets('a full row reports the height that it takes', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: FlexRow(
              gap: 8,
              children: [
                FlexRowItem(child: Text(_long, style: TextStyle(fontSize: 9))),
                FlexRowItem(child: Text('€640', style: TextStyle(fontSize: 9))),
              ],
            ),
          ),
        ),
      ),
    );
    final row = tester.renderObject<RenderBox>(find.byType(FlexRow));
    expect(row.getMinIntrinsicHeight(300), row.size.height);
    expect(row.getMaxIntrinsicHeight(300), row.size.height);
    expect(row.getDryLayout(const BoxConstraints(maxWidth: 300)), row.size);
    expect(tester.getRect(find.text('€640')).right, closeTo(300, 0.5));
  });

  for (final (name, inner) in [
    (
      'a tile in a row in another tile',
      'Pressable([Row([Pressable([Caption("A")]), Caption("B")])])',
    ),
    ('a column in a text', 'Col([Text(["A", Col([Caption("B")])])])'),
  ]) {
    testWidgets('a row measures $name', (tester) async {
      await _pump(tester, 'Row([$inner, Text("$_long")])');
      expect(find.text('B'), findsOneWidget);
      expect(tester.getSize(find.text('B')).width, greaterThan(0));
    });
  }
}
