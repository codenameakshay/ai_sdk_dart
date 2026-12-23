// ignore_for_file: implementation_imports
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_intelligent_ui_core/src/components/flex_row.dart';

const _a = Key('a');
const _b = Key('b');

Widget _box(Key key, double width, double height) =>
    SizedBox(key: key, width: width, height: height);

/// A square that fills whatever width it is given up to [width], so its height
/// follows it. It has no word that would keep it wide.
Widget _square(Key key, double width) => ConstrainedBox(
  key: key,
  constraints: BoxConstraints(maxWidth: width),
  child: const AspectRatio(aspectRatio: 1),
);

Future<void> _pump(WidgetTester tester, FlexRow row, {double width = 400}) =>
    tester.pumpWidget(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: row),
      ),
    );

RenderFlexRow _render(WidgetTester tester) =>
    tester.renderObject<RenderFlexRow>(find.byType(FlexRow));

Offset _at(WidgetTester tester, Key key) => tester.getTopLeft(find.byKey(key));

void main() {
  testWidgets('percentage flex basis keeps natural width in an unbounded row', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: FlexRow(
            children: [
              FlexRowItem(grow: 1, zeroBasis: true, child: _box(_a, 120, 20)),
            ],
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byKey(_a)), const Size(120, 20));
  });

  group('FlexRowItem', () {
    testWidgets('outside a FlexRow it reports FlexRow as the expected parent', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(children: [FlexRowItem(child: _box(_a, 10, 10))]),
        ),
      );
      final error = tester.takeException();
      expect(error, isA<FlutterError>());
      expect(error.toString(), contains('FlexRow'));
    });
  });

  group('FlexRow updates', () {
    testWidgets('a new gap moves the later children', (tester) async {
      await _pump(
        tester,
        FlexRow(children: [_box(_a, 100, 20), _box(_b, 50, 20)]),
      );
      expect(_at(tester, _b).dx, 100);
      await _pump(
        tester,
        FlexRow(gap: 10, children: [_box(_a, 100, 20), _box(_b, 50, 20)]),
      );
      expect(_at(tester, _b).dx, 110);
    });

    testWidgets('a new justify spreads the free space', (tester) async {
      await _pump(
        tester,
        FlexRow(children: [_box(_a, 100, 20), _box(_b, 50, 20)]),
      );
      expect(_at(tester, _a).dx, 0);
      await _pump(
        tester,
        FlexRow(
          justify: FlexJustify.center,
          children: [_box(_a, 100, 20), _box(_b, 50, 20)],
        ),
      );
      expect(_at(tester, _a).dx, 125);
      await _pump(
        tester,
        FlexRow(
          justify: FlexJustify.between,
          children: [_box(_a, 100, 20), _box(_b, 50, 20)],
        ),
      );
      expect(_at(tester, _b).dx, 350);
    });

    testWidgets('a new align moves children vertically', (tester) async {
      await _pump(
        tester,
        FlexRow(children: [_box(_a, 100, 20), _box(_b, 50, 40)]),
      );
      expect(_at(tester, _a).dy, 10);
      await _pump(
        tester,
        FlexRow(
          align: FlexAlign.end,
          children: [_box(_a, 100, 20), _box(_b, 50, 40)],
        ),
      );
      expect(_at(tester, _a).dy, 20);
      await _pump(
        tester,
        FlexRow(
          align: FlexAlign.start,
          children: [_box(_a, 100, 20), _box(_b, 50, 40)],
        ),
      );
      expect(_at(tester, _a).dy, 0);
    });
  });

  group('FlexRow measuring', () {
    testWidgets('the intrinsic width is the children and gaps added up', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(gap: 10, children: [_box(_a, 100, 20), _box(_b, 50, 40)]),
      );
      final row = _render(tester);
      expect(row.getMinIntrinsicWidth(double.infinity), 160);
      expect(row.getMaxIntrinsicWidth(double.infinity), 160);
    });

    testWidgets('the intrinsic height is the tallest child', (tester) async {
      await _pump(
        tester,
        FlexRow(children: [_box(_a, 100, 20), _box(_b, 50, 40)]),
      );
      final row = _render(tester);
      expect(row.getMinIntrinsicHeight(400), 40);
      expect(row.getMaxIntrinsicHeight(400), 40);
    });

    testWidgets('the intrinsic height counts children the row has squeezed', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(children: [_square(_a, 300), _square(_b, 300)]),
      );
      final row = _render(tester);
      expect(row.size.height, 200);
      expect(row.getMinIntrinsicHeight(400), 200);
      expect(row.getMaxIntrinsicHeight(400), 200);
    });

    testWidgets('the intrinsic height counts every wrapped line', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(
          wrap: true,
          gap: 10,
          children: [_box(_a, 300, 20), _box(_b, 300, 40)],
        ),
      );
      final row = _render(tester);
      expect(row.size.height, 70);
      expect(row.getMinIntrinsicHeight(400), 70);
      expect(row.getMaxIntrinsicHeight(400), 70);
    });

    testWidgets('an IntrinsicWidth parent sizes the row to its children', (
      tester,
    ) async {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: IntrinsicWidth(
            child: FlexRow(
              gap: 10,
              children: [_box(_a, 100, 20), _box(_b, 50, 40)],
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FlexRow)), const Size(160, 40));
    });

    testWidgets('a dry layout fills the width and takes the tallest child', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(gap: 10, children: [_box(_a, 100, 20), _box(_b, 50, 40)]),
      );
      expect(
        _render(tester).getDryLayout(const BoxConstraints(maxWidth: 300)),
        const Size(300, 40),
      );
    });

    testWidgets('a dry layout shrinks children that do not fit', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(gap: 10, children: [_square(_a, 100), _square(_b, 50)]),
      );
      // 160 wanted in 100: overflow 60 is shared by width, so 60 and 30 wide.
      expect(
        _render(tester).getDryLayout(const BoxConstraints(maxWidth: 100)),
        const Size(100, 60),
      );
      await _pump(
        tester,
        FlexRow(gap: 10, children: [_square(_a, 100), _square(_b, 50)]),
        width: 100,
      );
      expect(tester.getSize(find.byKey(_a)), const Size(60, 60));
      expect(tester.getSize(find.byKey(_b)), const Size(30, 30));
    });

    testWidgets(
      'a dry layout without a width limit is as wide as its children',
      (tester) async {
        await _pump(
          tester,
          FlexRow(gap: 10, children: [_box(_a, 100, 20), _box(_b, 50, 40)]),
        );
        expect(
          _render(tester).getDryLayout(const BoxConstraints()),
          const Size(160, 40),
        );
      },
    );

    testWidgets('a dry layout gives a fixed child its share of the width', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(
          children: [
            FlexRowItem(fixed: (w) => w / 2, child: _square(_a, 10)),
            FlexRowItem(spacer: true, child: const SizedBox.shrink()),
          ],
        ),
      );
      expect(
        _render(tester).getDryLayout(const BoxConstraints(maxWidth: 200)),
        const Size(200, 100),
      );
      expect(tester.getSize(find.byKey(_a)), const Size(200, 200));
    });
  });

  group('FlexRow wrapping and align-self', () {
    testWidgets('a child that does not fit starts the next line, a gap below', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(
          wrap: true,
          gap: 10,
          children: [_box(_a, 300, 20), _box(_b, 200, 40)],
        ),
      );
      expect(_at(tester, _b), const Offset(0, 30));
      expect(tester.getSize(find.byType(FlexRow)), const Size(400, 70));
      final row = _render(tester);
      expect(
        row.getDryLayout(const BoxConstraints(maxWidth: 400)),
        const Size(400, 70),
      );
      expect(row.getMinIntrinsicWidth(double.infinity), 300);
    });

    testWidgets('a Spacer and a grower take the free space of their own line', (
      tester,
    ) async {
      await _pump(
        tester,
        FlexRow(
          wrap: true,
          children: [
            _box(_a, 100, 20),
            const FlexRowItem(spacer: true, child: SizedBox.shrink()),
            _box(_b, 100, 20),
          ],
        ),
      );
      expect(_at(tester, _b), const Offset(300, 0));
      await _pump(
        tester,
        FlexRow(
          wrap: true,
          gap: 10,
          children: [
            _box(_a, 300, 20),
            FlexRowItem(
              grow: 1,
              zeroBasis: true,
              child: SizedBox(key: _b, height: 20),
            ),
          ],
        ),
      );
      expect(tester.getSize(find.byKey(_b)), const Size(90, 20));
    });

    testWidgets('each line justifies on its own', (tester) async {
      await _pump(
        tester,
        FlexRow(
          wrap: true,
          justify: FlexJustify.end,
          gap: 10,
          children: [_box(_a, 300, 20), _box(_b, 200, 40)],
        ),
      );
      expect(_at(tester, _a), const Offset(100, 0));
      expect(_at(tester, _b), const Offset(200, 30));
    });

    testWidgets('alignSelf overrides the row align', (tester) async {
      await _pump(
        tester,
        FlexRow(
          align: FlexAlign.start,
          children: [
            FlexRowItem(alignSelf: FlexAlign.center, child: _box(_a, 50, 20)),
            _box(_b, 50, 60),
          ],
        ),
      );
      expect(_at(tester, _a), const Offset(0, 20));
      await _pump(
        tester,
        FlexRow(
          children: [
            FlexRowItem(
              alignSelf: FlexAlign.stretch,
              child: SizedBox(key: _a, width: 50),
            ),
            _box(_b, 50, 60),
          ],
        ),
      );
      expect(tester.getSize(find.byKey(_a)), const Size(50, 60));
    });
  });

  testWidgets('baseline puts texts of any size on one line', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: IntrinsicHeight(
            child: FlexRow(
              align: FlexAlign.baseline,
              children: [
                Text('A', style: TextStyle(fontSize: 40, height: 1)),
                Text('b', style: TextStyle(fontSize: 10, height: 6)),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    double baseline(String text) {
      final box = tester.renderObject<RenderBox>(find.text(text));
      return box.localToGlobal(Offset.zero).dy +
          box.getDryBaseline(box.constraints, TextBaseline.alphabetic)!;
    }

    expect(baseline('A'), moreOrLessEquals(baseline('b'), epsilon: 0.01));
    final row = tester.getRect(find.byType(FlexRow));
    for (final text in ['A', 'b']) {
      final rect = tester.getRect(find.text(text));
      expect(rect.top, greaterThanOrEqualTo(row.top));
      expect(rect.bottom, lessThanOrEqualTo(row.bottom));
    }
  });

  testWidgets('a row that gets a limited height in a later frame makes room '
      'for a stretched child that grew by itself', (tester) async {
    final tall = ValueNotifier(false);
    final limited = ValueNotifier(false);
    addTearDown(tall.dispose);
    addTearDown(limited.dispose);
    // The same widget in each build, as the page in an app that changes
    // nothing but the room around it.
    final row = FlexRow(
      align: FlexAlign.stretch,
      children: [
        ValueListenableBuilder(
          valueListenable: tall,
          builder: (context, tall, _) =>
              Column(children: [_box(_a, 40, tall ? 90 : 20)]),
        ),
        _box(_b, 50, 30),
      ],
    );
    await tester.pumpWidget(
      Align(
        alignment: Alignment.topLeft,
        child: SingleChildScrollView(
          child: ValueListenableBuilder(
            valueListenable: limited,
            builder: (context, limited, child) => ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 300,
                maxHeight: limited ? 1000 : double.infinity,
              ),
              child: child,
            ),
            child: row,
          ),
        ),
      ),
    );
    expect(_render(tester).size.height, 30);
    tall.value = true;
    await tester.pump(const Duration(milliseconds: 16));
    // The stretched child has a fixed height, so the row does not know yet.
    expect(tester.takeException(), isFlutterError);
    limited.value = true;
    await tester.pump(const Duration(milliseconds: 16));
    expect(_render(tester).size.height, 90);
  });
}
