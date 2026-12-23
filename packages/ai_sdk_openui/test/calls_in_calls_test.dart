import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/src/iui/functions/lists.dart';
import 'package:ai_sdk_openui/src/iui/functions/text.dart';
import 'package:ai_sdk_openui/src/lang/ast.dart';
import 'package:ai_sdk_openui/src/lang/js.dart';
import 'package:ai_sdk_openui/src/runtime/host_actions.dart';
import 'package:test/test.dart';

// A call has its args twice in lang-core's JSON, so a text of 60 calls inside
// calls would have 2^60 of the innermost one.

final class _Spec implements ComponentSpec {
  const _Spec(this.typeName, this.props);
  @override
  final String typeName;
  @override
  String get description => '';
  @override
  final Map<String, Schema> props;
}

final class _Plain implements JsFields {
  const _Plain(this.jsFields);
  @override
  final Map<String, Object?> jsFields;
}

final _out = _Spec('Out', {
  'value': S.any(),
  'action': actionSchema.optional(),
});

final class _Host {
  final calls = <String>[];
  var declines = true;

  ActionSpec _action(String name, String param, ActionResult Function() run) =>
      ActionSpec(
        name,
        description: '',
        params: {param: S.any()},
        handler: (call) async {
          calls.add(
            '$name ${jsonEncode(call.params)} '
            '${call.idempotencyKey}',
          );
          return run();
        },
      );

  late final library = OpenUiLibrary(
    root: _out,
    components: [_out],
    functions: [...listFunctions, ...textFunctions],
    actions: [
      _action('Order', 'sku', () => const ActionSuccess({'orderId': 'o-1'})),
      _action(
        'Pay',
        'amount',
        () => declines
            ? const ActionFailure('Card declined')
            : const ActionSuccess(),
      ),
    ],
  );

  OpenUiSession open(String program, {Map<String, Object?> state = const {}}) {
    final session = OpenUiSession(
      library,
      initialState: state,
      actionScope: 'm1',
    )..update(program, streaming: false);
    addTearDown(session.dispose);
    return session;
  }

  Object? value(String expression) {
    final session = open('root = Out($expression)\n\$n = 1');
    expect(session.errors, isEmpty);
    return session.root!.props['value'];
  }
}

Future<void> _tap(OpenUiSession session) => session.run(
  session.root!.props.action('action'),
  label: 'Pay',
  emit: (_) {},
);

String _calls(int count, [String inner = '1']) =>
    '${'@Abs(' * count}$inner${')' * count}';

/// `@Set($n, ...)` with [count] calls inside calls.
String _set(int count, [String inner = '1']) =>
    'Action([@Set(\$n, ${_calls(count, inner)})])';

Ast _nested(int count, Ast inner, {String name = 'Abs', String prop = 'n'}) {
  var node = inner;
  for (var i = 0; i < count; i++) {
    node = CompNode(name, [node], mappedProps: {prop: node});
  }
  return node;
}

