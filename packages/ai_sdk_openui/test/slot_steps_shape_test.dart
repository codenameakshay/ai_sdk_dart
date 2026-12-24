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

/// A page with one control, whose param `value` has [schema].
final class _Page {
  _Page(Schema schema, String value) {
    library = OpenUiLibrary(
      root: _Spec('Col', {'children': S.list(S.any())}),
      components: [
        _Spec('Col', {'children': S.list(S.any())}),
        _Spec('Card', {'label': S.string()}),
        _Spec('Control', {'value': schema}),
      ],
      actions: [
        ActionSpec(
          'Pay',
          description: '',
          params: const {},
          handler: (_) async {
            did.add('Pay');
            return const ActionSuccess();
          },
        ),
      ],
    );
    final program = 'root = Col([Control($value)])\n\$n = 1';
    issues = [
      for (final issue in library.validate(program).issues) issue.message,
    ];
    session = OpenUiSession(library)..update(program, streaming: false);
    addTearDown(session.dispose);
  }

  late final OpenUiLibrary library;
  late final OpenUiSession session;
  late final List<String> issues;
  final did = <String>[];

  Props get props => session.root!.props.elements('children').single.props;

  List<String> get refused => [for (final e in session.errors) e.message];

  /// Runs the action that [read] finds in the param.
  Future<void> click(Object? Function(Object? value) read) => session.run(
    read(props['value']) as OpenUiAction?,
    label: 'Go',
    emit: (event) => did.add(event.type),
  );

  Future<void> clickParam() => session.run(
    props.action('value'),
    label: 'Go',
    emit: (event) => did.add(event.type),
  );
}

const _refused = 'Action @Pay is not allowed in this control, which takes @Set';

Object? _field(Object? value, String name) => (value! as Map)[name];
Object? _first(Object? value) => (value! as List).first;

void main() {
  final item = S.object({'action': Steps.set});

  group('a slot inside a param takes only its steps', () {
    for (final (name, schema, write, read)
        in <
          (String, Schema, String Function(String), Object? Function(Object?))
        >[
          (
            'in a record',
            S.record(S.string(), Steps.set),
            (step) => '{a: $step}',
            (v) => _field(v, 'a'),
          ),
          (
            'in a record of lists',
            S.record(S.string(), S.list(item)),
            (step) => '{a: [{action: $step}]}',
            (v) => _field(_first(_field(v, 'a')), 'action'),
          ),
          (
            'in an object or a string',
            S.union([item, S.string()]),
            (step) => '{action: $step}',
            (v) => _field(v, 'action'),
          ),
          (
            'in one of two objects',
            S.list(
              S.union([
                item,
                S.object({'divider': S.boolean()}),
              ]),
            ),
            (step) => '[{action: $step}]',
            (v) => _field(_first(v), 'action'),
          ),
          (
            'in an object or a component',
            S.union([item, S.ref('Card')]),
            (step) => '{action: $step}',
            (v) => _field(v, 'action'),
          ),
          (
            'in a list that @Each puts in a list',
            S.list(Steps.set),
            (step) => '[@Each([1], "i", $step)]',
            (v) => _first(_first(v)),
          ),
          (
            'in a list or null',
            S.list(S.list(Steps.set).nullable()).nullable(),
            (step) => '[[$step]]',
            (v) => _first(_first(v)),
          ),
        ]) {
      test(name, () async {
        final page = _Page(schema, write('@Pay()'));
        await page.click(read);
        expect(page.did, isEmpty);
        expect(page.refused, [_refused]);
        final listed = _Page(schema, write(r'@Set($n, 2)'));
        await listed.click(read);
        expect(listed.session.state[r'$n'], 2);
        expect(listed.refused, isEmpty);
      });
    }

    test('of each object that has it, when a union has more', () async {
      final schema = S.union([
        S.object({'action': Steps.set}),
        S.object({'action': Steps.reset, 'more': S.boolean()}),
      ]);
      final page = _Page(schema, '{action: @Pay()}');
      await page.click((v) => _field(v, 'action'));
      expect(page.did, isEmpty);
      expect(page.refused, [
        'Action @Pay is not allowed in this control, which takes @Set, @Reset',
      ]);
    });
  });

  group('a param that can hold any step keeps taking it', () {
    for (final (name, schema) in [
      ('any value', S.union([item, S.any()])),
      (
        'an object with any action',
        S.union([
          item,
          S.object({'action': actionSchema}),
        ]),
      ),
      (
        'an object with any field',
        S.union([item, S.record(S.string(), S.any())]),
      ),
      ('a record of anything', S.record(S.string(), S.any())),
    ]) {
      test(name, () async {
        final page = _Page(schema, '{action: @Pay()}');
        await page.click((v) => _field(v, 'action'));
        expect(page.did, ['Pay']);
        expect(page.refused, isEmpty);
      });
    }
  });

  group('a slot that lists an action the library does not have', () {
    final schema = S.union([Steps.set, S.actionRef('Refund', const {})]);
    const refused =
        'Action @Pay is not allowed in this control, which takes @Set, @Refund';

    test('reports another step that is written out', () {
      final page = _Page(schema, '@Pay()');
      expect(page.issues, [contains('@Pay')]);
    });

    test('does not run another step that is computed', () async {
      final page = _Page(schema, 'true && @Pay()');
      expect(page.issues, isEmpty);
      await page.clickParam();
      expect(page.did, isEmpty);
      expect(page.refused, [refused]);
    });

    test('runs a step that it lists', () async {
      for (final value in [r'@Set($n, 2)', r'true && @Set($n, 2)']) {
        final page = _Page(schema, value);
        expect(page.issues, isEmpty);
        await page.clickParam();
        expect(page.session.state[r'$n'], 2);
        expect(page.refused, isEmpty);
      }
    });
  });

  group('an action object goes to the host under the type of its slot', () {
    for (final (name, schema, value) in [
      ('a built-in step', Steps.set, '{type: "set", target: "n"}'),
      (
        'a type of the app',
        S.union([
          S.object({'type': S.literal('reset')}),
          S.object({'type': S.literal('navigate'), 'params': S.any()}),
        ]),
        '{type: "reset"}',
      ),
    ]) {
      test(name, () async {
        final page = _Page(schema, value);
        expect(page.issues, isEmpty);
        await page.clickParam();
        expect(page.did, [value.contains('reset') ? 'reset' : 'set']);
        expect(page.refused, isEmpty);
        expect(page.session.state[r'$n'], 1);
      });
    }

    test('and not under another one', () async {
      final page = _Page(Steps.set, 'true && {type: "reset"}');
      await page.clickParam();
      expect(page.did, isEmpty);
      expect(page.refused, [
        'Action @reset is not allowed in this control, which takes @Set',
      ]);
    });
  });
}
