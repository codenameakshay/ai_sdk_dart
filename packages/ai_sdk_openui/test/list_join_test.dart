import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

OpenUiSession _open(String program) {
  final session = OpenUiSession(intelligentUi)
    ..update(program, streaming: false);
  addTearDown(session.dispose);
  return session;
}

Object? _text(String expression, [String rest = '']) => _open(
  'root = Text($expression)\ngear = [{n: "tent", w: 2}, {n: "mat", w: 1}]\n'
  'food = [{n: "rice", w: 3}]\n$rest',
).root!.props['text'];

void main() {
  test('+ joins two lists, in order', () {
    expect(_text('@Join(gear.n + food.n, ", ")'), 'tent, mat, rice');
    expect(_text('@Count(gear + food + gear) + " items"'), '5 items');
    expect(_text('"" + @Sum((gear + food).w)'), '6');
    expect(_text('@Count([] + []) + ""'), '0');
    expect(
      _text(r'@Count(@Filter(all, "w", ">", 1)) + ""', 'all = gear + food'),
      '2',
    );
  });

  test('+ joins two lists of components', () {
    final session = _open(
      'root = Col(a + b)\na = [Text("one")]\n'
      'b = @Each(["two", "three"], "t", Text(t))',
    );
    expect(session.errors, isEmpty);
    expect(
      session.root!.props.elements('children').map((e) => e.props['text']),
      ['one', 'two', 'three'],
    );
  });

  test('a new list leaves the two that it joins as they are', () {
    final session = _open(
      'root = Text(@Count(all) + " " + @Count(\$a) + " " + @Count(\$b))\n'
      '\$a = [1]\n\$b = [2, 3]\nall = \$a + \$b',
    );
    expect(session.root!.props['text'], '3 1 2');
    session.field(r'$a', null).set([1, 1]);
    expect(session.root!.props['text'], '4 2 2');
  });

  // What evaluate() of lang-core 1.0.0 gives for the same text.
  for (final (expression, result) in [
    ('[1, 2] + "x"', '1,2x'),
    ('"x" + [1, 2]', 'x1,2'),
    ('"" + ([4] + 1)', '1'),
    ('"" + ([] + 1)', '1'),
    ('"" + ([1, 2] + 1)', '1'),
    ('"" + ([4] + null)', '0'),
    ('"" + (true + 1)', '2'),
    ('"" + ({a: 1} + [1])', '0'),
  ]) {
    test('$expression is $result, as in the reference', () {
      expect(_text(expression), result);
    });
  }
}
