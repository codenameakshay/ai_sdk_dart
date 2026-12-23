import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:ai_sdk_openui/lang_core.dart' show Store;
import 'package:test/test.dart';

OpenUiSession _open(
  String program, {
  Map<String, Object?> state = const {},
  List<OpenUiTool> tools = const [],
  List<BoundRecord> records = const [],
  double Function()? random,
  DateTime Function()? clock,
  ValidationPolicy policy = const ValidationPolicy(),
}) {
  final session = OpenUiSession(
    intelligentUi,
    initialState: state,
    tools: tools,
    records: records,
    random: random,
    clock: clock,
    policy: policy,
  )..update(program, streaming: false);
  addTearDown(session.dispose);
  return session;
}

/// Sets `$variable` [name], as a control that is bound to it does.
void _set(OpenUiSession session, String name, Object? value) =>
    session.field(name, null).set(value);

/// The text that the page of [session] shows.
Object? _shown(OpenUiSession session) => session.root!.props['text'];

void main() {
  group('a default that is an expression', () {
    test('shows its value', () {
      for (final (defaults, shown) in [
        ('\$a = 2\n\$t = \$a + 3', '5!'),
        ('\$a = 2\n\$t = \$a', '2!'),
        ('\$t = @Round(4.4)', '4!'),
        ('\$t = "a" + "b"', 'ab!'),
        ('\$a = 0\n\$t = \$a > 0 ? "yes" : "no"', 'no!'),
        // Used before it is declared, and through another one.
        ('\$t = \$u * 2\n\$u = \$a + 1\n\$a = 4', '10!'),
      ]) {
        final session = _open('root = Text(\$t + "!")\n$defaults');
        expect(_shown(session), shown, reason: defaults);
      }
    });

    test('works in a function and in a query', () async {
      final asked = <Object?>[];
      final session = _open(
        'root = Text(@Format(\$total, "number") + rows.name)\n'
        '\$rent = 1200\n\$food = 34\n\$total = \$rent + \$food\n'
        'rows = Query("find", {max: \$total}, {name: ""})',
        tools: [
          OpenUiTool(
            name: 'find',
            call: (args) async {
              asked.add(args['max']);
              return {'name': ' found'};
            },
          ),
        ],
      );
      await pumpEventQueue();
      expect(_shown(session), '1,234 found');
      expect(asked, [1234]);
      _set(session, r'$rent', 1300);
      await pumpEventQueue();
      expect(asked, [1234, 1334]);
    });

    test('is calculated inside a list or an object', () {
      final session = _open(
        'root = Text(@Join(\$rows.sum, ",") + \$one.half)\n'
        '\$a = 2\n\$rows = [{sum: \$a + 1}, {sum: 7}]\n\$one = {half: \$a / 2}',
      );
      expect(_shown(session), '3,71');
    });

    test('follows the values it reads until it gets its own', () {
      final session = _open('root = Text(\$t + "")\n\$a = 2\n\$t = \$a + 3');
      _set(session, r'$a', 10);
      expect(_shown(session), '13');
      _set(session, r'$t', 1);
      _set(session, r'$a', 20);
      expect(_shown(session), '1');
    });

    test('can be changed by a control and reset by a button', () async {
      final session = _open(
        'root = Col([Input(\$t, "Total"), Button("Reset", @Reset(\$t)), Text(\$t + "")])\n'
        '\$a = 2\n\$t = \$a + 3',
      );
      List<OpenUiElement> parts() =>
          session.root!.props.elements('children').toList();
      final input = session.field('value', parts().first.props['value']);
      expect(input.value, 5);
      input.set('8');
      expect(parts().last.props['text'], '8');
      _set(session, r'$a', 4);
      await session.run(
        parts()[1].props.action('action'),
        label: 'Reset',
        emit: (_) {},
      );
      expect(parts().last.props['text'], '7');
    });

    test('follows a query', () async {
      final session = _open(
        'root = Text(\$n + "")\n\$n = rows.count + 1\n'
        'rows = Query("count", {}, {count: 0})',
        tools: [
          OpenUiTool(name: 'count', call: (_) async => {'count': 41}),
        ],
      );
      expect(_shown(session), '1');
      await pumpEventQueue();
      expect(_shown(session), '42');
    });

    test('draws a random value once', () {
      var next = 0.0;
      final session = _open(
        'root = Text(\$dice + "/" + \$a)\n\$dice = @Random(1, 100)\n\$a = 1',
        random: () => next += 0.1,
      );
      final first = '${_shown(session)}'.split('/').first;
      _set(session, r'$a', 2);
      expect(_shown(session), '$first/2');
    });

    test('stays right while the program streams', () {
      final session = OpenUiSession(intelligentUi);
      addTearDown(session.dispose);
      const program =
          'root = Text(\$t + " in all")\n\$a = 2\n\$b = 3\n\$t = \$a + \$b';
      for (var i = 1; i < program.length; i++) {
        session.update(program.substring(0, i), streaming: true);
        expect('${session.root?.props['text']}', isNot(contains('object')));
      }
      session.update(program, streaming: false);
      expect(_shown(session), '5 in all');
    });
  });

  group('the saved state', () {
    const program = 'root = Text(\$t + "")\n\$a = 2\n\$t = \$a + 3';

    test('has the value, and follows again after a restart', () {
      final saved = _open(program).state;
      expect(saved, {r'$a': 2, r'$t': 5});
      final restored = _open(
        program,
        state: jsonDecode(jsonEncode(saved)) as Map<String, Object?>,
      );
      expect(_shown(restored), '5');
      _set(restored, r'$a', 10);
      expect(_shown(restored), '13');
    });

    test('keeps a value that the user had set', () {
      final session = _open(program);
      _set(session, r'$t', 99);
      final restored = _open(program, state: session.state);
      _set(restored, r'$a', 10);
      expect(_shown(restored), '99');
    });

    test('of an earlier version, with the expression in it, still loads', () {
      final old = {
        r'$a': 7,
        r'$t': {
          'k': 'BinOp',
          'op': '+',
          'left': {'k': 'StateRef', 'n': r'$a'},
          'right': {'k': 'Num', 'v': 3},
        },
        r'$u': [
          {
            'n': {'k': 'StateRef', 'n': r'$t'},
          },
        ],
      };
      final session = _open(
        'root = Text(\$t + "," + \$u[0].n)\n'
        '\$a = 2\n\$t = \$a + 3\n\$u = [{n: \$t}]',
        state: old,
      );
      expect(_shown(session), '10,10');
      expect(jsonEncode(session.state), isNot(contains('BinOp')));
    });
  });

  group('a restored variable follows again', () {
    test('when the user has moved on since the state was saved', () {
      const program = 'root = Text(\$t + "")\n\$a = 2\n\$t = \$a + 3';
      final session = _open(program);
      _set(session, r'$a', 10);
      final saved = session.state;
      _set(session, r'$a', 11);
      // The host hands back the text that it saved a moment ago.
      session.update(program, streaming: false, restoredState: saved);
      expect(_shown(session), '14');
      _set(session, r'$a', 12);
      expect(_shown(session), '15');
    });

    test('with the new result of a query', () async {
      var count = 41;
      const program =
          'root = Text(\$twice + "")\n\$n = rows.count + 1\n\$twice = \$n * 2\n'
          'rows = Query("count", {}, {count: 0})';
      final tools = [
        OpenUiTool(name: 'count', call: (_) async => {'count': count}),
      ];
      final session = _open(program, tools: tools);
      await pumpEventQueue();
      expect(_shown(session), '84');
      expect(session.state, isEmpty);
      count = 99;
      final restored = _open(program, tools: tools, state: session.state);
      await pumpEventQueue();
      expect(_shown(restored), '200');
      _set(restored, r'$n', 1);
      final again = _open(program, tools: tools, state: restored.state);
      await pumpEventQueue();
      expect(_shown(again), '2', reason: 'the user has set it');
    });

    test('on another day', () {
      var now = DateTime.utc(2026, 12, 1, 10);
      const program =
          'root = Text(\$end)\n\$nights = 2\n'
          '\$end = @AddDays(@Today(), \$nights)';
      final saved = _open(program, clock: () => now).state;
      now = DateTime.utc(2026, 12, 2, 10);
      final session = _open(program, clock: () => now, state: saved);
      expect(_shown(session), '2026-12-04');
      _set(session, r'$nights', 5);
      expect(_shown(session), '2026-12-07');
    });

    test('but keeps its random value', () {
      var next = 0.0;
      double random() => next += 0.1;
      const program = 'root = Text(\$dice + "")\n\$dice = @Random(1, 100)';
      final session = _open(program, random: random);
      final shown = _shown(session);
      final restored = _open(program, random: random, state: session.state);
      expect(_shown(restored), shown);
    });

    test('but keeps the value that the user gave one of a circle', () {
      const program = 'root = Text(\$a + "")\n\$a = \$b\n\$b = \$a';
      final session = _open(program);
      _set(session, r'$b', 5);
      expect(_shown(_open(program, state: session.state)), '5');
    });
  });

  test('a value from a host record stays out of the saved state', () async {
    const program =
        'root = Button("Ask", @ToAssistant("Why?"))\n'
        '\$total = \$bill.total\n\$half = \$total / 2\n\$tip = 3';
    final session = _open(
      program,
      records: [
        BoundRecord('bill', {'total': 424242}),
      ],
    );
    expect(session.fieldValue(r'$total'), 424242);
    expect(session.state, {r'$tip': 3});
    final events = <ActionEvent>[];
    await session.run(
      session.root!.props.action('action'),
      label: 'Ask',
      emit: events.add,
    );
    expect(events.single.formState, {r'$tip': 3});
  });

  test('a touched form keeps what the user typed when a total changes', () {
    final session = _open(
      'root = Form("trip", Button("Go"), [Input("name", "Name"), Input("total", "Total", "", "text", {}, \$total)])\n'
      '\$nights = 2\n\$total = \$nights * 100',
    );
    session.field('name', null, formName: 'trip').set('Ada');
    _set(session, r'$nights', 3);
    expect(session.fieldValue('name', formName: 'trip'), 'Ada');
    expect(session.state[r'$total'], 300);
  });

  group('a program that a model got wrong', () {
    test('has no value for defaults that need each other', () {
      final session = _open(
        'root = Text("[" + \$a + "]")\n'
        '\$a = \$b + 1\n\$b = \$c + 1\n\$c = \$a + 1',
      );
      expect(_shown(session), '[]');
      expect(session.state, {r'$a': null, r'$b': null, r'$c': null});
      _set(session, r'$c', 1);
      expect(_shown(session), '[3]');
    });

    test('reads a long chain of defaults only once each', () {
      // Each reads the two before it, so without a memory this never ends.
      final chain = [
        for (var i = 2; i < 300; i++) '\$v$i = \$v${i - 1} - \$v${i - 2}',
      ];
      final session = _open(
        'root = Text(\$v299 + "")\n\$v0 = 1\n\$v1 = 1\n${chain.join('\n')}',
      );
      // 1, 1, 0, -1, -1, 0 and again; then 2, 1, -1, -2, -1, 1 and again.
      expect(_shown(session), '0');
      _set(session, r'$v0', 2);
      expect(_shown(session), '1');
    });

    test('reads a chain that is longer than the stack is deep', () {
      final chain = [for (var i = 3000; i > 0; i--) '\$v$i = \$v${i - 1} + 1'];
      final session = _open(
        'root = Text(\$v3000 + "")\n${chain.join('\n')}\n\$v0 = 0',
      );
      expect(_shown(session), '3000');
      expect(session.errors, isEmpty);
    });

    test('saves a chain of thousands of defaults in a moment', () {
      const count = 6000;
      final session = _open(
        [
          r'root = Text($v0 + "!")',
          for (var i = 0; i < count; i++) '\$v$i = \$v${i + 1}',
          '\$v$count = 1',
          r'$now = @Now()',
          r'$later = $now',
        ].join('\n'),
      );
      expect(_shown(session), '1!');
      final watch = Stopwatch()..start();
      expect(session.state, hasLength(count + 1));
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('has no value for a circle that closes while it streams', () {
      const program = 'root = Text("[" + \$a + "]")\n\$a = \$b + 1\n';
      final session = _open(program);
      expect(_shown(session), '[1]');
      session.update('$program\$b = \$a + 1', streaming: false);
      expect(_shown(session), '[]');
    });

    test('stays within the component limit', () {
      final session = _open(
        'root = Text("[" + \$n + "]")\n\$n = @Each(@Range(0, 500), "i", i)',
        policy: const ValidationPolicy(maxNodes: 50),
      );
      expect(_shown(session), '[]');
    });
  });

  group('defaults that repeat each other', () {
    /// [count] defaults that each hold the next one as [use] says.
    String repeating(String Function(String next) use, String end, int count) =>
        [
          r'root = Col([Text("rest"), Text("n" + @Count($v1))])',
          for (var i = 1; i < count; i++) '\$v$i = ${use('\$v${i + 1}')}',
          '\$v$count = $end',
        ].join('\n');

    /// The session of [program], which has to be there in a moment.
    OpenUiSession fast(
      String program, {
      Map<String, Object?> state = const {},
    }) {
      final watch = Stopwatch()..start();
      final session = _open(program, state: state)..root;
      jsonEncode(session.state);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      return session;
    }

    Object? firstText(OpenUiSession session) =>
        session.root!.props.elements('children').first.props['text'];

    final tooLarge = matches(
      r'^The default of \$v\d+ is too large: defaults that read each other '
      r'add more than 100000 items$',
    );
    final uses = <String, (String Function(String), String)>{
      'as lists': ((next) => '[$next, $next]', '[1]'),
      'as lists that are joined': ((next) => '$next + $next', '[1]'),
      'as text': ((next) => '$next + $next', '"${'long text ' * 200}"'),
      'as records': ((next) => '{a: $next, b: $next, c: $next}', '1'),
      'in a loop': (
        (next) => '@Each([1, 2, 3, 4, 5], "i", {n: i, v: $next})',
        '"end"',
      ),
      'in loops over themselves': (
        (next) => '@Each($next, "a", $next) + @Each($next, "b", $next)',
        '[1, 2]',
      ),
      'in a choice': ((next) => 'true ? [$next, $next] : 0', '[1]'),
    };
    for (final MapEntry(key: name, value: (use, end)) in uses.entries) {
      test('$name stop, and one error names one', () {
        final program = repeating(use, end, 60);
        final session = fast(program);
        expect(firstText(session), 'rest');
        expect(session.issues, [tooLarge]);

        final saved = jsonDecode(jsonEncode(session.state)) as Map;
        final restored = fast(program, state: saved.cast());
        expect(firstText(restored), 'rest');
        expect(restored.issues, [tooLarge]);
      });
    }

    test('through two at each level stop too', () {
      final session = fast(
        [
          'root = Col([Text("rest")])',
          for (var i = 1; i < 60; i++)
            for (final name in ['a', 'b'])
              '\$$name$i = \$a${i + 1} + \$b${i + 1}',
          '\$a60 = [1]\n\$b60 = [2]',
        ].join('\n'),
      );
      expect(firstText(session), 'rest');
      expect(session.issues.single, contains('is too large'));
    });

    test('have their values again when what they start from gets small', () {
      final session = fast(
        repeating(
          (next) => '@Each($next, "i", $next)',
          r'$start',
          5,
        ).replaceFirst('root', '\$start = [1]\nroot'),
      );
      expect(session.issues, isEmpty);
      final watch = Stopwatch()..start();
      _set(session, r'$start', [for (var i = 0; i < 300; i++) i]);
      expect(firstText(session), 'rest');
      expect(session.issues, [tooLarge]);
      _set(session, r'$start', [1]);
      expect(session.issues, isEmpty);
      expect(session.state[r'$v1'], [
        [
          [
            [
              [1],
            ],
          ],
        ],
      ]);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('leave the small defaults of the answer their values', () {
      final session = fast(
        '${repeating((next) => '[$next, $next]', '[1]', 60)}\n'
        '\$rent = 1200\n\$food = 34\n\$total = \$rent + \$food\n'
        r'$sum = [$total, {total: $total}]',
      );
      expect(session.state[r'$sum'], [
        1234,
        {'total': 1234},
      ]);
    });
  });

  test('defaults work with a very large query result', () async {
    final session = _open(
      'root = Col([Text("rest"), Text("n" + \$stats.n)])\n'
      'rows = Query("rows", {}, [])\n'
      r'$open = @Filter(rows, "done", "==", false)'
      '\n'
      r'$sorted = @Sort($open, "n")'
      '\n'
      r'$cards = @Each($sorted, "r", {title: r.name, n: r.n, max: $max})'
      '\n'
      r'$max = @Max(rows.n)'
      '\n'
      r'$stats = {n: @Count($cards), sum: @Sum($open.n), all: $cards}',
      tools: [
        OpenUiTool(
          name: 'rows',
          call: (_) async => [
            for (var i = 0; i < 100000; i++)
              {'name': 'Row $i', 'n': i, 'done': i.isEven},
          ],
        ),
      ],
    );
    await pumpEventQueue();
    expect(session.issues, isEmpty);
    final texts = session.root!.props.elements('children');
    expect(texts.last.props['text'], 'n50000');
  });

  test('a store of its own keeps the expression, as lang-core does', () {
    const expression = {'k': 'StateRef'};
    final store = Store()..initialize({r'$t': expression}, const {});
    expect(store.get(r'$t'), expression);
  });
}
