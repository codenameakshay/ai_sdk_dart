import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:test/test.dart';

final class _Spec implements ComponentSpec {
  const _Spec(this.typeName, this.props);
  @override
  final String typeName;
  @override
  String get description => '';
  @override
  final Map<String, Schema> props;
}

final _library = OpenUiLibrary(
  root: _Spec('Out', {'value': S.any()}),
  components: [
    _Spec('Out', {'value': S.any()}),
    _Spec('Tap', {'action': actionSchema}),
  ],
);

/// The settled page of [program], which has to be there in a moment.
OpenUiSession _open(String program, {Map<String, Object?> saved = const {}}) {
  final session = OpenUiSession(_library, initialState: saved);
  addTearDown(session.dispose);
  _fast(() {
    session.update(program, streaming: false);
    session.root;
  });
  return session;
}

void _fast(void Function() run) {
  final watch = Stopwatch()..start();
  run();
  expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
}

List<OpenUiElement> _elements(Object? value) => switch (value) {
  OpenUiElement() => [value, ..._elements(value.props['value'])],
  List() => [for (final item in value) ..._elements(item)],
  Map() => [for (final item in value.values) ..._elements(item)],
  _ => const [],
};

List<Object?> _texts(OpenUiSession session) => [
  for (final element in _elements(session.root))
    if (element.props['value'] case final String text) text,
];

List<String> _messages(OpenUiSession session) => [
  for (final error in session.errors) error.message,
];

const _cycle = r'Evaluating prop "value" on Out failed: $x contains itself';

