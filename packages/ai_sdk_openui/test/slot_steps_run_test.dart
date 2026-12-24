import 'dart:convert';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:test/test.dart';

final class _Spec implements ComponentSpec {
  const _Spec(this.typeName, this.props);
  @override
  final String typeName;
  @override
  final Map<String, Schema> props;
  @override
  String get description => '';
}

/// A page whose controls take only some steps, and what its steps did.
final class _Page {
  _Page(
    String program, {
    Map<String, Object?> state = const {},
    Object? rows,
    bool fail = false,
    ValidationPolicy policy = const ValidationPolicy(),
  }) {
    ActionSpec handled(String name) => ActionSpec(
      name,
      description: '',
      params: const {},
      handler: (_) async {
        did.add(name);
        return fail ? const ActionFailure('Offline') : const ActionSuccess();
      },
    );
    final book = handled('Book');
    library = OpenUiLibrary(
      root: _Spec('Col', {'children': S.list(S.any())}),
      components: [
        _Spec('Col', {'children': S.list(S.any())}),
        // Takes @ToAssistant and @Set.
        _Spec('Chip', {
          'label': S.string(),
          'action': S.union([Steps.toAssistant, Steps.set]).optional(),
        }),
        _Spec('Booking', {'action': book.ref}),
        _Spec('Any', {'action': actionSchema.optional()}),
        _Spec('Menu', {
          'items': S.list(
            S.object({'label': S.string(), 'action': Steps.set.optional()}),
          ),
        }),
      ],
      actions: [
        book,
        handled('Pay'),
        ActionSpec('Copy', description: '', params: const {}),
      ],
    );
    session = OpenUiSession(
      library,
      policy: policy,
      initialState: state,
      tools: [OpenUiTool(name: 'rows', call: (_) async => rows)],
      onStateUpdate: (state) => saved = state,
      onError: (errors) => reported = [for (final e in errors) e.message],
    )..update(program, streaming: false);
    addTearDown(session.dispose);
  }

  late final OpenUiLibrary library;
  late final OpenUiSession session;
  final did = <String>[];
  Map<String, Object?>? saved;
  List<String> reported = const [];

  OpenUiElement get control => session.root!.props.elements('children').last;

  Future<void> click([OpenUiAction? action]) => session.run(
    action ?? control.props.action('action'),
    label: 'Go',
    nodeId: 'control',
    emit: (event) => did.add(event.type),
  );
}

const _refused =
    'is not allowed in this control, which takes @ToAssistant, @Set';
const _url = '{type: "open_url", url: "https://example.com"}';

