import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/lang_core.dart'
    show createParser, createStreamingParser, mergeStatements;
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

final _out = _Spec('Out', {'value': S.any()});
final _library = OpenUiLibrary(root: _out, components: [_out]);

/// `c0` to `c[count]`, each made of the next one by [use]. The page has a text
/// before and after them.
String _levels(int count, String Function(String next) use, [String? end]) => [
  'root = Out(["first", c0, "last"])',
  for (var i = 0; i < count; i++) 'c$i = ${use('c${i + 1}')}',
  'c$count = ${end ?? '"end"'}',
].join('\n');

List<String> _errors(String program, {ValidationPolicy? policy}) => [
  for (final issue
      in _library
          .validate(program, policy: policy ?? const ValidationPolicy())
          .issues)
    if (!issue.isWarning) issue.code,
];

int _count(Object? value) => switch (value) {
  OpenUiElement(:final props) => 1 + _count(props['value']),
  List() => value.fold(0, (sum, item) => sum + _count(item)),
  Map() => _count(value.values.toList()),
  _ => 0,
};

void main() {
  final hostile = <String, String>{
    'a list': _levels(30, (next) => '[$next, $next]'),
    'a list with three uses': _levels(30, (next) => '[$next, $next, $next]'),
    'a component': _levels(30, (next) => 'Out([$next, $next])'),
    'a record': _levels(30, (next) => '{a: $next, b: $next}'),
    'a sum': _levels(30, (next) => '$next + $next'),
    'a call': _levels(30, (next) => '@Sum([$next, $next])'),
    'a ternary': _levels(
      30,
      (next) =>
          r'$on ? '
          '$next : $next',
    ),
    'an @Each template': _levels(
      30,
      (next) => '@Each([1], "x", [$next, $next])',
    ),
    'an action': _levels(
      1,
      (next) => '@Set(\$z, $next)',
      'd0\n${[for (var i = 0; i < 30; i++) 'd$i = [d${i + 1}, d${i + 1}]'].join('\n')}\nd30 = 1',
    ),
    'a long text': _levels(9, (next) => '$next + $next', '"${'x' * 20000}"'),
    'a big text used often':
        'root = Out(["first", [${List.filled(200, 't').join(', ')}], "last"])\n'
        't = "${'x' * 20000}"',
    'statements that all use each other':
        'root = Out(["first", c0, "last"])\n${[
          for (var i = 0; i < 12; i++) 'c$i = [${[for (var j = 0; j < 12; j++) 'c$j'].join(', ')}]',
        ].join('\n')}',
  };

  group('a program that repeats too much through', () {
    hostile.forEach((what, program) {
      test('$what is refused, and the rest of the page shows', () {
        expect(_errors(program), ['too-many-nodes']);
        final report = _library.parse(program);
        expect(report.errors.single, contains('100000'));
        expect(report.isClean, isFalse);

        final session = OpenUiSession(_library)
          ..update(program, streaming: true);
        addTearDown(session.dispose);
        expect(session.errors, isEmpty);
        session.update(program, streaming: false);
        final value = session.root!.props['value']! as List;
        expect([value.first, value.last], ['first', 'last']);
        final error = session.errors.first;
        expect(error.code, OpenUiErrorCode.tooManyNodes);
        expect(error.message, contains('100000'));
        expect(error.source, OpenUiErrorSource.parser);
        expect(error.statementId, isNotNull);
      });
    });

    test(r'a $variable or a Query is refused', () {
      final lines = _levels(30, (next) => '[$next, $next]').split('\n').skip(1);
      for (final use in [
        'root = Out(\$v)\n\$v = c0',
        'root = Out(q)\nq = Query("t", {a: c0}, [])',
        'root = Out(1)\nm = Mutation("t", {a: c0})',
      ]) {
        expect(_errors([use, ...lines].join('\n')), ['too-many-nodes']);
      }
    });
  });

  test('the parsers of lang-core have the limit too', () {
    final schema = _library.toJsonSchema();
    final program = hostile['a component']!;
    final streaming = createStreamingParser(schema);
    for (final result in [
      createParser(schema).parse(program),
      streaming.push(program),
      streaming.set(program, complete: true),
    ]) {
      final issue = result.meta.leftOut.single;
      expect((issue.code, issue.statementId), ('too-many-nodes', 'c0'));
      expect(result.meta.errors, isEmpty);
      expect((result.toJson()['meta']! as Map)['errors'], [
        {
          'code': 'too-many-nodes',
          'component': '',
          'path': '',
          'message': issue.message,
          'statementId': 'c0',
        },
      ]);
      expect(result.root, isNotNull);
    }
  });

  test('a lang-core stream has the larger limit when it is complete', () {
    final program = _levels(13, (next) => 'Out([$next, $next])');
    final streaming = createStreamingParser(_library.toJsonSchema());
    expect(
      streaming.push(program).meta.leftOut.single.message,
      contains('25000'),
    );
    expect(streaming.getResult(complete: true).meta.leftOut, isEmpty);
  });

  test('each limit has an error, also when one statement is over two', () {
    // `many` nests too deep in `deep`. At the page its third use adds too much,
    // and `big` is the first new statement over that limit.
    final program = [
      'root = Out([deep, many, many, many, more])',
      'deep = ${'[' * 450}many${']' * 450}',
      'many = ${'[' * 80}${List.filled(30, 'big').join(', ')}${']' * 80}',
      'more = [${List.filled(30, 'big').join(', ')}]',
      'big = [${List.filled(2000, 1).join(', ')}]',
    ].join('\n');
    final issues = _library.validate(program).issues.where((i) => !i.isWarning);
    expect(issues.map((issue) => (issue.code, issue.statementId)), [
      ('too-many-nodes', 'many'),
      ('too-many-nodes', 'big'),
    ]);
    expect(issues.first.message, contains('500 deep'));
    expect(issues.last.message, contains('100000 nodes'));
  });

  test('what only a statement that is left out uses is no orphan', () {
    final deep = '${'[' * 600}c${']' * 600}';
    for (final program in [
      hostile['a list']!,
      'root = Out(["first", deep])\ndeep = $deep\nc = 1',
    ]) {
      expect(_library.parse(program).orphaned, isEmpty);
    }
  });

  test('a loop variable with the name of a statement is no use of it', () {
    final program =
        'root = Out(body)\n'
        'body = @Each([1, 2], "item", [${List.filled(120, 'item').join(', ')}])\n'
        'item = [${List.filled(1000, '1').join(', ')}]';
    expect(_errors(program), isEmpty);
  });

  test('a long program that uses each statement once has no limit', () {
    final rows = [for (var i = 0; i < 12000; i++) 'r$i'];
    final program =
        'root = Out([${rows.join(', ')}])\n'
        '${[for (final r in rows) '$r = Out([1, 2, 3, 4, 5, 6, 7])'].join('\n')}';
    expect(_errors(program), isEmpty);
    expect(_library.validate(program).nodes, 12001);
  });

  test('a list of data can be used many times', () {
    final rows = [for (var i = 0; i < 200; i++) '{day: $i, note: "row $i"}'];
    final program =
        'root = Out([${List.filled(50, '@Count(rows)').join(', ')}])\n'
        'rows = [${rows.join(', ')}]';
    expect(_errors(program), isEmpty);
  });

  group('ValidationPolicy.maxNodes', () {
    const policy = ValidationPolicy(maxNodes: 2000, maxDepth: 50);

    test('stops repeated components before they are built', () {
      final report = _library.validate(
        _levels(13, (next) => 'Out([$next, $next])'),
        policy: policy,
      );
      final issue = report.issues.singleWhere((i) => !i.isWarning);
      expect(issue.code, 'too-many-nodes');
      expect(issue.message, contains('2000 components'));
      expect(report.nodes, 1);
    });

    test('still counts the components of a program below it', () {
      final program = _levels(9, (next) => 'Out([$next, $next])');
      expect(_errors(program, policy: policy), isEmpty);
      final report = _library.validate(
        program,
        policy: const ValidationPolicy(maxNodes: 511),
      );
      expect(report.issues.single.message, contains('has 512 components'));
    });

    test('is reported next to another limit, and once', () {
      List<String> messages(String rest) => [
        for (final issue
            in _library
                .validate(
                  'root = Out([Out(1), Out(2), Out(3), c0])\n$rest',
                  policy: const ValidationPolicy(maxNodes: 3),
                )
                .issues)
          if (!issue.isWarning) issue.message,
      ];
      const count = 'The program has 4 components; the limit is 3';
      String repeated(String Function(String next) use) =>
          _levels(30, use).split('\n').skip(1).join('\n');
      expect(messages('c0 = ${'[' * 600}1${']' * 600}'), [
        contains('500 deep'),
        count,
      ]);
      expect(messages(repeated((next) => '[$next, $next]')), [
        contains('100000 nodes'),
        count,
      ]);
      expect(messages(repeated((next) => 'Out([$next, $next])')), [
        contains('more than 3 components'),
      ]);
    });

    test('does not count components without a repeated use twice', () {
      final report = _library.validate(
        'root = Out([a, b])\na = Out(1)\nb = Out(2)',
        policy: const ValidationPolicy(maxNodes: 2),
      );
      expect(
        report.issues.single.message,
        'The program has 3 components; the limit is 2',
      );
    });
  });

  test('an answer that repeats much shows in full when it is finished', () {
    final program = _levels(13, (next) => 'Out([$next, $next])');
    final session = OpenUiSession(_library)..update(program, streaming: true);
    addTearDown(session.dispose);
    expect(_count(session.root), 1);
    session.update(program, streaming: false);
    expect(_count(session.root), 8192);
    expect(session.errors, isEmpty);
  });

  group('a long chain of statements', () {
    final chains = <String, String Function(String next)>{
      'names': (next) => next,
      'lists': (next) => '[$next]',
      'components': (next) => 'Out([$next])',
      'calls': (next) => '@Abs($next)',
    };
    chains.forEach((what, use) {
      test('of $what is an error and not a stack overflow', () {
        final program = _levels(20000, use);
        expect(_errors(program), ['too-many-nodes']);
        final session = OpenUiSession(_library)
          ..update(program, streaming: false);
        addTearDown(session.dispose);
        expect(session.root, isNotNull);
        expect(session.errors.first.message, contains('500 deep'));
      });

      test('of $what works below the limit', () {
        final program = _levels(100, use, '1');
        expect(_errors(program), isEmpty);
        final session = OpenUiSession(_library)
          ..update(program, streaming: false);
        addTearDown(session.dispose);
        expect(session.errors, isEmpty);
      });
    });
  });

  group('one statement that nests thousands of', () {
    const n = 20000;
    final values = {
      'lists': '${'[' * n}1${']' * n}',
      'records': '${'{a: ' * n}1${'}' * n}',
      'components': '${'Out(' * n}1${')' * n}',
      'brackets': '${'(' * n}1${')' * n}',
      'operators': '${'!' * n}1',
      'sums': '${'1 + ' * n}1',
      'ternaries': '${'1 ? 2 : ' * n}1',
      'members': 'a${'.b' * n}',
      'indexes': 'a${'[a' * n}[0]${']' * n}',
    };
    values.forEach((what, value) {
      test('$what is left out, and the rest of the page shows', () {
        final program = 'root = Out(["first", deep, "last"])\ndeep = $value';
        final report = _library.validate(program);
        final issue = report.issues.singleWhere((i) => !i.isWarning);
        expect(issue.code, 'too-many-nodes');
        expect(issue.statementId, 'deep');
        final session = OpenUiSession(_library)
          ..update(program, streaming: false);
        addTearDown(session.dispose);
        final shown = session.root!.props['value']! as List;
        expect([shown.first, shown.last], ['first', 'last']);
      });
    });

    test('lists in a patch does not delete the statement', () {
      final merged = mergeStatements(
        'root = Out(deep)\ndeep = 1',
        'deep = ${values['lists']}',
      );
      expect(merged, contains('deep = [[['));
    });

    test('lists in a patch keeps the statements that it uses', () {
      final merged = mergeStatements(
        'root = Out(deep)\ndeep = used\nused = 1',
        'deep = ${'[' * n}used${']' * n}',
      );
      expect(merged, endsWith(']\nused = 1'));
    });
  });

  group('statements that use each other', () {
    // The page nests 3 deep, `c0` and `c1` 246 each, and `c2` one more than
    // [last].
    String program(int last) => _levels(
      2,
      (next) => '@Abs(${'[' * 244}$next${']' * 244})',
      '${'[' * last}1${']' * last}',
    );

    test('are drawn when they nest 500 deep together', () {
      expect(_errors(program(4)), isEmpty);
      final session = OpenUiSession(_library)
        ..update(program(4), streaming: false);
      addTearDown(session.dispose);
      expect(session.errors, isEmpty);
      expect(session.root, isNotNull);
    });

    test('are left out when they nest deeper, also below a deep page', () {
      expect(_errors(program(5)), ['too-many-nodes']);
      // Three times 490 deep filled the stack.
      final deep = [
        'root = Out(["first", @Abs(${'[' * 490}c0${']' * 490}), "last"])',
        'c0 = ${'[' * 490}c1${']' * 490}',
        'c1 = ${'[' * 490}1${']' * 490}',
      ].join('\n');
      expect(_errors(deep), ['too-many-nodes']);
      final session = OpenUiSession(_library)..update(deep, streaming: false);
      addTearDown(session.dispose);
      expect(session.root, isNotNull);
      expect(session.errors.single.message, contains('"c0" is left out'));
    });
  });

  test('calls in calls do not double the work of a policy', () {
    final program = 'root = Out(${'@Abs(' * 60}1${')' * 60})';
    expect(
      _errors(program, policy: const ValidationPolicy(allowedActions: {})),
      isEmpty,
    );
  });

  test(r'calls in calls in a $variable do not double the work', () {
    for (final value in [
      '${'@Abs(' * 60}1${')' * 60}',
      '\$on ? ${'Out(' * 60}1${')' * 60} : 2',
    ]) {
      final program = 'root = Out(["first", \$v])\n\$v = $value\n\$on = 1';
      final session = OpenUiSession(_library)
        ..update(program.substring(0, program.length - 2), streaming: true)
        ..update(program, streaming: false);
      addTearDown(session.dispose);
      expect((session.root!.props['value']! as List).first, 'first');
      expect(session.errors, isEmpty);
    }
  });
}
