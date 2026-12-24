import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

/// Runs [body], which has to end soon: one second here, a few in JavaScript.
/// Without a limit these programs take minutes or use up the memory.
Future<T> _fast<T>(Future<T> Function() body) async {
  final watch = Stopwatch()..start();
  final result = await body();
  expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  return result;
}

/// The settled page of [program].
Future<OpenUiSession> _open(
  String program, {
  Map<String, Object?> state = const {},
  Object? rows,
  void Function(List<OpenUiError> errors)? onError,
  ValidationPolicy policy = const ValidationPolicy(),
}) => _fast(() async {
  final session = OpenUiSession(
    intelligentUi,
    initialState: state,
    policy: policy,
    onError: onError,
    tools: [OpenUiTool(name: 'rows', call: (_) async => rows)],
  )..update(program, streaming: false);
  addTearDown(session.dispose);
  await pumpEventQueue();
  session.root;
  return session;
});

List<OpenUiElement> _children(OpenUiSession session) =>
    session.root!.props.elements('children');

final class _Field implements ComponentSpec {
  const _Field();
  @override
  String get typeName => 'Field';
  @override
  String get description => '';
  @override
  Map<String, Schema> get props => {'input': S.any().reactive()};
}

final _boundLibrary = OpenUiLibrary(
  root: const _Field(),
  components: const [_Field()],
);

final _long = 'x' * 4000;

/// A statement for each of [names] that joins the next one twice.
String _doubling(List<String> names) => [
  for (var i = 0; i + 1 < names.length; i++)
    '${names[i]} = ${names[i + 1]} + ${names[i + 1]}',
  '${names.last} = "$_long"',
].join('\n');