void main() {
  group('a step that the slot does not list does not run', () {
    for (final (value, step) in [
      (r'$step', 'Pay'),
      ('step', 'Pay'),
      ('[@Pay()][0]', 'Pay'),
      ('@First([@Pay()])', 'Pay'),
      ('true && @Pay()', 'Pay'),
      ('null || @Pay()', 'Pay'),
      ('Action(true && [@Pay()])', 'Pay'),
      ('Action(@Each([1], "i", @Pay()))', 'Pay'),
      ('[{go: @Copy()}][0].go', 'Copy'),
      ('Any(@Pay()).props.action', 'Pay'),
      ('true && @OpenUrl("https://example.com")', 'OpenUrl'),
      (_url, 'OpenUrl'),
      ('{steps: [$_url]}', 'OpenUrl'),
      ('Action([$_url])', 'OpenUrl'),
      ('{type: "hotel"}', 'hotel'),
    ]) {
      test(value, () async {
        final page = _Page(
          'root = Col([Chip("x", $value)])\n\$step = @Pay()\nstep = [@Pay()][0]',
        );
        await page.click();
        expect(page.did, isEmpty);
        expect(page.reported.where((m) => m == 'Action @$step $_refused'), [
          'Action @$step $_refused',
        ]);
        final free = _Page(
          'root = Col([Any($value)])\n\$step = @Pay()\nstep = [@Pay()][0]',
        );
        await free.click();
        expect(free.did, hasLength(1), reason: 'in a slot that takes any step');
        expect(free.reported, isEmpty);
      });
    }

    test('nor one from a Query or saved state', () async {
      const url = {'type': 'open_url', 'url': 'https://example.com'};
      for (final page in [
        _Page(
          'root = Col([Chip("x", q.go)])\nq = Query("rows", {}, {})',
          rows: {'go': url},
        ),
        _Page(
          'root = Col([Chip("x", \$go)])\n\$go = null',
          state: {
            r'$go': {
              'steps': [url],
            },
          },
        ),
      ]) {
        await pumpEventQueue();
        await page.click();
        expect(page.did, isEmpty);
        expect(page.reported, ['Action @OpenUrl $_refused']);
      }
    });

    test('and an object without a type is @ToAssistant', () async {
      final page = _Page('root = Col([Booking(true && {context: 1})])');
      await page.click();
      expect(page.did, isEmpty);
      expect(page.reported, [
        'Action @ToAssistant is not allowed in this control, which takes @Book',
      ]);
    });
  });

  group('a step that the slot lists keeps working', () {
    for (final (name, chip) in [
      ('from a row', 'Chip(r.label, r.action)'),
      ('after a condition', 'Chip(r.label, r.on && r.action)'),
      ('in a plan from a list', 'Chip(r.label, Action(r.on && [r.action]))'),
      ('in a plan of a row', 'Chip(r.label, Action(r.steps))'),
      ('as data', 'Chip(r.label, r.data)'),
    ]) {
      test(name, () async {
        final page = _Page(
          'root = Col(@Each(rows, "r", $chip))\n'
          'rows = [{label: "x", on: true, action: @ToAssistant("Hi"), '
          'steps: [@ToAssistant("Hi")], data: {type: "continue_conversation"}}]',
        );
        expect(
          page.library
              .validate('root = Col([Chip("x", \$a)])\n\$a = null')
              .issues,
          isEmpty,
        );
        await page.click();
        expect(page.did, ['continue_conversation']);
        expect(page.reported, isEmpty);
      });
    }

    test('up to the first one that it does not list', () async {
      final page = _Page(
        'root = Col([Chip(\$n + "", Action(true && [@Set(\$n, 2), '
        '@ToAssistant("Hi"), @Pay(), @Set(\$n, 3)]))])\n\$n = 1',
      );
      await page.click();
      expect(page.did, ['continue_conversation']);
      expect(page.control.props['label'], '2');
      expect(page.reported, ['Action @Pay $_refused']);
      expect(
        page.session
            .actionStatus(
              page.control.props.action('action'),
              nodeId: 'control',
            )!
            .phase,
        ActionPhase.failed,
      );
    });

    test('and also needs the policy', () async {
      final page = _Page(
        'root = Col([Chip("x", true && @ToAssistant("Hi"))])',
        policy: const ValidationPolicy(allowedActions: {'Set'}),
      );
      await page.click();
      expect(page.did, isEmpty);
      expect(page.reported, ['Action @ToAssistant is not allowed']);
    });
  });

  test('a slot in the items of a param is checked too', () async {
    final page = _Page(
      'root = Col([Menu([{label: "a", action: @Copy()}, '
      '{label: "b", action: @Set(\$n, 2)}])])\n\$n = 1',
    );
    final items = page.control.props.list('items').cast<Map<String, Object?>>();
    await page.click(items[0]['action']! as OpenUiAction);
    expect(page.did, isEmpty);
    expect(page.reported, [
      'Action @Copy is not allowed in this control, which takes @Set',
    ]);
    await page.click(items[1]['action']! as OpenUiAction);
    expect(page.session.state[r'$n'], 2);
  });

  test(
    'a restored plan does not go on in a slot that does not list its step',
    () async {
      final before = _Page('root = Col([Any(Action([@Pay()]))])', fail: true);
      await before.click();
      expect(before.did, ['Pay']);
      final state =
          jsonDecode(jsonEncode(before.saved)) as Map<String, Object?>;
      final page = _Page(
        'root = Col([Chip("x", true && Action([@Pay()]))])',
        state: state,
      );
      await page.click();
      expect(page.did, isEmpty);
      expect(page.reported, ['Action @Pay $_refused']);
    },
  );

  test('an empty slot has no action, and an empty plan does nothing', () async {
    for (final value in ['null', r'$none', 'false && @Pay()', '"x"']) {
      final page = _Page('root = Col([Chip("x", $value)])\n\$none = null');
      expect(page.control.props.action('action'), isNull, reason: value);
    }
    final page = _Page('root = Col([Chip("x", Action(true && []))])');
    expect(page.control.props.action('action')!.isEmpty, isTrue);
    await page.click();
    expect(page.did, isEmpty);
    expect(page.reported, isEmpty);
  });
}