void main() {
  group('the key of an action', () {
    test('finds a payment that version 3.3.0 stopped and saved', () async {
      const program =
          r'root = Out($n, Action([@Order(@Abs(@Abs($n))), '
          r'@Pay(@Round(@Abs(@Abs($n) + 1))), @Set($n, @Abs(@Abs(0)))]))'
          '\n\$n = 41';
      final saved = jsonDecode(
        r'{"$n":41,"__openui_actions":{'
        '"c84518b700ca7cd9":{"phase":"done","attempt":1,"data":{"orderId":"o-1"}},'
        '"99deabdb06cb6cd1":{"phase":"failed","attempt":1,"message":"Card declined"},'
        '"__plans":{"642d1921eaf1daaf":{"phase":"failed","cursor":1,"message":"Card declined"}},'
        '"__retries":{"642d1921eaf1daaf":{"id":"58bb6efc9391e8ae",'
        '"calls":["Order:c977318eea69347c","Pay:4eba0523ed9b0239","set:570d3aeb07c4e3a1"],'
        '"bases":["c84518b700ca7cd9","99deabdb06cb6cd1",null],"at":1,'
        r'"params":{"amount":42},"inputs":{"$n":"357c2a673a041949"}}}}}',
      );
      final host = _Host()..declines = false;
      final session = host.open(program, state: (saved as Map).cast());
      await _tap(session);
      expect(host.calls, ['Pay {"amount":42} 99deabdb06cb6cd1-1']);
      expect(session.state[r'$n'], 0);
    });

    test('is the one of the full text below a million repeated characters', () {
      // From the code of 3.3.0.
      expect(
        actionBaseKey('m1', 'Pay', {'amount': _nested(10, const NumNode(1))}),
        'ff8ee9a616177694',
      );
      expect(Js.repeatsTooMuch('x' * 3000000), isFalse);
      expect(Js.repeatsTooMuch(List.filled(500000, 'text')), isFalse);
      expect(Js.repeatsTooMuch(_nested(10, const NumNode(1))), isFalse);
      expect(Js.repeatsTooMuch(_nested(60, const NumNode(1))), isTrue);
    });

    test('differs for different actions with many calls inside calls', () {
      const one = NumNode(1), two = NumNode(2);
      Ast pair(Ast a, Ast b, Map<String, Ast> props) =>
          _nested(60, CompNode('Pair', [a, b], mappedProps: props));
      final actions = [
        _nested(60, one),
        _nested(61, one),
        _nested(60, two),
        _nested(60, const StrNode('1')),
        _nested(60, one, name: 'Round'),
        _nested(60, one, prop: 'value'),
        pair(one, two, {'a': one, 'b': two}),
        pair(one, two, {'a': two, 'b': one}),
        pair(one, two, {'a': one}),
        pair(two, one, {'a': two, 'b': one}),
        pair(one, two, {'a': one, 'b': const NumNode(3)}),
        [_nested(60, one)],
        // The full text of this one is the short text of the first.
        _Plain(
          (jsonDecode(Js.stringify(_nested(60, one), argsOnce: true)) as Map)
              .cast(),
        ),
      ];
      final keys = {
        for (final amount in actions)
          actionBaseKey('m1', 'Pay', {'amount': amount}),
        actionBaseKey('m1', 'Order', {'amount': actions.first}),
        actionBaseKey('m2', 'Pay', {'amount': actions.first}),
      };
      expect(keys, hasLength(actions.length + 2));
      // The same action, built again.
      expect(
        keys,
        contains(actionBaseKey('m1', 'Pay', {'amount': _nested(60, one)})),
      );
    });

    test('has a short text that says all that the full one says', () {
      const one = NumNode(1), bad = StrNode('x');
      final node = _nested(
        5,
        CompNode(
          'Pair',
          [one, bad, _nested(2, one)],
          mappedProps: {'a': one, 'b': const NullNode(), 'c': one},
          isAtCall: true,
        ),
      );
      final short = Js.stringify(node, argsOnce: true);
      expect(short, isNot(Js.stringify(node)));
      final read = astFromJson(jsonDecode(short) as Map);
      expect(Js.stringify(read), Js.stringify(node));
    });
  });

  test('a stopped plan with many calls inside calls goes on', () async {
    final program =
        'root = Out(\$n, Action([@Order(${_calls(60, r'$n')}), '
        '@Pay(${_calls(60, r'$n')}), @Set(\$n, ${_calls(60, '7')})]))\n\$n = 1';
    final first = _Host();
    final stopped = first.open(program);
    await _tap(stopped);
    expect(first.calls, hasLength(2));

    final state = jsonDecode(jsonEncode(stopped.state)) as Map;
    final second = _Host()..declines = false;
    final session = second.open(program, state: state.cast());
    await _tap(session);
    expect(second.calls, [first.calls.last]);
    expect(session.state[r'$n'], 7);
  });

  test('list functions compare actions with many calls inside calls', () {
    final host = _Host();
    final a = _set(60), b = _set(60, '2');
    expect(host.value('@Count(@Unique([$a, $a, $b]))'), 2);
    expect(host.value('@Includes([$a], $a)'), isTrue);
    expect(host.value('@Includes([$a], $b)'), isFalse);
    expect(host.value('@IndexOf([$a, $b], $b)'), 1);
    expect(host.value('@Count(@Toggle([$a], $a))'), 0);
    expect(host.value('@Join([$a], "")'), hasLength(lessThan(10000)));
  });

  group('a chat with an action in a variable', () {
    Future<String> save(int calls) async {
      final program =
          'root = Out(\$n, @Set(\$n, 5))\n\$n = 1\n\$a = ${_set(calls)}';
      String? saved;
      final answers = OpenUiAnswers(
        library: _Host().library,
        onSave: (_, text) => saved = text,
      )..update('m', program, streaming: false);
      await _tap(answers.sessionOf('m')!);
      answers.dispose();
      return saved!;
    }

    OpenUiSession reopen(String saved) {
      final answers = OpenUiAnswers(library: _Host().library)
        ..update('m', saved, streaming: false);
      addTearDown(answers.dispose);
      return answers.sessionOf('m')!;
    }

    test('saves many calls inside calls and opens again', () async {
      final saved = await save(60);
      expect(saved.length, lessThan(20000));
      final session = reopen(saved);
      expect(session.errors, isEmpty);
      expect(session.state[r'$n'], 5);
    });

    test("saves lang-core's form of a few", () async {
      final saved = await save(3);
      expect(saved, contains('"mappedProps":{"number":{"k":"Comp"'));
      expect(reopen(saved).state[r'$n'], 5);
    });

    test('shows its state to the model', () {
      final session = _Host().open('root = Out(1)\n\$n = 1\n\$a = ${_set(60)}');
      final prompt = _Host().library.systemPrompt(
        PromptOptions(state: session.state),
      );
      expect(prompt, contains(r'- $a = {'));
      expect(prompt.length, lessThan(100000));
    });

    test('shows many of them to the model, each below the limit', () {
      final session = _Host().open(
        'root = Out(1)\n\$n = 1\n'
        '${[for (var i = 0; i < 4; i++) '\$a$i = ${_set(13, '$i')}'].join('\n')}',
      );
      expect(Js.repeatsTooMuch(session.state[r'$a0']), isFalse);
      final prompt = _Host().library.systemPrompt(
        PromptOptions(state: session.state),
      );
      expect(prompt.length, lessThan(100000));
    });

    test('opens with the state of a session that is still open', () {
      final host = _Host();
      final program = 'root = Out(\$n)\n\$n = 1\n\$a = ${_set(60)}';
      final state = host.open(program).state;
      final live = {
        ...state,
        actionStateKey: {'key': state[r'$a']},
      };
      final session = host.open(program, state: live)
        ..update(program, streaming: false, restoredState: live);
      expect(session.errors, isEmpty);
      expect(session.state[r'$n'], 1);
    });

    // Version 3.3.1 and older saved the action's syntax, not its value.
    test('follows its default again after a restore', () {
      final host = _Host();
      final program = 'root = Out(\$a)\n\$n = 1\n\$a = ${_set(60)}';
      for (final saved in [
        host.open(program).state,
        {
          r'$a': jsonDecode(
            Js.stringify(host.open(program).state[r'$a'], argsOnce: true),
          ),
        },
        {r'$a': 'typed by the user'},
      ]) {
        final session = host.open(program, state: saved);
        final value = session.root!.props['value'];
        expect(
          value,
          saved[r'$a'] is String ? 'typed by the user' : isA<OpenUiAction>(),
        );
      }
    });
  });
}