void main() {
  group('a text over 1,000,000 characters is empty, with one error,', () {
    for (final (name, value, statements, error) in [
      (
        'from @Replace in @Replace',
        '@Replace(@Replace(@Replace(t, "x", t), "x", t), "x", t)',
        't = "${'x' * 200}"',
        '@Replace: more than 1000000 characters',
      ),
      (
        'from @Join',
        '@Join(@Range(1, 1000), t)',
        't = "$_long"',
        '@Join: more than 1000000 characters',
      ),
      (
        'from @Join of long lists',
        '@Join(@Each(@Range(1, 1000), "i", [@Range(1, 1000)]))',
        '',
        '@Join: more than 1000000 characters',
      ),
      (
        'from "+"',
        'a',
        _doubling(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'j']),
        '"+": more than 1000000 characters',
      ),
      (
        'from "+" with more after it',
        'b + b + b + b + b',
        _doubling(['b', 'c', 'd', 'e', 'f', 'g', 'h']),
        '"+": more than 1000000 characters',
      ),
      (
        'from "+" with a list',
        '"" + @Each(@Range(1, 1000), "i", b)',
        _doubling(['b', 'c']),
        '"+": more than 1000000 characters',
      ),
    ]) {
      test(name, () async {
        final session = await _open(
          'root = Col([Text("rest"), Text($value), Text("end")])\n$statements',
        );
        final texts = [
          for (final child in _children(session)) child.props['text'],
        ];
        expect(texts, ['rest', null, 'end']);
        expect(session.issues, [
          'Evaluating prop "text" on Text failed: $error',
        ]);
      });
    }

    test('and one below it is whole', () async {
      final session = await _open(
        'root = Col([Text(@Replace(t, "x", "yy")), Text(a)])\n'
        't = "$_long"\n${_doubling(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'])}',
      );
      expect(_children(session).first.props['text'], 'y' * 8000);
      expect(_children(session).last.props['text'], 'x' * 512000);
      expect(session.issues, isEmpty);
    });

    test('and a list of records with long texts is still short', () async {
      final session = await _open(
        r'root = Text("Rows: " + $rows)',
        state: {
          r'$rows': [
            for (var i = 0; i < 100; i++) {'text': 'x' * 20000},
          ],
        },
      );
      expect(
        session.root!.props['text'],
        'Rows: ${List.filled(100, '[object Object]').join(',')}',
      );
      expect(session.issues, isEmpty);
    });
  });

  group('one page builds only so much, with one error,', () {
    const most = 'the answer builds too much text or too many items';
    for (final (name, value, statements) in [
      (
        'in a list of long texts',
        '@Each(@Range(1, 10000), "i", Text(a + i))',
        _doubling(['a', 'b', 'c', 'd', 'e', 'f', 'g']),
      ),
      (
        'in a list of replaced texts',
        '@Each(@Range(1, 10000), "i", Text(@Replace(t, "x", "abcdefgh" + i)))',
        't = "$_long"',
      ),
      (
        'in loops inside loops',
        '@Each(@Range(1, 10000), "i", Col(@Each(@Range(1, 10000), "j", "x")))',
        '',
      ),
      (
        'in records that each round holds',
        '@Each(@Range(0, 1000), "i", @Each(@Range(0, 1000), "j", '
            '{${[for (var k = 0; k < 100; k++) 'k$k: 1'].join(', ')}}))',
        '',
      ),
      (
        'in lists that each round holds',
        '@Each(@Range(0, 1000), "i", @Each(@Range(0, 1000), "j", '
            '[${List.filled(500, '1').join(', ')}]))',
        '',
      ),
      (
        'in components that each round holds',
        '@Each(@Range(0, 1000), "i", @Each(@Range(0, 1000), "j", '
            '${'Col([' * 40}"x"${'])' * 40}))',
        '',
      ),
      (
        'in lists that every row picks from a list',
        '@Each(r, "a", Text(r.n))',
        'r = @Each(@Range(1, 10000), "i", {n: i})',
      ),
    ]) {
      test(name, () async {
        final session = await _open(
          'root = Col([Text("rest"), Col($value), Text("end")])\n$statements',
        );
        expect(_children(session).first.props['text'], 'rest');
        expect(_children(session)[1].props.elements('children'), isEmpty);
        expect(_children(session).last.props['text'], 'end');
        expect(session.issues, hasLength(1));
        expect(session.issues.single, endsWith(': $most'));
      });
    }

    test('also when each row of a list has a text that is too long', () async {
      final session = await _open(
        'root = Col([Col(@Each(@Range(0, 10000), "i", '
        'Text(@Replace(a, "x", "abcdefgh" + i)))), Text("end")])\n'
        '${_doubling(['a', 'b', 'c', 'd', 'e', 'f'])}',
      );
      expect(_children(session).last.props['text'], 'end');
      expect(session.issues, hasLength(1));
      expect(session.issues.single, contains('@Replace: more than 1000000'));
    });

    test('in a long calculation that each round does', () async {
      final session = await _open(
        'root = Col([Text("rest"), Text("n" + @Count(@Each(@Range(0, 1000), "i", '
        '@Each(@Range(0, 1000), "j", ${List.filled(300, 'j').join(' * ')}))))])',
      );
      expect(_children(session).first.props['text'], 'rest');
      expect(session.issues.single, endsWith(': $most'));
    });

    test('and a table of 100,000 rows from a Query is below it', () async {
      final session = await _open(
        'root = Col(@Each(q, "r", Row([${[for (var i = 0; i < 8; i++) 'Text(r.f$i)'].join(', ')}])))\n'
        'q = Query("rows", {}, [])',
        rows: [
          for (var i = 0; i < 100000; i++)
            {for (var f = 0; f < 8; f++) 'f$f': 'Cell $i'},
        ],
      );
      expect(_children(session), hasLength(100000));
      expect(session.issues, isEmpty);
    }, testOn: 'vm');

    test('in what a Query sends', () async {
      final session = await _open(
        'root = Text("rest" + q.a)\n'
        'q = Query("rows", {x: @Each(@Range(1, 10000), "i", '
        '@Each(@Range(1, 10000), "j", 1))}, {a: "!"})',
        rows: {'a': '!'},
      );
      expect(session.root!.props['text'], 'rest!');
      expect(session.issues, ['@Each: $most']);
    });

    test('and a table of 10,000 rows is far below it', () async {
      final session = await _open(
        'root = Col(@Each(@Range(0, 10000), "i", Row(@Each(@Range(0, 12), '
        '"j", Text("Some fifty characters of text for the cell " + i + j)))))',
      );
      expect(_children(session), hasLength(10000));
      expect(_children(session).last.props.elements('children'), hasLength(12));
      expect(session.issues, isEmpty);
    });
  });

  test(
    'many defaults that each build too much end soon, with one error',
    () async {
      final session = await _open(
        [
          r'root = Col([Text("rest"), Text("sum " + $sum)])',
          r'$sum = 1 + 2',
          for (var i = 0; i < 40; i++)
            '\$n$i = @Count(@Each(@Range(0, 10000), "a", '
                '@Count(@Each(@Range(0, 10000), "b", 1))))',
        ].join('\n'),
      );
      expect(_children(session).first.props['text'], 'rest');
      expect(_children(session).last.props['text'], 'sum 3');
      expect(session.issues, [
        r'The default of $n0 is too large: @Each: the answer builds too much '
            'text or too many items',
      ]);
    },
  );

  group('a step that repeats a variable', () {
    for (final (name, value, start) in [
      ('as text', r'$a + $a', '"abcd"'),
      ('in a list', r'[$a, $a]', '1'),
      ('in a record', r'{x: $a, y: $a}', '1'),
      ('with another one', r'[$a, $b]', '1'),
    ]) {
      test('$name fails when the value is too large', () async {
        final steps = [
          for (var i = 0; i < 40; i++) ...[
            '@Set(\$a, $value)',
            if (name == 'with another one') r'@Set($b, [$a, $b])',
          ],
        ].join(', ');
        final session = await _open(
          'root = Col([Text("rest"), Button("Go", Action([$steps, '
          '@Set(\$done, true)]))])\n\$a = $start\n\$b = 1\n\$done = false',
        );
        Object? kept;
        for (var tap = 0; tap < 3; tap++) {
          await _fast(
            () => session.run(
              _children(session).last.props.action('action'),
              label: 'Go',
              emit: (_) {},
            ),
          );
          await _fast(() async => jsonEncode(session.state));
          expect(_children(session).first.props['text'], 'rest');
          // One for each variable.
          expect(session.issues.length, inInclusiveRange(1, 2));
          expect(
            session.issues,
            everyElement(
              matches(
                r'^@Set\(\$[ab]\): (the value is too large|'
                r'"\+": more than 1000000 characters)$',
              ),
            ),
          );
          expect(session.state[r'$done'], isFalse);
          final now = jsonEncode(session.state);
          expect(now.length, inInclusiveRange(1000, 3000000));
          expect(now, kept ?? now);
          kept = now;
        }
      });
    }

    test(
      'may write a large Query result, and small values next to it',
      () async {
        final session = await _open(
          'root = Button("Go", Action([@Set(\$all, rows), '
          '@Set(\$some, @Filter(\$all, "n", "<", 10)), @Set(\$name, "Anna")]))\n'
          'rows = Query("rows", {}, [])\n'
          r'$all = []'
          '\n'
          r'$some = []'
          '\n'
          r'$name = ""',
          rows: [
            for (var i = 0; i < 50000; i++) {'n': i, 'name': 'Row $i'},
          ],
        );
        await session.run(
          session.root!.props.action('action'),
          label: 'Go',
          emit: (_) {},
        );
        expect(session.issues, isEmpty);
        expect(session.state[r'$all'], hasLength(50000));
        expect(session.state[r'$some'], hasLength(10));
        expect(session.state[r'$name'], 'Anna');
      },
    );

    test('may keep large lists next to a large saved one', () async {
      final row = {for (var i = 0; i < 12; i++) 'field$i': 'text $i'};
      final rows = [
        for (var i = 0; i < 5000; i++) {...row, 'n': i},
      ];
      final session = await _open(
        r'root = Button("Go", Action([@Set($seen, @Filter($rows, "n", ">", 9)), '
        r'@Set($a, @Filter(q, "n", ">", 9)), @Set($b, @Sort(q, "n", "desc")), '
        r'@Set($c, q)]))'
        '\n'
        'q = Query("rows", {}, [])\n'
        r'$rows = []'
        '\n'
        r'$seen = []'
        '\n'
        r'$a = []'
        '\n'
        r'$b = []'
        '\n'
        r'$c = []',
        state: {r'$rows': rows.take(2500).toList()},
        rows: rows,
      );
      await session.run(
        session.root!.props.action('action'),
        label: 'Go',
        emit: (_) {},
      );
      expect(session.issues, isEmpty);
      expect(session.state[r'$seen'], hasLength(2490));
      expect(session.state[r'$c'], hasLength(5000));
    });

    test('may add a field to each row of a Query or a Mutation', () async {
      final session = await _open(
        r'root = Button("Go", Action([@Run(m), @Set($saved, m.data), '
        r'@Set($all, {rows: q, at: 1}), @Set($marked, @Each(q, "r", '
        r'{n: r.n, name: r.name, price: r.price, picked: false, label: r.name '
        r'+ " x" + r.n, total: r.price * r.n, tax: r.price * 0.2, note: "", '
        r'unit: "EUR"}))]))'
        '\n'
        'q = Query("rows", {}, [])\n'
        'm = Mutation("rows", {})\n'
        r'$saved = []'
        '\n'
        r'$all = []'
        '\n'
        r'$marked = []',
        rows: [
          for (var i = 0; i < 60000; i++)
            {'n': i, 'name': 'Row $i', 'price': i * 2},
        ],
      );
      await session.run(
        session.root!.props.action('action'),
        label: 'Go',
        emit: (_) {},
      );
      expect(session.issues, isEmpty);
      expect(session.state[r'$saved'], hasLength(60000));
      expect((session.state[r'$all']! as Map)['rows'], hasLength(60000));
      expect(session.state[r'$marked'], hasLength(60000));
    });

    test('ends when a tool gives back what it got', () async {
      final session =
          OpenUiSession(
            intelligentUi,
            tools: [
              OpenUiTool(
                name: 'save',
                call: (args) async => {'saved': args['a']},
              ),
            ],
          )..update(
            r'root = Button("Go", Action([@Run(m), @Set($a, [m.data.saved, '
            r'm.data.saved])]))'
            '\n'
            r'm = Mutation("save", {a: $a})'
            '\n'
            r'$a = "0123456789012345678901234567890123456789"',
            streaming: false,
          );
      addTearDown(session.dispose);
      await _fast(() async {
        for (var tap = 0; tap < 30 && session.issues.isEmpty; tap++) {
          await session.run(
            session.root!.props.action('action'),
            label: 'Go',
            emit: (_) {},
          );
        }
      });
      expect(session.issues, [r'@Set($a): the value is too large']);
    }, testOn: 'vm');

    test('is stopped in the binding of a control too', () async {
      final session = OpenUiSession(_boundLibrary)
        ..update('root = Field(\$a = [\$a, \$a])\n\$a = "x"', streaming: false);
      addTearDown(session.dispose);
      await _fast(() async {
        for (var i = 0; i < 40; i++) {
          session.field('input', session.root!.props['input']).set('typed');
        }
      });
      expect(session.issues, [r'$a: the value is too large']);

      // What the user gives has no limit of its own.
      final plain = OpenUiSession(_boundLibrary)
        ..update('root = Field(\$a)\n\$a = ""', streaming: false);
      addTearDown(plain.dispose);
      final pasted = 'x' * 2400000;
      plain.field('input', plain.root!.props['input']).set(pasted);
      expect(plain.state[r'$a'], pasted);
      expect(plain.issues, isEmpty);
      expect(jsonEncode(session.state).length, lessThan(20000000));
    });

    test('may filter a very large saved list', () async {
      final session = await _open(
        r'root = Button("Go", Action([@Set($some, @Filter($rows, "n", "<", 500))]))'
        '\n'
        r'$rows = []'
        '\n'
        r'$some = []',
        state: {
          r'$rows': [
            for (var i = 0; i < 100000; i++) {'n': i, 'name': 'Row $i'},
          ],
        },
      );
      await session.run(
        session.root!.props.action('action'),
        label: 'Go',
        emit: (_) {},
      );
      expect(session.issues, isEmpty);
      expect(session.state[r'$some'], hasLength(500));
    });

    test('has no error any more when it works again', () async {
      List<OpenUiError>? told;
      final session = await _open(
        r'root = Col([Button("Grow", Action([@Set($a, @Each(@Range(0, 1000), '
        r'"i", $long))])), Button("Go", Action([@Set($a, 1)]))])'
        '\n'
        '\$a = 1\n\$long = "$_long"',
        onError: (errors) => told = errors,
      );
      Future<void> tap(int index) => session.run(
        _children(session)[index].props.action('action'),
        label: 'Go',
        emit: (_) {},
      );
      await tap(0);
      expect(session.issues, [r'@Set($a): the value is too large']);
      expect(session.state[r'$a'], 1);
      expect(told, hasLength(1));
      await tap(1);
      expect(session.issues, isEmpty);
      expect(session.state[r'$a'], 1);
      expect(told, isEmpty);
    });

    test('may still change a small value next to a large saved one', () async {
      final session = await _open(
        r'root = Button("Go", Action([@Set($name, "Anna Maria"), '
        r'@Set($rows, @Filter($rows, "n", ">", 5))]))'
        '\n'
        r'$rows = []'
        '\n'
        r'$name = ""',
        state: {
          r'$rows': [
            for (var i = 0; i < 60000; i++) {'n': i, 'name': 'Row $i'},
          ],
        },
      );
      await session.run(
        session.root!.props.action('action'),
        label: 'Go',
        emit: (_) {},
      );
      expect(session.issues, isEmpty);
      expect(session.state[r'$name'], 'Anna Maria');
      expect(session.state[r'$rows'], hasLength(59994));
    });

    test('MovingAvg with a large window runs in linear time', () async {
      final watch = Stopwatch()..start();
      final session = await _open(
        r'root = Col([Text(@Last(@MovingAvg($rows, "", 15000)) + ""), '
        r'Text(@Join(@MovingAvg([1e16, 1, 1, 1], "", 2)))])'
        '\n'
        r'$rows = []',
        state: {
          r'$rows': [for (var i = 1; i <= 30000; i++) i],
        },
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(session.issues, isEmpty);
      expect(_children(session).first.props['text'], '22500.5');
      expect(
        _children(session).last.props['text'],
        '10000000000000000, 5000000000000000, 1, 1',
      );
    });
  });
}
