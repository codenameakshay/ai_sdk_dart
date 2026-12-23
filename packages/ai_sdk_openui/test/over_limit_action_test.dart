import 'dart:async';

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

/// A page with buttons, and what their taps sent.
final class _Page {
  _Page(
    String program, {
    Map<String, Object?> state = const {},
    this.offline = false,
  }) {
    final props = {
      'value': S.any(),
      'action': actionSchema.optional(),
      'items': S
          .list(S.object({'label': S.any(), 'action': actionSchema.optional()}))
          .optional(),
    };
    final library = OpenUiLibrary(
      root: _Spec('Out', props),
      components: [_Spec('Out', props)],
      actions: [
        for (final name in ['Pay', 'Refund', 'Ship'])
          ActionSpec(
            name,
            description: '',
            confirm: name == 'Refund' ? 'Really?' : null,
            params: {'amount': S.any(), 'note': S.any().optional()},
            handler: (call) async {
              if (offline && name != 'Ship') {
                return const ActionFailure('Offline');
              }
              sent.add((name, call.params['amount']));
              return const ActionSuccess();
            },
          ),
      ],
    );
    session = OpenUiSession(
      library,
      initialState: {
        r'$big': [for (var i = 0; i < 10000; i++) i],
        ...state,
      },
      tools: [
        OpenUiTool(
          name: 'save',
          call: (args) async {
            sent.add(('save', '$args'));
            return {'saved': args['amount']};
          },
        ),
      ],
    )..update(program, streaming: false);
    addTearDown(session.dispose);
  }

  late final OpenUiSession session;
  bool offline;
  final sent = <Object?>[];

  OpenUiElement child(int index) =>
      session.root!.props.elements('value')[index];

  Future<void> tap(int index) => run(child(index).props.action('action'));

  Future<void> run(OpenUiAction? action, {String nodeId = 'node'}) =>
      session.run(
        action,
        label: 'the label',
        emit: (event) => sent.add((
          event.type,
          event.params['url'] ?? event.humanFriendlyMessage,
        )),
        nodeId: nodeId,
      );
}

/// More rounds than a page may have.
const _over = r'@Count(@Each($big, "i", @Each($big, "j", 1)))';

/// Statements that make `a` a text of more than 1,000,000 characters.
final _longText = [
  for (final (a, b) in [
    'ab',
    'bc',
    'cd',
    'de',
    'ef',
    'fg',
    'gh',
    'hj',
  ].map((pair) => (pair[0], pair[1])))
    '$a = $b + $b',
  'j = "${'x' * 4000}"',
].join('\n');

