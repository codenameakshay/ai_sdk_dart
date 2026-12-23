import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

/// Counts how often the text in it is laid out, and how often it is measured.
class _Counted extends SingleChildRenderObjectWidget {
  const _Counted({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCounted();
}

class _RenderCounted extends RenderProxyBox {
  int layouts = 0;
  int questions = 0;

  T _asked<T>(T answer) {
    questions++;
    return answer;
  }

  @override
  void performLayout() {
    layouts++;
    super.performLayout();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _asked(super.computeDryLayout(constraints));

  @override
  double computeMinIntrinsicWidth(double height) =>
      _asked(super.computeMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _asked(super.computeMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _asked(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _asked(super.computeMaxIntrinsicHeight(width));
}

String _box(String children, {String? width, double? flex}) =>
    'Box([$children], "col", 1, 1, null, null, false, '
    '${width == null ? 'null' : '"$width"'}, null, ${flex ?? 'null'})';

/// Everything that can hold other components, with [x] in it.
final _containers = <String, String Function(String x)>{
  'Row': (x) => 'Row([Caption("a"), $x], 1, "center")',
  'stretched Row': (x) =>
      'Row([Caption("a b"), $x, Caption("c")], 1, "stretch")',
  'wrapped Row': (x) => 'Row([Caption("a b"), $x], 1, "start", "start", true)',
  'Box as a row': (x) => 'Box([Caption("a"), ${_box(x)}], "row", 1)',
  'Box with a share': (x) =>
      'Row([${_box('Caption("a")', flex: 1)}, ${_box(x, flex: 2)}], 1, '
      '"stretch")',
  'Box with a percentage': (x) =>
      'Row([Caption("a"), ${_box(x, width: '90%')}], 1, "stretch")',
  'Grid': (x) => 'Grid([$x, Caption("a")], 2, 0, 1)',
  'Grid with a smallest width': (x) => 'Grid([$x, Caption("a")], 2, 20, 1)',
  'Carousel': (x) => 'Carousel([$x, Caption("a")], 640, 1)',
  'Carousel of cards': (x) =>
      'Carousel([Card([$x], "soft", 0, 0), Caption("a")], 640, 1)',
  'Flashcard': (x) => 'Flashcard($x, Caption("a"))',
  'Table': (x) => 'Table(["a", "b"], [[$x, Caption("a")]])',
  'List': (x) =>
      'List([ListItem("a", null, null, [$x, Caption("a")])], null, true)',
  'Text': (x) => 'Text(["a", $x])',
  'Pressable': (x) => 'Row([Pressable([$x]), Caption("a")], 1, "stretch")',
  'Popover': (x) => 'Popover($x, "a")',
  'Form': (x) => 'Form([$x, Caption("a")])',
};

/// [inner] in [levels] containers, which take turns.
String _nested(
  int levels,
  List<String Function(String)> containers, [
  String inner = 'Caption("end")',
]) {
  var program = inner;
  for (var i = levels - 1; i >= 0; i--) {
    program = containers[i % containers.length](program);
  }
  return program;
}

Future<OpenUiSession> _pump(
  WidgetTester tester,
  String root, {
  bool streaming = false,
  double width = 390,
  List<ActionEvent>? events,
  Map<String, OpenUiBuilder> own = const {},
}) async {
  tester.view.physicalSize = Size(width, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final session = OpenUiSession(intelligentUi)
    ..update('root = $root', streaming: streaming);
  addTearDown(session.dispose);
  final caption = intelligentUiBuilders('Caption')!;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: OpenUiView(
            session: session,
            onToAssistant: events?.add,
            builders: (name) => name == 'Caption'
                ? (context, node) => _Counted(child: caption(context, node))
                : own[name] ?? intelligentUiBuilders(name),
          ),
        ),
      ),
    ),
  );
  return session;
}

/// Six levels that measure each child and then lay it out make 64, and a row
/// that gives its height to its children comes to half as much again.
const _mostLayouts = 128;
const _mostQuestions = 100;

void _expectFewLayouts(WidgetTester tester, String where) {
  final texts = tester.allRenderObjects.whereType<_RenderCounted>();
  expect(texts, isNotEmpty, reason: where);
  for (final text in texts) {
    expect(text.layouts, lessThanOrEqualTo(_mostLayouts), reason: where);
    expect(text.questions, lessThanOrEqualTo(_mostQuestions), reason: where);
  }
}

void main() {
  for (final MapEntry(key: outer, value: a) in _containers.entries) {
    testWidgets('lays out a text a fixed number of times, however deep it is '
        'in a $outer and others', (tester) async {
      for (final MapEntry(key: inner, value: b) in _containers.entries) {
        for (final levels in const [5, 10, 20, 100]) {
          final where = '$levels levels of $outer and $inner';
          await _pump(tester, _nested(levels, [a, b]));
          expect(tester.takeException(), isNull, reason: where);
          _expectFewLayouts(tester, where);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  }

  testWidgets('lays out a text a fixed number of times for each new piece of a '
      'nested page', (tester) async {
    final program = _nested(20, [
      _containers['stretched Row']!,
      _containers['Grid']!,
      _containers['Table']!,
      _containers['Row']!,
    ]);
    final session = await _pump(tester, '', streaming: true);
    final before = <_RenderCounted, int>{};
    for (var end = 10; end < program.length + 10; end += 10) {
      final done = end >= program.length;
      session.update(
        'root = ${done ? program : program.substring(0, end)}',
        streaming: !done,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final text in tester.allRenderObjects.whereType<_RenderCounted>()) {
        final layouts = text.layouts - (before[text] ?? 0);
        expect(layouts, lessThanOrEqualTo(_mostLayouts));
        before[text] = text.layouts;
      }
    }
    expect(find.text('end'), findsOneWidget);
  });

  testWidgets('a row measures a text with a component of the app in it that '
      'has a LayoutBuilder', (tester) async {
    const program =
        'Row([Col([Text(["A", Badge("B")])]), '
        'Text("Harder to change quickly, but house sharing is an option.")])';
    await _pump(
      tester,
      program,
      own: {
        'Badge': (context, node) =>
            LayoutBuilder(builder: (context, box) => const Text('B')),
      },
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('B')).width, greaterThan(0));
  });

  for (final (name, empty) in [
    ('Row', 'Row([])'),
    ('Grid', 'Grid([])'),
    ('Carousel', 'Carousel([])'),
    ('Col with a gap', 'Col([], 2)'),
  ]) {
    testWidgets('a row measures an empty $name deep in rows', (tester) async {
      String row(String x) =>
          'Row([$x, Caption("Harder to change quickly, but house sharing or '
          'refinancing are long-term options.")], 1, "stretch")';
      await _pump(tester, _nested(7, [row], 'Col([$empty, Caption("x")])'));
      expect(tester.takeException(), isNull);
      expect(find.text('x'), findsOneWidget);
    });
  }

  testWidgets('a timer deep in a Table has the width that it needs', (
    tester,
  ) async {
    await _pump(tester, _nested(8, [_containers['Table']!], 'Timer(10, "T")'));
    expect(tester.takeException(), isNull);
  });

  for (final MapEntry(key: name, value: container) in {
    ..._containers,
    // One column: after a few levels, a half has no room for a button.
    'Grid': (String x) => 'Grid([$x, Caption("a")], 1, 0, 1)',
    'Grid with a smallest width': (String x) =>
        'Grid([$x, Caption("a")], 1, 20, 1)',
    'Table': (String x) => 'Table(["a"], [[$x], [Caption("a")]])',
  }.entries) {
    testWidgets('a button deep in a $name keeps its size and can be pressed', (
      tester,
    ) async {
      const button = 'Button("Press", @ToAssistant("pressed"))';
      await _pump(tester, _nested(1, [container], button), width: 2000);
      final size = tester.getSize(find.text('Press'));
      await tester.pumpWidget(const SizedBox());
      final events = <ActionEvent>[];
      await _pump(
        tester,
        _nested(20, [container], button),
        width: 2000,
        events: events,
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.text('Press')), size);
      await tester.ensureVisible(find.text('Press'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Press'));
      await tester.pumpAndSettle();
      expect(events, hasLength(1));
    });
  }
}
