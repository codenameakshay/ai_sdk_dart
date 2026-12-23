import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/src/iui/functions/dates.dart';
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

final _out = _Spec('Out', {
  'value': S.any(),
  'action': actionSchema.optional(),
  'field': S.any().optional().reactive(),
});

/// A host with an order action and a payment action that fails [failures]
/// times before it succeeds.
final class _Host {
  _Host({this.failures = 1, this.once = false, this.declines});
  int failures;
  final bool once;

  /// The amounts to decline, instead of the first [failures] payments.
  final Set<Object?>? declines;
  final calls = <ActionInvocation>[];
  final gates = <Completer<ActionResult>>[];
  bool gated = false;

  Iterable<ActionInvocation> named(String name) =>
      calls.where((c) => c.name == name);

  List<String> get log => [
    for (final c in calls) '${c.name}${jsonEncode(c.params)}',
  ];

  late final library = OpenUiLibrary(
    root: _out,
    components: [_out],
    functions: dateFunctions,
    actions: [
      ActionSpec(
        'Order',
        description: '',
        params: {'sku': S.any().optional()},
        disableAfterSuccess: once,
        handler: (i) async {
          calls.add(i);
          return ActionSuccess({'orderId': 'o-${named('Order').length}'});
        },
      ),
      ActionSpec(
        'Pay',
        description: '',
        params: {'amount': S.any(), 'at': S.any().optional()},
        handler: (i) {
          calls.add(i);
          if (gated) {
            gates.add(Completer());
            return gates.last.future;
          }
          return Future.value(
            (declines?.contains(i.params['amount']) ?? failures-- > 0)
                ? const ActionFailure('Card declined')
                : const ActionSuccess(),
          );
        },
      ),
      ActionSpec(
        'PayBound',
        description: '',
        params: {'amount': S.number().boundOnly()},
        handler: (i) async {
          calls.add(i);
          return const ActionFailure('Card declined');
        },
      ),
    ],
  );

  OpenUiSession open(
    String program, {
    Map<String, Object?> state = const {},
    Future<ActionResult> Function(ActionInvocation)? resolve,
    List<BoundRecord> records = const [],
    List<OpenUiTool> tools = const [],
    DateTime Function()? clock,
    String scope = 'm1',
  }) {
    final session = OpenUiSession(
      library,
      initialState: state,
      resolveAction: resolve,
      records: records,
      tools: tools,
      clock: clock,
      actionScope: scope,
    )..update(program, streaming: false);
    addTearDown(session.dispose);
    return session;
  }
}

List<OpenUiElement> _elements(OpenUiSession s) => [
  s.root!,
  ...s.root!.props.elements('value'),
];

OpenUiElement _element(OpenUiSession s, [int index = 0]) => _elements(s)[index];

Future<void> _tap(OpenUiSession s, {int index = 0, String node = 'button'}) =>
    s.run(
      _element(s, index).props.action('action'),
      label: '',
      emit: (_) {},
      nodeId: node,
    );

ActionStatus _status(
  OpenUiSession s, {
  int index = 0,
  String node = 'button',
}) => s.actionStatus(_element(s, index).props.action('action'), nodeId: node)!;

/// The user types [value] into the field bound to the root's `$variable`.
void _type(OpenUiSession s, Object? value) =>
    s.field('field', _element(s).props['field']).set(value);

/// What a saved transcript gives back.
Map<String, Object?> _saved(OpenUiSession s) =>
    (jsonDecode(jsonEncode(s.state)) as Map).cast();

/// [_saved] as 3.1.0 wrote it: the same JSON without the retries.
Map<String, Object?> _savedBefore330(OpenUiSession s) {
  final state = _saved(s);
  (state['__openui_actions']! as Map).remove('__retries');
  return state;
}