void main() {
  group('a variable that contains itself', () {
    for (final (name, value) in [
      ('once', r'[Out($x)]'),
      ('twice', r'[Out($x), Out($x)]'),
      ('three times', r'[Out($x), Out($x), Out($x)]'),
      ('as one component', r'Out($x)'),
      ('in a record', r'[Out({a: $x, b: $x})]'),
      ('in a list', r'[Out([$x, [$x]])]'),
      ('in a choice', r'[Out(true ? $x : 1), Out(false || Out($x))]'),
      ('in a loop', r'[Out(@Each([1, 2, 3], "i", Out($x))), Out($x)]'),
      ('in a loop over itself', r'[Out(@Each($x, "i", i)), Out($x)]'),
    ]) {
      test('$name shows the rest of the page and names it', () {
        final session = _open(
          'root = Out([Out("before"), Out(\$x), Out("after")])\n\$x = $value',
        );
        expect(_texts(session), ['before', 'after']);
        expect(_messages(session), [_cycle]);
        expect(session.errors.single.code, OpenUiErrorCode.runtimeError);
      });
    }

    test('keeps what else it holds', () {
      final session = _open(
        'root = Out(\$x)\n'
        r'$x = [Out("first"), Out($x), Out(["with it", $x]), Out("last")]',
      );
      expect(_texts(session), containsAllInOrder(['first', 'last']));
      expect(_messages(session), [_cycle]);
    });

    test('through a record in components of a loop', () {
      final session = _open(
        'root = Out([Out("rest"), '
        '@Each([1], "i", ${'Out(' * 24}\$x${')' * 24})])\n'
        r'$x = {a: Out($x), b: Out($x)}',
      );
      expect(_texts(session), contains('rest'));
      expect(_messages(session), [_cycle]);
    });

    test('through expressions that build a new component each time', () {
      final session = _open(
        'root = Out([Out("rest"), Out(@Each([1, 2], "i", Out(\$x)))])\n'
        r'$x = [(Out({a: $x}) || 1), (Out([$x]) || 1)]',
      );
      expect(_texts(session), ['rest']);
      expect(_messages(session), [_cycle]);
    });

    test('through other variables gives one error for each', () {
      final both = _open(
        'root = Out([Out("rest"), Out(\$x)])\n'
        r'$x = [Out($y), Out($y)]'
        '\n'
        r'$y = [Out($x), Out($x)]',
      );
      expect(_texts(both), ['rest']);
      expect(_messages(both), [_cycle, _cycle.replaceFirst('x', 'y')]);

      final names = [for (var i = 0; i < 12; i++) '\$v$i'];
      final all = _open(
        [
          r'root = Out([Out("rest"), Out($v0)])',
          for (final name in names)
            '$name = [${names.map((n) => 'Out($n)').join(', ')}]',
        ].join('\n'),
      );
      expect(_texts(all), ['rest']);
      expect(all.errors.length, lessThanOrEqualTo(names.length + 1));
    });

    test('while the answer streams one character at a time', () {
      const program =
          'root = Out([Out("rest"), Out(\$x)])\n'
          r'$x = [Out($x), Out($x), Out($x)]';
      final answers = OpenUiAnswers(library: _library);
      addTearDown(answers.dispose);
      _fast(() {
        for (final char in program.split('')) {
          answers.append('m', char);
          answers.sessionOf('m')?.root;
        }
        answers.finish('m');
      });
      final session = answers.sessionOf('m')!;
      expect(_texts(session), ['rest']);
      expect(_messages(session), [_cycle]);
    });

    test('after a tap set it', () async {
      final session = _open(
        'root = Out([Out("rest"), Out(\$x), '
        r'Tap(Action([@Set($x, [Out($x), Out($x)])]))])'
        '\n'
        r'$x = "start"',
      );
      expect(_texts(session), ['rest', 'start']);

      final tap = _elements(
        session.root,
      ).singleWhere((element) => element.typeName == 'Tap');
      await session.run(tap.props.action('action'), label: 'Go', emit: (_) {});
      _fast(() => session.root);
      expect(_texts(session), ['rest']);
      expect(_messages(session), [_cycle]);
    });

    test('after a restore', () {
      const program =
          'root = Out([Out("rest"), Out(\$x), Out(\$on ? \$x : "off")])\n'
          '\$on = false\n'
          r'$x = [Out($x), Out($x)]';
      final saved = {..._open(program).state, r'$on': true};
      final session = _open(program, saved: saved);
      expect(_texts(session), contains('rest'));
      final fresh = _open(program, saved: {r'$on': true});
      expect(_texts(fresh), ['rest']);
      expect(_messages(fresh), [_cycle]);
    });
  });

  group('variables that repeat each other', () {
    /// Each variable shows the next one twice.
    String doubling(int count) => [
      r'root = Out([Out("rest"), Out($v1)])',
      for (var i = 1; i < count; i++)
        '\$v$i = [Out(\$v${i + 1}), Out(\$v${i + 1})]',
      '\$v$count = [Out("end")]',
    ].join('\n');

    test('stop at a limit, with one error that names one', () {
      final session = _open(doubling(40));
      expect(_texts(session).first, 'rest');
      expect(_elements(session.root).length, lessThan(12000));
      expect(
        _messages(session).single,
        allOf(
          startsWith(r'Evaluating prop "value" on Out failed: $v'),
          endsWith(
            'is repeated too often by variables that read each other '
            '(more than 10000 times)',
          ),
        ),
      );
    });

    test('below the limit show everything', () {
      final session = _open(doubling(11));
      expect(_texts(session).where((text) => text == 'end'), hasLength(1024));
      expect(session.errors, isEmpty);
    });

    test('in expressions stop at the limit too', () {
      final session = _open(
        [
          r'root = Out([Out("rest"), Out($v1)])',
          for (var i = 1; i < 40; i++)
            '\$v$i = [Out(true ? Out([\$v${i + 1}]) : 1), '
                'Out(false || Out(\$v${i + 1}))]',
          r'$v40 = [Out("end")]',
        ].join('\n'),
      );
      expect(_texts(session).first, 'rest');
      expect(_elements(session.root).length, lessThan(12000));
      expect(_messages(session).single, contains('is repeated too often'));
    });

    test('count the components of a component that has no expressions', () {
      final large = 'Out([${List.filled(400, 'Out("text")').join(', ')}])';
      final session = _open(
        doubling(40).replaceFirst('[Out("end")]', '[$large]'),
      );
      expect(_elements(session.root).length, lessThan(12000));
      expect(session.errors, hasLength(1));
    });

    test('in lists, in components of a loop, stop too', () {
      final session = _open(
        'root = Out([Out("rest"), '
        '@Each([1], "i", ${'Out(' * 24}\$x${')' * 24})])\n'
        r'$x = [$x, $x]',
      );
      expect(_texts(session), contains('rest'));
      expect(_messages(session).single, contains(r'$x is repeated too often'));
    });
  });

  test('a variable may read itself where that ends', () {
    final session = _open(
      'root = Out(\$x)\n'
      r'$x = [Out("" + @Count($x) + " items"), Out("a"), Out($x[1])]',
    );
    expect(_texts(session), ['3 items', 'a', 'a']);
    expect(session.errors, isEmpty);
  });

  test('a loop may show the same component in many rows', () {
    final rows = List.filled(5000, 1).join(', ');
    final session = _open(
      'root = Out(@Each([$rows], "i", Out(\$card)))\n'
      r'$card = [Out([Out("a"), "b"])]',
    );
    expect(_texts(session).where((text) => text == 'a'), hasLength(5000));
    expect(session.errors, isEmpty);
  });

  test('a component of a shared component counts once in each row', () {
    final rows = List.filled(1500, 1).join(', ');
    final session = _open(
      'root = Out(@Each([$rows], "i", Out(Out(\$outer))))\n'
      '\$name = "n"\n'
      '\$outer = [Out(\$card)]\n'
      r'$card = [Out([$name, Out("a"), Out("b"), Out("c")])]',
    );
    expect(_texts(session).where((text) => text == 'c'), hasLength(1500));
    expect(session.errors, isEmpty);
  });

  test('a loop may show a card of many components in many rows', () {
    final rows = List.filled(3000, 1).join(', ');
    final session = _open(
      'root = Out(@Each([$rows], "i", Out(\$card)))\n'
      '\$name = "n"\n'
      '\$card = [Out([${List.filled(8, r'Out($name)').join(', ')}])]',
    );
    expect(_texts(session), hasLength(24000));
    expect(session.errors, isEmpty);
  });

  test('many variables that all show each other end soon', () {
    final names = [for (var i = 0; i < 80; i++) '\$v$i'];
    final session = _open(
      [
        r'root = Out([Out("rest"), Out($v0)])',
        for (final name in names)
          '$name = [${names.map((n) => 'Out($n)').join(', ')}]',
      ].join('\n'),
    );
    expect(_texts(session), ['rest']);
    expect(_elements(session.root).length, lessThan(12000));
    expect(session.errors.length, lessThanOrEqualTo(names.length + 1));
  });

  test('components in components of a loop take no extra time', () {
    final session = _open(
      'root = Out(@Each(["a"], "i", ${'Out(' * 40}i${')' * 40}))',
    );
    expect(_texts(session), ['a']);
  });
}
