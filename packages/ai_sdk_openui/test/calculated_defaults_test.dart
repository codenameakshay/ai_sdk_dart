import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:ai_sdk_openui/lang_core.dart' show Store;
import 'package:test/test.dart';

OpenUiSession _open(
  String program, {
  Map<String, Object?> state = const {},
  List<OpenUiTool> tools = const [],
  double Function()? random,
  ValidationPolicy policy = const ValidationPolicy(),
}) {
  final session = OpenUiSession(
    intelligentUi,
    initialState: state,
    tools: tools,
    random: random,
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

    test('stays within the component limit', () {
      final session = _open(
        'root = Text("[" + \$n + "]")\n\$n = @Each(@Range(0, 500), "i", i)',
        policy: const ValidationPolicy(maxNodes: 50),
      );
      expect(_shown(session), '[]');
    });
  });

  test('a store of its own keeps the expression, as lang-core does', () {
    const expression = {'k': 'StateRef'};
    final store = Store()..initialize({r'$t': expression}, const {});
    expect(store.get(r'$t'), expression);
  });
}