void main() {
  group('a plain retry sends the first params and key again', () {
    test('when the plan itself set the value it sends', () async {
      final host = _Host(failures: 3);
      final s = host.open(
        r'$amount = 1'
        '\n'
        r'root = Out($amount, Action([@Set($amount, $amount + 1), @Pay($amount)]))',
      );
      await _tap(s);
      final first = host.calls.single;
      expect(_status(s).phase, ActionPhase.failed);
      expect(_status(s).message, 'Card declined');
      expect(_status(s).idempotencyKey, first.idempotencyKey);
      await _tap(s);
      await _tap(s);
      await _tap(s);
      expect(host.calls, hasLength(4));
      expect(host.calls.map((c) => jsonEncode(c.params)).toSet(), {
        jsonEncode(first.params),
      });
      expect(host.calls.map((c) => c.idempotencyKey).toSet(), {
        first.idempotencyKey,
      });
      expect(s.state[r'$amount'], 2, reason: '@Set ran once');
      expect(_status(s).phase, isNot(ActionPhase.failed));
    });

    group('for an amount that is a calculated default', () {
      const order =
          r'$count = 2'
          '\n'
          r'$total = $count * 10'
          '\n'
          r'root = Out($total, Action([@Set($count, $count + 1), @Order(), @Pay($total)]), $count)';

      for (final restored in [false, true]) {
        test('until the user changes what it reads '
            '(restored: $restored)', () async {
          final host = _Host(failures: 2);
          var s = host.open(order);
          await _tap(s);
          if (restored) s = host.open(order, state: _saved(s));
          await _tap(s);
          final [first, second] = host.named('Pay').toList();
          expect(first.params, {'amount': 20});
          expect(second.params, first.params);
          expect(second.idempotencyKey, first.idempotencyKey);
          // The value that the plan itself had set, now as the user's own.
          host.failures = 1;
          final t = host.open(order);
          await _tap(t);
          _type(t, 3);
          await _tap(t);
          expect(host.named('Pay').last.params, {'amount': 30});
          expect(
            host.named('Pay').last.idempotencyKey,
            isNot(first.idempotencyKey),
          );
          expect(host.named('Order'), hasLength(2));
        });

        test('when a step before the payment had failed '
            '(restored: $restored)', () async {
          final host = _Host(failures: 2);
          // The first @Pay fails, so the last one has not been sent yet.
          const program =
              r'$count = 2'
              '\n'
              r'$total = $count * 10'
              '\n'
              r'root = Out($total, Action([@Set($count, $count + 1), @Pay(1), @Pay($total)]))';
          var s = host.open(program);
          await _tap(s);
          if (restored) s = host.open(program, state: _saved(s));
          await _tap(s);
          await _tap(s);
          expect(host.calls.last.params, {'amount': 20});
        });

        test('when a Query has another result (restored: $restored)', () async {
          var price = 5;
          final host = _Host(failures: 1);
          final tools = [
            OpenUiTool(name: 'price', call: (_) async => {'price': price}),
          ];
          const program =
              r'$total = q.price * 2'
              '\n'
              'q = Query("price", {}, {price: 0})\n'
              r'root = Out($total, @Pay($total))';
          var s = host.open(program, tools: tools);
          await pumpEventQueue();
          await _tap(s);
          price = 7;
          if (restored) {
            s = host.open(program, tools: tools, state: _saved(s));
          } else {
            s.retryQueries();
          }
          await pumpEventQueue();
          expect(_element(s).props['value'], 14);
          await _tap(s);
          expect(host.calls.last.params, {'amount': 10});
          expect(
            host.calls.last.idempotencyKey,
            host.calls.first.idempotencyKey,
          );
        });
      }
    });

    test('after a restore', () async {
      final host = _Host(failures: 2);
      const program =
          r'$amount = 1'
          '\n'
          r'root = Out($amount, Action([@Set($amount, $amount + 1), @Pay($amount)]))';
      final before = host.open(program);
      await _tap(before);
      final s = host.open(program, state: _saved(before));
      expect(_status(s).message, 'Card declined');
      await _tap(s);
      expect(host.calls[1].params, host.calls[0].params);
      expect(host.calls[1].idempotencyKey, host.calls[0].idempotencyKey);
      expect(s.state[r'$amount'], 2);
    });

    for (final restored in [false, true]) {
      test('when a param reads the clock (restored: $restored)', () async {
        var now = DateTime.utc(2026, 12, 23, 10);
        final host = _Host(failures: 2);
        const program = 'root = Out(1, Action([@Pay(5, @Now())]))';
        var s = host.open(program, clock: () => now);
        await _tap(s);
        now = now.add(const Duration(minutes: 3));
        if (restored) {
          s = host.open(program, state: _saved(s), clock: () => now);
        } else {
          s.update('$program\n', streaming: false);
        }
        await _tap(s);
        expect(host.calls[1].params, host.calls[0].params);
        expect(host.calls[1].idempotencyKey, host.calls[0].idempotencyKey);
      });
    }

    test('when a Query gives other data meanwhile', () async {
      var price = 10;
      final host = _Host(failures: 2);
      final s = host.open(
        'q = Query("price", {}, {amount: 0})\n'
        'root = Out(q.amount, Action([@Pay(q.amount)]))',
        tools: [
          OpenUiTool(name: 'price', call: (_) async => {'amount': price}),
        ],
      );
      await pumpEventQueue();
      await _tap(s);
      price = 12;
      s.retryQueries();
      await pumpEventQueue();
      expect(_element(s).props['value'], 12);
      await _tap(s);
      expect(host.calls[1].params, {'amount': 10});
      expect(host.calls[1].idempotencyKey, host.calls[0].idempotencyKey);
    });
  });

  group('a corrected value', () {
    const program =
        r'$amount = 100'
        '\n'
        r'root = Out($amount, Action([@Order(), @Pay($amount)]), $amount)';

    for (final once in [false, true]) {
      test('goes out with a new key, and the finished step does not repeat '
          '(disableAfterSuccess: $once)', () async {
        final host = _Host(once: once);
        final s = host.open(program);
        await _tap(s);
        _type(s, 200);
        final status = _status(s);
        expect(status.phase, ActionPhase.idle);
        expect(status.message, isNull);
        expect(status.disabled, isFalse);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
        expect(host.calls[2].idempotencyKey, status.idempotencyKey);
        expect(
          host.calls[2].idempotencyKey,
          isNot(host.calls[1].idempotencyKey),
        );
        expect(host.calls[2].results, {
          'Order': {'orderId': 'o-1'},
        });
        expect(_status(s).phase, ActionPhase.done);
      });
    }

    test('changed back before the retry is the first write again', () async {
      final host = _Host();
      final s = host.open(program);
      await _tap(s);
      _type(s, 200);
      _type(s, 100);
      expect(_status(s).phase, ActionPhase.failed);
      await _tap(s);
      expect(host.log.last, 'Pay{"amount":100}');
      expect(host.calls[2].idempotencyKey, host.calls[1].idempotencyKey);
    });

    test('made after a restore still resumes at the failed step', () async {
      final host = _Host();
      final before = host.open(program);
      await _tap(before);
      final s = host.open(program, state: _saved(before));
      _type(s, 200);
      await _tap(s);
      expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
    });

    test('in a finished step does not repeat that step', () async {
      final host = _Host();
      final s = host.open(
        r'$amount = 100'
        '\n'
        r'root = Out($amount, Action([@Order($amount), @Pay($amount)]), $amount)',
      );
      await _tap(s);
      _type(s, 200);
      await _tap(s);
      expect(host.log, [
        'Order{"sku":100}',
        'Pay{"amount":100}',
        'Pay{"amount":200}',
      ]);
      expect(host.calls.last.results, {
        'Order': {'orderId': 'o-1'},
      });
    });

    test('wins over a value the plan set before', () async {
      final host = _Host();
      final s = host.open(
        r'$amount = 1'
        '\n'
        r'root = Out($amount, Action([@Set($amount, 50), @Pay($amount)]), $amount)',
      );
      await _tap(s);
      expect(s.state[r'$amount'], 50);
      _type(s, 50);
      await _tap(s);
      expect(host.log, ['Pay{"amount":1}', 'Pay{"amount":50}']);
      expect(s.state[r'$amount'], 50, reason: '@Set does not run again');
    });

    test('that the field already shows is still the user\'s, and the control '
        'hears of it', () async {
      final host = _Host();
      final s = host.open(
        r'$amount = 1'
        '\n'
        r'root = Out($amount, Action([@Set($amount, 50), @Pay($amount)]), $amount)',
      );
      await _tap(s);
      var heard = 0;
      s.listen(() => heard++);
      expect(_status(s).phase, ActionPhase.failed);
      _type(s, 50);
      expect(
        heard,
        1,
        reason: 'the store itself is silent about an equal value',
      );
      expect(_status(s).phase, ActionPhase.idle);
    });

    test(
      'survives a new declaration that applies the saved state again',
      () async {
        final host = _Host();
        const program =
            r'$amount = 1'
            '\n'
            r'root = Out($amount, Action([@Set($amount, 50), @Pay($amount)]), $amount)';
        final before = host.open(program);
        await _tap(before);
        final saved = _saved(before);
        final s = host.open(program, state: saved)
          ..update(program, streaming: false, restoredState: saved);
        _type(s, 70);
        s.update(
          '$program\n\$note = ""',
          streaming: false,
          restoredState: saved,
        );
        await _tap(s);
        expect(host.log, ['Pay{"amount":1}', 'Pay{"amount":70}']);
        expect(
          host.calls[1].idempotencyKey,
          isNot(host.calls[0].idempotencyKey),
        );
      },
    );

    test('wins over a pending plan that set it', () async {
      final host = _Host()..gated = true;
      final s = host.open(
        r'$amount = 1'
        '\n'
        r'root = Out($amount, Action([@Set($amount, 50), @Pay($amount)]), $amount)',
      );
      final running = _tap(s);
      _type(s, 70);
      host.gates.single.complete(const ActionFailure('Card declined'));
      await running;
      host.gated = false;
      await _tap(s);
      expect(host.log.last, 'Pay{"amount":70}');
    });
  });

  group('a finished plan', () {
    test('runs again from the start with new keys', () async {
      final host = _Host();
      final s = host.open(
        r'$amount = 100'
        '\n'
        r'root = Out($amount, Action([@Order(), @Pay($amount)]), $amount)',
      );
      await _tap(s);
      _type(s, 200);
      await _tap(s);
      await _tap(s);
      expect(host.log.skip(3), ['Order{}', 'Pay{"amount":200}']);
      expect(host.calls[3].attempt, 2);
      expect(host.calls[4].attempt, 2);
      _type(s, 100);
      await _tap(s);
      expect(host.log.skip(5), [
        'Order{}',
        'Pay{"amount":100}',
      ], reason: 'the first failure is over once the plan has finished');
    });

    test('leaves nothing extra in the saved state', () async {
      final host = _Host();
      final s = host.open('root = Out(1, Action([@Order(), @Pay(1)]))');
      await _tap(s);
      expect((s.state['__openui_actions'] as Map), contains('__retries'));
      await _tap(s);
      expect(
        (s.state['__openui_actions'] as Map),
        isNot(contains('__retries')),
      );
    });
  });

  group('an unknown step', () {
    test(
      'blocks the plan until it is resolved, whatever the user edits',
      () async {
        const program =
            r'$amount = 100'
            '\n'
            r'root = Out($amount, Action([@Order(), @Pay($amount)]), $amount)';
        final host = _Host(failures: 0)..gated = true;
        final before = host.open(program);
        unawaited(_tap(before));
        await pumpEventQueue();
        final answer = Completer<ActionResult>();
        final asked = <ActionInvocation>[];
        final s = host.open(
          program,
          state: _saved(before),
          resolve: (i) {
            asked.add(i);
            return answer.future;
          },
        );
        host.gated = false;
        _type(s, 200);
        expect(_status(s).phase, ActionPhase.unknown);
        expect(_status(s).disabled, isTrue);
        await _tap(s);
        expect(host.named('Pay'), hasLength(1));

        answer.complete(const ActionFailure('Card declined'));
        await pumpEventQueue();
        expect(asked.single.params, {'amount': 100});
        expect(_status(s).disabled, isFalse);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
      },
    );

    test('that went through is a finished step', () async {
      const program =
          r'$amount = 100'
          '\n'
          r'root = Out($amount, Action([@Pay($amount), @Order($amount)]), $amount)';
      final host = _Host(failures: 0)..gated = true;
      final before = host.open(program);
      unawaited(_tap(before));
      final s = host.open(
        program,
        state: _saved(before),
        resolve: (_) async => const ActionSuccess(),
      );
      await pumpEventQueue();
      _type(s, 200);
      await _tap(s);
      expect(host.log, ['Pay{"amount":100}', 'Order{"sku":200}']);
    });
  });

  group('the same plan is found again', () {
    test('after a re-render and while the message streams', () async {
      final host = _Host();
      const program =
          r'$amount = 100'
          '\n'
          r'root = Out($amount, Action([@Order(), @Pay($amount)]), $amount)';
      final s = host.open(program);
      await _tap(s);
      s.update('$program\nx = Out("st', streaming: true);
      expect(_status(s).phase, ActionPhase.failed);
      s.update('$program\nx = Out("still here")', streaming: false);
      _type(s, 200);
      await _tap(s);
      expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
    });

    test('when an edited message corrects the failed step', () async {
      final host = _Host();
      final s = host.open('root = Out(1, Action([@Order(), @Pay(100)]))');
      await _tap(s);
      s.update(
        'root = Out(1, Action([@Order(), @Pay(200)]))',
        streaming: false,
      );
      await _tap(s);
      expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
    });

    test('when an edited message only rewrites a finished step', () async {
      final host = _Host();
      final s = host.open('root = Out(1, Action([@Order("ab"), @Pay(100)]))');
      await _tap(s);
      s.update(
        'root = Out(1, Action([@Order("a" + "b"), @Pay(200)]))',
        streaming: false,
      );
      await _tap(s);
      expect(host.log.skip(1), ['Pay{"amount":100}', 'Pay{"amount":200}']);
    });

    test('in a list that grew above it', () async {
      final host = _Host();
      String rows(String ids) =>
          '\$ids = $ids\n'
          r'root = Out(@Each($ids, "id", Out(id, Action([@Order(id), @Pay(id)]))))';
      final s = host.open(rows('["b"]'));
      await _tap(s, index: 1, node: 'list/0');
      s.update(rows('["a", "b"]'), streaming: false);
      expect(_status(s, index: 1, node: 'list/0').phase, ActionPhase.idle);
      expect(_status(s, index: 2, node: 'list/1').phase, ActionPhase.failed);
      await _tap(s, index: 1, node: 'list/0');
      await _tap(s, index: 2, node: 'list/1');
      expect(host.log, [
        'Order{"sku":"b"}',
        'Pay{"amount":"b"}',
        'Order{"sku":"a"}',
        'Pay{"amount":"a"}',
        'Pay{"amount":"b"}',
      ]);
    });

    test('by another control with the same action and params', () async {
      final host = _Host();
      final s = host.open(
        'root = Out([a, b])\n'
        'a = Out(1, Action([@Order(), @Pay(5)]))\n'
        'b = Out(2, Action([@Order(), @Pay(5)]))',
      );
      await _tap(s, index: 1, node: 'a');
      expect(_status(s, index: 2, node: 'b').phase, ActionPhase.failed);
      await _tap(s, index: 2, node: 'b');
      expect(host.log, ['Order{}', 'Pay{"amount":5}', 'Pay{"amount":5}']);
      expect(_status(s, index: 1, node: 'a').phase, ActionPhase.done);
    });
  });

  group('another plan starts from its first step', () {
    for (final (name, next) in [
      ('a finished step changed', '@Order("x"), @Pay(100)'),
      ('a step was added before it', '@Pay(1), @Order(), @Pay(100)'),
      ('the failed step is another action', '@Order(), @Order("gift")'),
    ]) {
      test('when $name', () async {
        final host = _Host();
        final s = host.open('root = Out(1, Action([@Order(), @Pay(100)]))');
        await _tap(s);
        host.calls.clear();
        s.update('root = Out(1, Action([$next]))', streaming: false);
        await _tap(s);
        final first = next.startsWith('@Pay') ? 'Pay' : 'Order';
        expect(host.calls.first.name, first);
        expect(host.calls, hasLength(next.split('@').length - 1));
      });
    }

    test('when a list row took the place of the failed one', () async {
      final host = _Host();
      String rows(String ids) =>
          '\$ids = $ids\n'
          r'root = Out(@Each($ids, "id", Out(id, Action([@Order(), @Pay(id)]))))';
      final s = host.open(rows('["a"]'));
      await _tap(s, index: 1, node: 'list/0');
      s.update(rows('["b"]'), streaming: false);
      await _tap(s, index: 1, node: 'list/0');
      expect(host.log.skip(2), ['Order{}', 'Pay{"amount":"b"}']);
    });

    test('when steps made from a list moved', () async {
      final host = _Host(declines: {'b'});
      String program(String ids) =>
          '\$ids = $ids\n'
          r'root = Out(1, Action(@Each($ids, "id", @Pay(id))))';
      final s = host.open(program('["a", "b"]'));
      await _tap(s);
      s.update(program('["z", "a", "b"]'), streaming: false);
      await _tap(s);
      expect(host.log, [
        'Pay{"amount":"a"}',
        'Pay{"amount":"b"}',
        'Pay{"amount":"z"}',
        'Pay{"amount":"a"}',
        'Pay{"amount":"b"}',
      ]);
    });

    test('when a control without an id shares only the step names', () async {
      final host = _Host();
      final s = host.open(
        'root = Out([a, b])\n'
        'a = Out(1, Action([@Order(), @Pay(1)]))\n'
        'b = Out(2, Action([@Order(), @Pay(2)]))',
      );
      await _tap(s, index: 1, node: '');
      await _tap(s, index: 2, node: '');
      expect(host.log.skip(2), ['Order{}', 'Pay{"amount":2}']);
    });

    test('when two actions of one control share only the step names', () async {
      final host = _Host();
      final s = host.open(
        'root = Out([a, b])\n'
        'a = Out(1, Action([@Order(), @Pay(1)]))\n'
        'b = Out(2, Action([@Order(), @Pay(2)]))',
      );
      await _tap(s, index: 1, node: 'same');
      await _tap(s, index: 2, node: 'same');
      expect(host.log.skip(2), ['Order{}', 'Pay{"amount":2}']);
    });
  });

  group('saved state', () {
    // Saved by the published 3.1.0.
    const program =
        r'$amount = 100'
        '\n'
        r'root = Out($amount, Action([@CreateOrder(), @Charge($amount)]), $amount)';
    const order =
        '"d509ea8bbc1ad811":{"phase":"done","attempt":1,"data":{"orderId":"o-1"}}';
    const failed =
        '{"\$amount":100,"__openui_actions":{$order,"%CHARGE%":'
        '{"phase":"failed","attempt":1,"message":"Card declined"},"__plans":'
        '{"%PLAN%":{"phase":"failed","cursor":1,"message":"Card declined"}}}}';

    test('of 3.1.0 resumes at the failed step', () async {
      final log = <String>[];
      final library = OpenUiLibrary(
        root: _out,
        components: [_out],
        actions: [
          ActionSpec(
            'CreateOrder',
            description: '',
            params: const {},
            handler: (i) async {
              log.add('CreateOrder ${i.idempotencyKey}');
              return const ActionSuccess();
            },
          ),
          ActionSpec(
            'Pay',
            description: '',
            params: {'amount': S.number()},
            handler: (i) async {
              log.add('Pay ${jsonEncode(i.params)} ${i.idempotencyKey}');
              return const ActionSuccess();
            },
          ),
        ],
      );
      final saved =
          (jsonDecode(
                    failed
                        .replaceAll('%CHARGE%', 'a3d6be306f3df696')
                        .replaceAll('%PLAN%', '66f267be9596df54'),
                  )
                  as Map)
              .cast<String, Object?>();
      OpenUiSession open() {
        final s = OpenUiSession(library, initialState: saved, actionScope: 'm1')
          ..update(program.replaceAll('@Charge', '@Pay'), streaming: false);
        addTearDown(s.dispose);
        return s;
      }

      final retried = open();
      expect(_status(retried).phase, ActionPhase.failed);
      expect(_status(retried).message, 'Card declined');
      await _tap(retried);
      expect(log, ['Pay {"amount":100} a3d6be306f3df696-1']);

      log.clear();
      final corrected = open();
      _status(corrected);
      _type(corrected, 200);
      await _tap(corrected);
      expect(log.single, startsWith('Pay {"amount":200} '));
      expect(log.single, isNot(endsWith('a3d6be306f3df696-1')));
    });

    group('of 3.1.0', () {
      const program =
          r'$amount = 100'
          '\n'
          r'root = Out($amount, Action([@Order(), @Pay($amount)]), $amount)';

      test('resumes at the failed step when the user corrects a value before '
          'the control is built', () async {
        final host = _Host();
        final before = host.open(program);
        await _tap(before);
        final s = host.open(program, state: _savedBefore330(before));
        _type(s, 200);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
      });

      test('resumes when the state comes with a later version of the '
          'answer', () async {
        final host = _Host();
        final before = host.open(program);
        await _tap(before);
        final s = host.open(
          r'$amount = 100'
          '\n'
          r'root = Out($amount)',
        );
        expect(s.root, isNotNull);
        s.update(
          program,
          streaming: false,
          restoredState: _savedBefore330(before),
        );
        _type(s, 200);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
      });

      test('blocks an unknown plan when the user corrects a value before the '
          'control is built', () async {
        final host = _Host(failures: 0)..gated = true;
        final before = host.open(program);
        unawaited(_tap(before));
        await pumpEventQueue();
        final s = host.open(
          program,
          state: _savedBefore330(before),
          resolve: (_) => Completer<ActionResult>().future,
        );
        host.gated = false;
        _type(s, 200);
        expect(_status(s).phase, ActionPhase.unknown);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}']);
      });

      test('keeps the correction when a new declaration applies the saved '
          'state again', () async {
        final host = _Host();
        final before = host.open(program);
        await _tap(before);
        final saved = _savedBefore330(before);
        final s = host.open(program, state: saved)
          ..update(program, streaming: false, restoredState: saved);
        _type(s, 200);
        s.update(
          '$program\n\$note = ""',
          streaming: false,
          restoredState: saved,
        );
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
      });

      test('still belongs to its control when an edited message corrects the '
          'failed step', () async {
        final host = _Host();
        const first = 'root = Out(1, Action([@Order(), @Pay(100)]))';
        final before = host.open(first);
        await _tap(before);
        final s = host.open(first, state: _savedBefore330(before));
        expect(_status(s).phase, ActionPhase.failed);
        s.update(first.replaceAll('100', '200'), streaming: false);
        await _tap(s);
        expect(host.log, ['Order{}', 'Pay{"amount":100}', 'Pay{"amount":200}']);
      });
    });

    test(
      'with a cursor or an attempt that is not a count is ignored',
      () async {
        final host = _Host();
        const program = 'root = Out(1, Action([@Order(), @Pay(100)]))';
        final before = host.open(program);
        await _tap(before);
        final json = jsonEncode(before.state);
        for (final (from, to) in [
          ('"phase":"failed","cursor":1', '"phase":"done","cursor":-1'),
          ('"phase":"failed","cursor":1', '"phase":"pending","cursor":-1'),
          ('"cursor":1', '"cursor":1e999'),
          ('"attempt":1', '"attempt":1e999'),
          ('"attempt":1', '"attempt":-1e999'),
        ]) {
          expect(json, contains(from));
          final s = host.open(
            program,
            state: (jsonDecode(json.replaceAll(from, to)) as Map).cast(),
            resolve: (_) => Completer<ActionResult>().future,
          );
          expect(() => _status(s), returnsNormally, reason: to);
          await _tap(s);
        }
      },
    );

    test('of a malformed retry is ignored', () async {
      final host = _Host();
      const program = 'root = Out(1, Action([@Order(), @Pay(100)]))';
      final before = host.open(program);
      await _tap(before);
      for (final broken in <Object?>[
        null,
        'x',
        <Object?>[],
        <String, Object?>{},
        {'id': 1, 'calls': 'x', 'bases': 3, 'at': 'y'},
        {
          'id': 'x',
          'calls': ['Order', 'Pay'],
          'bases': [null, null],
          'at': 1,
        },
      ]) {
        final state = _saved(before);
        final actions = state['__openui_actions']! as Map;
        actions['__retries'] = {
          for (final key in (actions['__plans'] as Map).keys) key: broken,
        };
        host.calls.clear();
        final s = host.open(program, state: state);
        await _tap(s);
        expect(host.log, ['Pay{"amount":100}'], reason: '$broken');
      }
    });

    group('of a failed plan has no value from a host record', () {
      final records = [
        BoundRecord('bill', {
          'total': 424242,
          'items': [
            {'id': 'r1', 'amount': 424242},
          ],
        }),
      ];
      // Fills $t from the record, as a control the user tapped earlier.
      const fill =
          r'$t = 0'
          '\n'
          'root = Out([a, b])\n'
          r'a = Out(1, Action([@Set($t, $bill.total)]))'
          '\n';
      final programs = {
        'read directly':
            r'root = Out(1, Action([@Order(), @Pay($bill.total)]))',
        'read through a statement':
            r't = $bill.total'
            '\n'
            r'root = Out(1, Action([@Order(), @Pay(t)]))',
        'read through a calculated default':
            '\$sum = \$bill.total\n'
            r'root = Out(1, Action([@Order(), @Pay($sum)]))',
        'read through a calculated default the plan clears':
            '\$sum = \$bill.total\n'
            r'root = Out(1, Action([@Order(), @Set($sum, 0), @Pay($sum)]))',
        'read through a Query argument':
            r'q = Query("echo", {v: $bill.total}, {v: 0})'
            '\n'
            r'root = Out(1, Action([@Order(), @Pay(q.v)]))',
        'looped over around the control':
            r'root = Out(@Each($bill.items, "i", Out(i.id, Action([@Order(), @Pay(i.amount)]))))',
        'looped over inside the action':
            r'root = Out(1, Action(@Each($bill.items, "i", @Pay(i.amount))))',
        'read through a \$variable the plan clears':
            '${fill}b = Out(2, Action([@Order(), @Set(\$t, 0), @Pay(\$t)]))',
      };
      programs.forEach((name, program) {
        test(name, () async {
          final host = _Host(failures: 9);
          final tools = [
            OpenUiTool(name: 'echo', call: (args) async => {'v': args['v']}),
          ];
          final s = host.open(program, records: records, tools: tools);
          await pumpEventQueue();
          final filled = program.startsWith(fill);
          final orders = program.contains('@Order') ? 1 : 0;
          final index = filled
              ? 2
              : name == 'looped over around the control'
              ? 1
              : 0;
          if (filled) await _tap(s, index: 1, node: 'a');
          await _tap(s, index: index);
          final first = host.named('Pay').single;
          expect(first.params, {'amount': 424242});
          expect(_status(s, index: index).phase, ActionPhase.failed);
          expect(jsonEncode(s.state), isNot(contains('424242')));

          await _tap(s, index: index);
          expect(host.named('Order'), hasLength(orders));
          expect(host.named('Pay').last.params, first.params);
          expect(host.named('Pay').last.idempotencyKey, first.idempotencyKey);

          if (filled || name.endsWith('the plan clears')) return;
          final restored = host.open(
            program,
            state: _saved(s),
            records: records,
            tools: tools,
          );
          await pumpEventQueue();
          expect(_status(restored, index: index).phase, ActionPhase.failed);
          await _tap(restored, index: index);
          expect(host.named('Order'), hasLength(orders));
          expect(host.named('Pay').last.params, first.params);
          expect(host.named('Pay').last.idempotencyKey, first.idempotencyKey);
          expect(jsonEncode(restored.state), isNot(contains('424242')));
        });
      });
    });

    for (final again in [true, false]) {
      test(
        'of a restored session does not copy a value that an earlier '
        'session read from a record (given the record again: $again)',
        () async {
          final host = _Host(failures: 9);
          const program =
              r'$t = 0'
              '\n'
              'root = Out([a, b])\n'
              r'a = Out(1, Action([@Set($t, $bill.total)]))'
              '\n'
              r'b = Out(2, Action([@Order(), @Set($t, 0), @Pay($t)]))';
          final records = [
            BoundRecord('bill', {'total': 424242}),
          ];
          final before = host.open(program, records: records);
          await _tap(before, index: 1, node: 'a');
          final s = host.open(
            program,
            records: again ? records : const [],
            state: _saved(before),
          );
          await _tap(s, index: 2);
          expect(host.named('Pay').single.params, {'amount': 424242});
          expect(s.state[r'$t'], 0);
          expect(jsonEncode(s.state), isNot(contains('424242')));
        },
      );
    }

    for (final (name, program) in [
      (
        'a binding',
        r'root = Out(1, Action([@Order(), @Set($t, 0), @Pay($t)]), $t = $bill.total + $value)',
      ),
      (
        'a binding in a loop over a record',
        r'root = Out(@Each($bill.items, "i", Out(1, Action([@Order(), @Set($t, 0), @Pay($t)]), $t = i.amount + $value)))',
      ),
    ]) {
      test('has no value that $name read from a record', () async {
        final host = _Host(failures: 9);
        final s = host.open(
          '\$t = 0\n$program',
          records: [
            BoundRecord('bill', {
              'total': 424242,
              'items': [
                {'amount': 424242},
              ],
            }),
          ],
        );
        final index = name.contains('loop') ? 1 : 0;
        s.field('field', _element(s, index).props['field']).set(0);
        expect(s.state[r'$t'], 424242);
        await _tap(s, index: index);
        expect(host.named('Pay').single.params, {'amount': 424242});
        expect(jsonEncode(s.state), isNot(contains('424242')));
      });
    }

    test('of a step that reads a record and the clock gives a new write after '
        'a restore', () async {
      var now = DateTime.utc(2026, 12, 23, 10);
      final host = _Host(failures: 9);
      const program =
          r'root = Out(1, Action([@Order(), @Pay($bill.total, @Now())]))';
      final records = [
        BoundRecord('bill', {'total': 5}),
      ];
      final s = host.open(program, records: records, clock: () => now);
      await _tap(s);
      now = now.add(const Duration(minutes: 3));
      s.update('$program\n', streaming: false);
      await _tap(s);
      final [first, second] = host.named('Pay').toList();
      expect(second.params, first.params);
      expect(second.idempotencyKey, first.idempotencyKey);

      final restored = host.open(
        program,
        state: _saved(s),
        records: records,
        clock: () => now,
      );
      final status = _status(restored);
      expect(status.phase, ActionPhase.idle);
      await _tap(restored);
      final last = host.named('Pay').last;
      expect(host.named('Order'), hasLength(1));
      expect(last.params['at'], isNot(first.params['at']));
      expect(last.idempotencyKey, status.idempotencyKey);
      expect(last.idempotencyKey, isNot(first.idempotencyKey));
    });

    test('cannot give a param read from a record another value', () async {
      final host = _Host(failures: 9);
      const program = r'root = Out(1, Action([@Pay($bill.total)]))';
      final records = [
        BoundRecord('bill', {'total': 100}),
      ];
      final before = host.open(program, records: records);
      await _tap(before);
      final forged = _saved(before);
      final retries = (forged['__openui_actions']! as Map)['__retries'] as Map;
      (retries.values.single as Map)['params'] = {'amount': 1};
      final s = host.open(program, records: records, state: forged);
      await _tap(s);
      expect(host.calls.last.params, {'amount': 100});
    });

    test('cannot give a bound-only param another value', () async {
      final host = _Host();
      const program = r'root = Out(1, Action([@PayBound($bill.total)]))';
      final records = [
        BoundRecord('bill', {'total': 100}),
      ];
      final before = host.open(program, records: records);
      expect(before.issues, isEmpty);
      await _tap(before);
      final json = jsonEncode(before.state);
      expect(json, isNot(contains('"amount"')), reason: 'not in the state');
      final forged = _saved(before);
      final retries = (forged['__openui_actions']! as Map)['__retries'] as Map;
      (retries.values.single as Map)
        ..['params'] = {'amount': 1}
        ..['before'] = {
          r'$bill': {'total': 1},
        };
      final s = host.open(program, records: records, state: forged);
      await _tap(s);
      expect(host.calls.last.params, {'amount': 100});
    });
  });
}
