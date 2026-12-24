import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/src/runtime/host_actions.dart'
    show actionBaseKey, actionStateKey;
import 'package:test/test.dart';

final class _Out implements ComponentSpec {
  const _Out();
  @override
  String get typeName => 'Out';
  @override
  String get description => '';
  @override
  Map<String, Schema> get props => {
    'value': S.any(),
    'action': actionSchema.optional(),
  };
}

/// A session, and everything that its steps did, in order.
final class _Host {
  _Host(
    String program, {
    Set<String>? allowed = const {},
    Map<String, Object?> state = const {},
    Object? rows,
    this.fail = false,
    bool resolves = false,
  }) {
    final library = OpenUiLibrary(
      root: const _Out(),
      components: const [_Out()],
      actions: [
        ActionSpec('Copy', description: '', params: const {}),
        for (final name in ['Pay', 'Book'])
          ActionSpec(
            name,
            description: '',
            params: const {},
            handler: (invocation) async {
              did.add(name);
              return fail
                  ? const ActionFailure('No connection')
                  : const ActionSuccess();
            },
          ),
      ],
    );
    session = OpenUiSession(
      library,
      policy: ValidationPolicy(allowedActions: allowed),
      initialState: state,
      tools: [
        OpenUiTool(
          name: 'rows',
          description: '',
          inputSchema: const {'type': 'object'},
          call: (_) async => rows,
        ),
        OpenUiTool(
          name: 'save',
          description: '',
          inputSchema: const {'type': 'object'},
          call: (_) async {
            did.add('save');
            return {'ok': true};
          },
        ),
      ],
      onError: reported.add,
      onStateUpdate: (state) => saved = state,
      resolveAction: !resolves
          ? null
          : (invocation) async {
              did.add('resolve ${invocation.name}');
              return const ActionSuccess();
            },
    )..update(program, streaming: false);
    addTearDown(session.dispose);
  }

  late final OpenUiSession session;
  final did = <String>[];
  final reported = <List<OpenUiError>>[];
  Map<String, Object?>? saved;
  bool fail;

  OpenUiAction? get action => session.root!.props.action('action');

  Future<void> click() => session.run(
    action,
    label: 'Go',
    nodeId: 'button',
    emit: (event) => did.add(event.type),
  );

  List<String> get errors => [
    for (final error in session.errors)
      if (error.message.endsWith(' is not allowed')) error.message,
  ];
}