void main() {
  group('an action whose own values reach a limit sends nothing:', () {
    for (final (name, action) in [
      ('a param', '@Pay($_over + 5)'),
      ('a param that is then null', '@Pay($_over)'),
      ('an optional param', '@Pay(5, $_over)'),
      ('a text that is too long', '@Pay("" + a)'),
      ('a message', '@ToAssistant("Pay " + $_over)'),
      ('a message that is too long', '@ToAssistant(a)'),
      ('the context of a message', '@ToAssistant("Pay", {sum: $_over})'),
      ('a link', '@OpenUrl("https://example.com/" + $_over)'),
      ('a later step', 'Action([@Pay(1), @Pay($_over + 5)])'),
      ('an earlier step', 'Action([@Pay($_over + 5), @ToAssistant("Paid")])'),
      ('a condition', '$_over > 5 ? @Pay(1) : @Pay(2)'),
      ('a condition of a step', 'Action([@Pay(1), $_over > 5 ? @Pay(2) : 0])'),
      ('a condition without another action', '$_over > 5 && @Pay(1)'),
      ('the choice of an action', '[@Pay(1), @Pay(2)][$_over]'),
      ('a loop of steps', 'Action(@Each(\$big, "i", @Pay($_over)))'),
      ('a link in data', '{type: "open_url", url: "https://e.com/" + $_over}'),
      ('another action in data', '{type: "pay", params: {amount: $_over + 5}}'),
      ('a step in data', 'Action([{type: "open_url", url: "e" + $_over}])'),
      (
        'the context in data',
        '{type: "continue_conversation", context: $_over}',
      ),
    ]) {
      test(name, () async {
        final page = _Page('root = Out([Out(1, $action)])\n$_longText');
        await page.tap(0);
        await page.tap(0);
        expect(page.sent, isEmpty);
        expect(page.session.issues, hasLength(1));
        expect(
          page.session.issues.single,
          anyOf(contains('too many items'), contains('1000000 characters')),
        );
      });
    }

    test('and shows that it failed, without asking first', () async {
      final page = _Page('root = Out([Out(1, @Refund($_over + 5))])');
      OpenUiAction action() => page.child(0).props.action('action')!;
      final before = page.session.actionStatus(action(), nodeId: 'node')!;
      expect(before.phase, ActionPhase.idle);
      expect(before.confirm, isNull);
      expect(action().isEmpty, isFalse);

      var changes = 0;
      page.session.listen(() => changes++);
      await page.tap(0);
      final after = page.session.actionStatus(action(), nodeId: 'node')!;
      expect(after.phase, ActionPhase.failed);
      expect(after.message, contains('too many items'));
      expect(changes, greaterThan(0));
      expect(page.sent, isEmpty);
      expect(page.session.issues.single, startsWith('Action did not run: '));
    });

    test('also in a list of items, where the others still work', () async {
      final page = _Page(
        'root = Out(1, null, [{label: $_over, action: @Pay(1)}, '
        '{label: "b", action: @Pay($_over + 5)}, '
        '{label: "c", action: $_over > 5 ? @Pay(2) : @Pay(3)}, '
        '{label: "d", action: @Pay(4)}])',
      );
      final items = page.session.root!.props.list('items');
      for (final item in items) {
        await page.run((item! as Map)['action'] as OpenUiAction?);
      }
      expect(page.sent, [('Pay', 1), ('Pay', 4)]);
    });

    test('also when only its component is over a limit', () async {
      // Past the limit for repeated components, no component comes again.
      final page = _Page(
        [
          r'root = Out([Out($v1), Out($card), Out($card)])',
          r'$card = [Out(1, $n > 0 ? @Pay(1) : @Pay(2))]',
          r'$n = 1',
          for (var i = 1; i < 40; i++)
            '\$v$i = [Out(\$v${i + 1}), Out(\$v${i + 1})]',
          r'$v40 = [Out(1)]',
        ].join('\n'),
      );
      for (final index in [1, 2]) {
        final cards = page.child(index).props.elements('value');
        for (final card in cards) {
          await page.run(card.props.action('action'));
        }
      }
      expect(page.sent, everyElement(('Pay', 1)));
    });
  });

  group('a control does not take a missing action for none', () {
    for (final (name, action, expected) in [
      ('from a condition', '$_over > 5 ? @Pay(1) : null', 0),
      ('from a list', '[@Pay(1), @Pay(2)][$_over]', 0),
      ('but has none when there is none', 'null', 1),
    ]) {
      test('$name, however a host reads it', () async {
        final page = _Page(
          'root = Out([Out(1, $action)], null, '
          '[{label: "a", action: $action}, {label: "b"}])',
        );
        await page.run(page.child(0).props['action'] as OpenUiAction?);
        final items = page.session.root!.props.list('items');
        await page.run((items.first! as Map)['action'] as OpenUiAction?);
        expect(page.sent, hasLength(expected * 2));
      });
    }

    test('and does not send a part of its label', () async {
      for (final (control, expected) in [
        ('Out("Buy " + a)', <Object?>[]),
        ('Out(a, {type: "continue_conversation"})', <Object?>[]),
        ('Out(a, @Pay(1))', [('Pay', 1)]),
      ]) {
        final page = _Page('root = Out([$control, Out("Buy")])\n$_longText');
        await page.tap(0);
        expect(page.sent, expected, reason: control);
        expect(page.session.issues, hasLength(1));
        await page.tap(1);
        expect(page.sent.last, (ActionEvent.continueConversation, 'the label'));
      }
    });
  });

  test('a record with a type of its own is no action', () {
    final chart = _Spec('Chart', {
      'label': S.string().nullable().optional(),
      'series': S.object({
        'type': S.literal('line'),
        'points': S.list(S.any()),
      }).optional(),
      'action': actionSchema.optional(),
    });
    final library = OpenUiLibrary(root: chart, components: [chart]);
    final session =
        OpenUiSession(
          library,
          initialState: {
            r'$big': [for (var i = 0; i < 10000; i++) i],
          },
        )..update(
          'root = Chart("Buy " + $_over, $_over > 5 ? {type: "line", points: []} '
          ': null)',
          streaming: false,
        );
    addTearDown(session.dispose);
    expect(session.root!.props['series'], isNull);
    // Its label misses a part, also where a label can be null.
    expect(session.root!.props.action('action')!.isEmpty, isFalse);
  });

  test('the error of an action goes when it runs', () async {
    final page = _Page(
      'root = Out([Out(1, @Pay($_over + 5)), Out(1, @Ship($_over + 5)), '
      r'Out(1, @Set($big, [1, 2]))])',
    );
    await page.tap(0);
    await page.tap(1);
    expect(page.session.issues, hasLength(1));
    await page.tap(2);
    await page.tap(0);
    expect(page.session.issues, hasLength(1));
    await page.tap(1);
    expect(page.session.issues, isEmpty);
    expect(page.sent, [('Pay', 7), ('Ship', 7)]);
  });

  group('an action that uses a statement that is left out', () {
    // The last one is a list of 2^20 items.
    final many = [
      for (var i = 0; i < 20; i++) 'c$i = [c${i + 1}, c${i + 1}]',
      'c20 = 1',
      'm = Mutation("save", {amount: @Count(c0) + 5})',
      'act = Action([@Pay(c0)])',
      'pay = @Pay(1)',
    ].join('\n');
    for (final (name, action) in [
      ('in a param', '@Pay(@Count(c0) + 5)'),
      ('in a message', '@ToAssistant("Pay " + @Count(c0))'),
      ('in a Mutation', '@Run(m)'),
      ('in a statement', 'act'),
      ('in a step that sets a variable', '@Set(\$n, @Count(c0))'),
      ('as the action', 'c0'),
    ]) {
      test('$name sends nothing', () async {
        final page = _Page(
          'root = Out([Out(1, $action), Out(1, pay), Out(1)])\n$many\n\$n = 1',
        );
        await page.tap(0);
        expect(page.sent, isEmpty);
        expect(page.session.state[r'$n'], 1);
        expect(page.session.issues.first, contains(' is left out'));
        await page.tap(1);
        await page.tap(2);
        expect(page.sent, [
          ('Pay', 1),
          (ActionEvent.continueConversation, 'the label'),
        ]);
      });
    }

    test('through a variable sends nothing until the variable is set, also '
        'after a restore', () async {
      final program =
          'root = Out([Out(1, @Pay(@Count(\$list) + 5)), '
          'Out(1, @Set(\$list, [1, 2]))])\n\$list = c0\n$many';
      final first = _Page(program);
      await first.tap(0);
      expect(first.sent, isEmpty);

      final page = _Page(program, state: first.session.state);
      await page.tap(0);
      expect(page.sent, isEmpty);
      expect(page.session.issues.first, contains('"c0" is left out'));
      await page.tap(1);
      await page.tap(0);
      expect(page.sent, [('Pay', 7)]);
    });

    test('is found among thousands, with few errors', () async {
      final watch = Stopwatch()..start();
      final page = _Page(
        [
          'root = Out([${[for (var i = 0; i < 3000; i++) 'Out(1, @Pay(@Count(s$i)))'].join(', ')}])',
          for (var i = 0; i < 3000; i++) 's$i = [c0, c0]',
          many,
        ].join('\n'),
      );
      expect(page.session.issues, hasLength(1));
      await page.tap(2999);
      expect(page.sent, isEmpty);
      expect(page.session.issues, hasLength(2));
      expect(page.session.issues.last, contains(' is left out'));
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('picks no page when the root is a condition', () async {
      final page = _Page(
        'root = @Count(c0) > 0 ? Out([Out(1, @Pay(1))]) : Out([Out(2)])\n'
        '$many',
      );
      expect(page.session.root, isNull);
      expect(page.session.issues, contains(contains('"c0" is left out')));
    });

    test('is not in the state that goes with other actions', () async {
      final page = _Page(
        'root = Out([Out("Total " + c0), Out("Total")])\n'
        '\$list = [c0, 5]\n\$row = {a: 1, b: {c: c0}}\n\$n = 1\n$many',
      );
      Map<String, Object?>? form;
      await page.session.run(
        null,
        label: 'the label',
        emit: (event) => form = event.formState,
      );
      expect(form!.keys, contains(r'$n'));
      expect(form!.keys, isNot(contains(r'$list')));
      expect(form!.keys, isNot(contains(r'$row')));
      // A field does not store a default that misses a part.
      expect(page.child(0).props.isComplete, isFalse);
      expect(page.child(1).props.isComplete, isTrue);
    });

    test('is not sent as a Query either', () async {
      final page = _Page(
        'root = Out([Out(q)])\n'
        'q = Query("save", {amount: @Count(c0) + 5}, {saved: "nothing"})\n$many',
      );
      await pumpEventQueue();
      expect(page.sent, isEmpty);
      expect(page.child(0).props['value'], {'saved': 'nothing'});
      expect(page.session.issues, hasLength(1));
    });
  });

  group('an action that reads a calculated default over its limit', () {
    final defaults = [
      '\$sum = @Count(@Each(\$big, "i", @Each(\$big, "j", 1)))',
      r'$total = $sum + 100',
      for (var i = 0; i < 30; i++) '\$v$i = [\$v${i + 1}, \$v${i + 1}]',
      r'$v30 = [1]',
      r'$count = @Count($v0)',
      'm = Mutation("save", {amount: \$total})',
      'q = Query("save", {amount: \$total}, {saved: "nothing"})',
    ].join('\n');
    for (final (name, action) in [
      ('itself', r'@Pay($sum + 5)'),
      ('through another one', r'@Pay($total + 5)'),
      ('that repeats others', r'@Pay($count + 5)'),
      ('in a condition', r'$total > 5 ? @Pay(1) : @Pay(2)'),
      ('in a Mutation', '@Run(m)'),
      ('in a step that sets a variable', r'@Set($n, $total)'),
    ]) {
      test('$name sends nothing, until it is set', () async {
        final page = _Page(
          'root = Out([Out(1, $action), Out(1, Action([@Set(\$sum, 1), '
          '@Set(\$total, 7), @Set(\$count, 8)])), Out(q)])\n'
          '$defaults\n\$n = 1',
        );
        await pumpEventQueue();
        await page.tap(0);
        expect(page.sent, isEmpty);
        expect(page.session.state[r'$n'], 1);
        expect(page.child(2).props['value'], {'saved': 'nothing'});
        expect(page.session.issues, isNotEmpty);
        expect(page.session.issues, everyElement(contains('The default of ')));

        await page.tap(1);
        await pumpEventQueue();
        expect(page.sent.last, ('save', '{amount: 7}'));
        final sent = page.sent.length;
        expect(page.child(2).props['value'], {'saved': 7});
        await page.tap(0);
        expect([
          page.sent.length - sent,
          page.session.state[r'$n'],
        ], name.startsWith('in a step') ? [0, 7] : [1, 1]);
      });
    }
  });

  group('a page over its limit', () {
    test('runs the actions whose own values are complete', () async {
      const rows = 'rows = [{price: 100}, {price: 200}]';
      final page = _Page(
        'root = Out([Out($_over), '
        'Out($_over, @Pay(@Sum(rows.price) + 5)), '
        'Out(1, @Sum(rows.price) > 5 ? @Pay(1) : @Pay(2)), '
        'Out(1, @ToAssistant("Pay " + @Sum(rows.price))), '
        'Out(1, @Run(m)), Out(1), Out("Sum " + @Sum(rows.price))])\n'
        'm = Mutation("save", {amount: @Sum(rows.price) + 5})\n$rows',
      );
      for (var i = 0; i < 6; i++) {
        await page.tap(i);
      }
      expect(page.sent, [
        ('Pay', 305),
        ('Pay', 1),
        (ActionEvent.continueConversation, 'Pay 300'),
        ('save', '{amount: 305}'),
        (ActionEvent.continueConversation, 'the label'),
      ]);
      expect(page.child(6).props['value'], 'Sum 300');
    });

    test('is complete again after a step makes its list smaller', () async {
      final page = _Page(
        'root = Out([Out($_over), Out(1, @Pay($_over + 5)), '
        r'Out(1, @Set($big, [1, 2]))])',
      );
      await page.tap(1);
      expect(page.sent, isEmpty);
      await page.tap(2);
      expect(page.child(0).props['value'], 2);
      await page.tap(1);
      expect(page.sent, [('Pay', 7)]);
    });

    test('ends soon when each of many actions is large', () async {
      final watch = Stopwatch()..start();
      final page = _Page(
        'root = Out([Out(@Each(\$big, "i", Out(1, @Pay(@Count(@Each(\$big, '
        '"a", @Each(\$some, "b", 1))) + i)))), Out(1, @Pay(1))])',
        state: {
          r'$some': [for (var i = 0; i < 200; i++) i],
        },
      );
      final rows = page.child(0).props.elements('value');
      await page.run(rows.last.props.action('action'));
      expect(page.sent, isEmpty);
      expect(page.session.issues, hasLength(1));
      await page.tap(1);
      expect(page.sent, [('Pay', 1)]);
      // About a second here; one whole budget for each would take an hour.
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    });

    test('runs the actions of a table that need much together', () async {
      final page = _Page(
        'root = Out(@Each(\$rows, "r", Out(r, '
        'Action([@Ship(r), @Pay(@Count(@Each(\$some, "x", 1)) + r)]))))',
        state: {
          r'$rows': [for (var i = 0; i < 1200; i++) i],
          r'$some': [for (var i = 0; i < 1000; i++) i],
        },
      );
      await page.tap(1199);
      expect(page.sent, [('Ship', 1199), ('Pay', 2199)]);
      expect(page.session.issues, isEmpty);
    });

    test('keeps every row of a list that fits', () async {
      final page = _Page(
        'root = Out([Out($_over), Out(@Each(\$big, "i", '
        'Out("Row " + i, @Pay(i * 2))))])',
      );
      final rows = page.child(1).props.elements('value');
      expect(rows, hasLength(10000));
      await page.run(rows.last.props.action('action'));
      expect(page.sent, [('Pay', 19998)]);
    });
  });

  test('a retry sends the values from before its own steps', () async {
    final page = _Page(
      r'root = Out([Out(1, Action([@Set($list, $big), '
      r'@Pay(@Count(@Each($list, "i", @Each($list, "j", 1))) + 5)]))])'
      '\n'
      r'$list = [1, 2, 3]',
      offline: true,
    );
    await page.tap(0);
    expect(page.sent, isEmpty);
    page.offline = false;
    await page.tap(0);
    expect(page.sent, [('Pay', 8)]);
  });

  test('a plan that is part done stays at its step while its values are not '
      'complete', () async {
    final page = _Page(
      r'root = Out([Out(1, Action([@Ship(1), @Pay(@Count(@Each($list, "i", '
      r'@Each($list, "j", 1))) + 5)])), Out(1, @Set($list, $big)), '
      r'Out(1, @Set($list, [1, 2]))])'
      '\n'
      r'$list = [1, 2, 3]',
      offline: true,
    );
    ActionStatus status() => page.session.actionStatus(
      page.child(0).props.action('action'),
      nodeId: 'node',
    )!;
    await page.tap(0);
    expect(page.sent, [('Ship', 1)]);
    expect(status().phase, ActionPhase.failed);

    page.offline = false;
    await page.tap(1);
    expect(status().phase, ActionPhase.failed);
    await page.tap(0);
    expect(page.sent, [('Ship', 1)]);
    expect(status().phase, ActionPhase.failed);

    await page.tap(2);
    await page.tap(0);
    expect(page.sent, [('Ship', 1), ('Pay', 7)]);
  });

  test('a button works after the answer has streamed, also when its statement '
      'was left out until then', () async {
    for (final (control, sent) in [
      ('Out(1, @Pay(@Count(c0) + 5))', ('Pay', 7)),
      ('@Count(c0) > 0 ? Out(1, @Pay(1)) : Out(2)', ('Pay', 1)),
    ]) {
      final program = [
        'root = Out([$control])',
        for (var i = 0; i < 14; i++) 'c$i = [c${i + 1}, c${i + 1}]',
        'c14 = 1',
      ].join('\n');
      final page = _Page('');
      for (var end = 100; end < program.length; end += 50) {
        page.session.update(program.substring(0, end), streaming: true);
        page.session.root;
      }
      page.session.update(program, streaming: true);
      page.session.root;
      page.session.update(program, streaming: false);
      await page.tap(0);
      expect(page.sent, [sent]);
      expect(page.session.issues, isEmpty);
    }
  });

  group('a Query whose args reach a limit', () {
    const program =
        'root = Out([Out(q), Out(1, @Run(q))])\n'
        r'q = Query("save", {amount: @Count(@Each($list, "i", '
        r'@Each($list, "j", 1))) + 5}, {saved: "nothing"})'
        '\n'
        r'$list = [1, 2]';

    test('is not sent, and has its defaults', () async {
      final page = _Page(
        program,
        state: {
          r'$list': [for (var i = 0; i < 10000; i++) i],
        },
      );
      await pumpEventQueue();
      expect(page.child(0).props['value'], {'saved': 'nothing'});
      await page.tap(1);
      await pumpEventQueue();
      expect(page.sent, isEmpty);
      expect(page.session.isQueryLoading, isFalse);
      expect(page.session.issues.single, contains('too many items'));
    });

    test('sends what reads its default when it has data', () async {
      final gate = Completer<Object?>();
      final sent = <Object?>[];
      final props = {'value': S.any(), 'action': actionSchema.optional()};
      final session =
          OpenUiSession(
            OpenUiLibrary(
              root: _Spec('Out', props),
              components: [_Spec('Out', props)],
            ),
            tools: [
              OpenUiTool(name: 'find', call: (_) => gate.future),
              OpenUiTool(
                name: 'save',
                call: (args) async {
                  sent.add('$args');
                  return null;
                },
              ),
            ],
          )..update(
            [
              'root = Out(r)',
              'r = Query("save", {n: q.n + 5}, 0)',
              'q = Query("find", {}, {n: @Count(c0)})',
              for (var i = 0; i < 20; i++) 'c$i = [c${i + 1}, c${i + 1}]',
              'c20 = 1',
            ].join('\n'),
            streaming: false,
          );
      addTearDown(session.dispose);
      await pumpEventQueue();
      expect(sent, isEmpty);
      gate.complete({'n': 7});
      await pumpEventQueue();
      expect(sent, ['{n: 12}']);
    });

    test('with such defaults sends nothing whenever they show again', () async {
      final calls = <Completer<Object?>>[];
      final sent = <Object?>[];
      final props = {'value': S.any(), 'action': actionSchema.optional()};
      final session =
          OpenUiSession(
            OpenUiLibrary(
              root: _Spec('Out', props),
              components: [_Spec('Out', props)],
            ),
            tools: [
              OpenUiTool(
                name: 'find',
                call: (_) {
                  calls.add(Completer());
                  return calls.last.future;
                },
              ),
              OpenUiTool(name: 'save', call: (args) async => sent.add('$args')),
            ],
          )..update(
            [
              r'root = Out([Out(1, @Run(m)), Out(2, @Set($k, $k + 1))])',
              r'q = Query("find", {k: $k}, {n: @Count(c0)})',
              'm = Mutation("save", {amount: q.n + 5})',
              r'$k = 1',
              for (var i = 0; i < 20; i++) 'c$i = [c${i + 1}, c${i + 1}]',
              'c20 = 1',
            ].join('\n'),
            streaming: false,
          );
      addTearDown(session.dispose);
      Future<void> tap(int index) async {
        await session.run(
          session.root!.props.elements('value')[index].props.action('action'),
          label: 'the label',
          emit: (_) {},
        );
        await pumpEventQueue();
      }

      await pumpEventQueue();
      await tap(0);
      expect(sent, isEmpty);
      calls[0].complete({'n': 7});
      await pumpEventQueue();
      await tap(0);
      expect(sent, ['{amount: 12}']);
      // The last data still shows while the next args load, but not after two.
      await tap(1);
      await tap(1);
      await tap(0);
      expect(sent, hasLength(1));
      calls[1].completeError('Offline');
      await pumpEventQueue();
      await tap(1);
      await tap(0);
      expect(sent, hasLength(1));
      calls.last.complete({'n': 9});
      await pumpEventQueue();
      await tap(0);
      expect(sent.last, '{amount: 14}');
    });

    test('makes incomplete what reads it', () async {
      final page = _Page(
        'root = Out([Out(1, @Pay(q.saved + 5)), Out(1, @Run(m)), Out(r), '
        'Out(q), Out(1, @Set(\$list, [1, 2]))])\n'
        'r = Query("save", {amount: q.saved + 1}, {saved: "none"})\n'
        r'q = Query("save", {amount: @Count(@Each($list, "i", '
        r'@Each($list, "j", 1))) + 5}, {saved: 100})'
        '\n'
        'm = Mutation("save", {amount: q.saved + 5})\n'
        r'$list = $big',
        state: {
          r'$list': [for (var i = 0; i < 10000; i++) i],
        },
      );
      await pumpEventQueue();
      await page.tap(0);
      await page.tap(1);
      expect(page.sent, isEmpty);
      expect(page.child(2).props['value'], {'saved': 'none'});
      expect(page.child(3).props['value'], {'saved': 100});
      expect(page.session.issues, hasLength(1));

      await page.tap(4);
      await pumpEventQueue();
      // It read the defaults of `q`, which was still loading.
      expect(page.child(2).props['value'], {'saved': 101});
      await page.tap(0);
      await page.tap(1);
      expect(page.sent, [
        // In the order of the statements.
        ('save', '{amount: 101}'),
        ('save', '{amount: 7}'),
        ('Pay', 12),
        ('save', '{amount: 12}'),
      ]);
    });

    test('makes incomplete the default that reads it', () async {
      final page = _Page(
        'root = Out([Out(1, @Pay(\$total)), Out(r), '
        'Out(1, @Set(\$list, [1, 2]))])\n'
        'r = Query("save", {amount: \$total}, {saved: "none"})\n'
        r'q = Query("save", {amount: @Count(@Each($list, "i", '
        r'@Each($list, "j", 1))) + 5}, {saved: 100})'
        '\n'
        r'$total = q.saved + 5'
        '\n'
        r'$list = [1]',
        state: {
          r'$list': [for (var i = 0; i < 10000; i++) i],
        },
      );
      await pumpEventQueue();
      await page.tap(0);
      expect(page.sent, isEmpty);
      expect(page.child(1).props['value'], {'saved': 'none'});

      await page.tap(2);
      await pumpEventQueue();
      expect(page.child(1).props['value'], isNot({'saved': 'none'}));
      await page.tap(0);
      expect(page.sent.last, ('Pay', 12));
    });

    test('keeps the result of its last args, and is sent again', () async {
      final page = _Page(
        program.replaceFirst(
          'Out(1, @Run(q))',
          r'Out(1, @Set($list, $big)), Out(1, @Set($list, [1])), '
              'Out(1, @Run(q))',
        ),
      );
      await pumpEventQueue();
      expect(page.sent, [('save', '{amount: 7}')]);
      await page.tap(1);
      await pumpEventQueue();
      expect(page.child(0).props['value'], {'saved': 7});
      expect(page.sent, hasLength(1));
      await page.tap(2);
      await pumpEventQueue();
      expect(page.child(0).props['value'], {'saved': 6});
      expect(page.sent.last, ('save', '{amount: 6}'));
    });
  });

  test('a Mutation whose tool a limit decides is not sent', () async {
    final page = _Page(
      'root = Out([Out(1, @Run(m))])\n'
      'm = Mutation($_over > 5 ? "other" : "save", {amount: 1})',
    );
    await page.tap(0);
    expect(page.sent, isEmpty);
    expect(page.session.issues, isNotEmpty);
  });
}