void main() {
  group('a step that the policy does not allow', () {
    for (final (name, action, step, effect) in [
      (
        'ToAssistant',
        '@ToAssistant("Hi")',
        'ToAssistant',
        'continue_conversation',
      ),
      ('OpenUrl', '@OpenUrl("https://example.com")', 'OpenUrl', 'open_url'),
      ('Run', '@Run(saving)', 'Run', 'save'),
      ('a library action', '@Copy()', 'Copy', 'Copy'),
      ('a handled action', '@Pay()', 'Pay', 'Pay'),
      (
        'an action object',
        '{type: "open_url", url: "https://example.com"}',
        'OpenUrl',
        'open_url',
      ),
      (
        'an action object without a type',
        '{url: "https://example.com"}',
        'ToAssistant',
        'continue_conversation',
      ),
      (
        'a plan of action objects',
        '{steps: [{type: "open_url", url: "https://example.com"}]}',
        'OpenUrl',
        'open_url',
      ),
      ('an action object of another type', '{type: "hotel"}', 'hotel', 'hotel'),
      ('no action at all', 'null', 'ToAssistant', 'continue_conversation'),
    ]) {
      final program = 'root = Out(1, $action)\nsaving = Mutation("save", {})';

      test('sends nothing and is reported: $name', () async {
        final host = _Host(program);
        await host.click();
        expect(host.did, isEmpty);
        expect(host.errors, ['Action @$step is not allowed']);
        expect(host.reported.last.map((error) => (error.code, error.source)), [
          (OpenUiErrorCode.runtimeError, OpenUiErrorSource.runtime),
        ]);
        // A second click is refused as well, and is not reported again.
        final reports = host.reported.length;
        await host.click();
        expect(host.did, isEmpty);
        expect(host.errors, hasLength(1));
        expect(host.reported, hasLength(reports));
      });

      test('runs when it is allowed, or without a list: $name', () async {
        for (final allowed in [
          {step},
          null,
        ]) {
          final host = _Host(program, allowed: allowed);
          await host.click();
          expect(host.did, [effect], reason: '$allowed');
          expect(host.errors, isEmpty);
        }
      });
    }

    for (final (step, action) in [
      ('Set', r'@Set($n, 2)'),
      ('Reset', r'@Reset($n)'),
    ]) {
      test('changes no variable: $step', () async {
        final program = 'root = Out(\$n, $action)\n\$n = 1';
        final host = _Host(program, state: {r'$n': 5});
        await host.click();
        expect(host.session.root!.props['value'], 5);
        expect(host.errors, ['Action @$step is not allowed']);
        final allowed = _Host(program, state: {r'$n': 5}, allowed: {step});
        await allowed.click();
        expect(allowed.session.root!.props['value'], isNot(5));
      });
    }

    test('stops the rest of its plan, not what ran before it', () async {
      final host = _Host(
        'root = Out(\$n, Action([@Copy(), @OpenUrl("https://example.com"), '
        '@Set(\$n, 2), @Pay()]))\n\$n = 1',
        allowed: {'Copy', 'Set', 'Pay'},
      );
      await host.click();
      expect(host.did, ['Copy']);
      expect(host.session.root!.props['value'], 1);
      expect(
        host.session.actionStatus(host.action, nodeId: 'button')!.phase,
        ActionPhase.failed,
      );
      expect(
        host.session.actionStatus(host.action, nodeId: 'button')!.message,
        'Action @OpenUrl is not allowed',
      );
    });
  });

  group('steps that validate cannot see', () {
    test('from a Query are refused', () async {
      for (final action in ['q.go', '{steps: q.steps}', 'Action(q.steps)']) {
        final host = _Host(
          'root = Out(1, $action)\nq = Query("rows", {}, {})',
          rows: {
            'go': {'type': 'open_url', 'url': 'https://example.com'},
            'steps': [
              {'type': 'open_url', 'url': 'https://example.com'},
            ],
          },
          allowed: {'ToAssistant'},
        );
        await pumpEventQueue();
        await host.click();
        expect(host.did, isEmpty, reason: action);
        expect(host.errors, ['Action @OpenUrl is not allowed'], reason: action);
      }
    });

    test('from saved state are refused', () async {
      final host = _Host(
        'root = Out(1, \$go)\n\$go = null',
        state: {
          r'$go': {
            'steps': [
              {'type': 'open_url', 'url': 'https://example.com'},
            ],
          },
        },
        allowed: {'ToAssistant'},
      );
      await host.click();
      expect(host.did, isEmpty);
      expect(host.errors, ['Action @OpenUrl is not allowed']);
    });
  });

  group('a plan that stopped', () {
    const program = 'root = Out(1, Action([@Pay(), @Book()]))';

    test('is refused again at the step that is not allowed', () async {
      final host = _Host(program, allowed: {'Pay'});
      await host.click();
      expect(host.did, ['Pay']);
      await host.click();
      // Pay went through, so it does not run twice.
      expect(host.did, ['Pay']);
      expect(host.errors, ['Action @Book is not allowed']);
    });

    test('goes on after a restore only as far as is allowed now', () async {
      final before = _Host(program, allowed: null, fail: true);
      await before.click();
      expect(before.did, ['Pay']);
      final state =
          jsonDecode(jsonEncode(before.saved)) as Map<String, Object?>;

      final refused = _Host(program, allowed: {'Book'}, state: state);
      await refused.click();
      expect(refused.did, isEmpty);
      expect(refused.errors, ['Action @Pay is not allowed']);

      final allowed = _Host(program, allowed: {'Pay', 'Book'}, state: state);
      await allowed.click();
      expect(allowed.did, ['Pay', 'Book']);
    });

    test('and was saved by an older version is refused too', () async {
      final before = _Host(program, allowed: null, fail: true);
      await before.click();
      final state =
          jsonDecode(jsonEncode(before.saved)) as Map<String, Object?>;
      // Versions up to 3.1 saved no retries.
      (state[actionStateKey]! as Map).remove('__retries');
      final host = _Host(program, allowed: {'Book'}, state: state);
      await host.click();
      expect(host.did, isEmpty);
      expect(host.errors, ['Action @Pay is not allowed']);
    });

    test('in the middle of a step is not asked about when that step is not '
        'allowed', () async {
      final state = {
        actionStateKey: {
          for (final (name, saved) in [
            ('Pay', {'name': 'Pay'}),
            ('Book', <String, Object?>{}),
          ])
            actionBaseKey('', name, const {}): {
              'phase': 'pending',
              'attempt': 1,
              'params': <String, Object?>{},
              ...saved,
            },
        },
      };
      const one = 'root = Out(1, @Pay())';
      final host = _Host(one, state: state, resolves: true);
      await pumpEventQueue();
      expect(host.did, isEmpty);
      expect(host.session.actionStatus(host.action)!.phase, ActionPhase.failed);
      final allowed = _Host(
        one,
        state: state,
        resolves: true,
        allowed: {'Pay'},
      );
      await pumpEventQueue();
      expect(allowed.did, ['resolve Pay']);
    });
  });

  group('the error of a refused step', () {
    test(
      'stays while the same answer streams and goes with a new one',
      () async {
        final host = _Host('root = Out(1, null)');
        host.session.update('root = Out(2, null)', streaming: true);
        await host.click();
        host.session.update('root = Out(2, null)\n', streaming: true);
        host.session.update('root = Out(2, null)\n', streaming: false);
        expect(host.errors, ['Action @ToAssistant is not allowed']);
        host.session.update('root = Out(3, null)', streaming: false);
        expect(host.errors, isEmpty);
      },
    );
  });
}
