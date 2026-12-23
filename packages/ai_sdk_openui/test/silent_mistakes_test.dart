import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:ai_sdk_openui/src/lang/parser.dart';
import 'package:test/test.dart';

/// The codes that `validate` gives [program], and what `parse` says.
List<String> _codes(
  String program, {
  Set<String> bound = const {},
  OpenUiLibrary? library,
}) {
  final report = (library ?? intelligentUi).validate(program, bound: bound);
  expect(report.issues.where((issue) => !issue.isWarning), isEmpty);
  return [for (final issue in report.issues) issue.code];
}

void main() {
  group(r'a $name that is never declared while name is a statement', () {
    test('is a warning that names both', () {
      const program =
          'root = Col([label])\n'
          'total = 2 + 3\n'
          r'label = Text("Total " + $total + total)';
      final report = intelligentUi.validate(program);
      expect(report.ok, isTrue);
      expect(report.issues.single.toJson(), {
        'code': 'undeclared-state',
        'severity': 'warning',
        'message':
            r'$total is never declared, so it is empty. '
            r'The statement "total" is read without the $',
        'statementId': 'label',
      });
      final parsed = intelligentUi.parse(program);
      expect(parsed.errors, isEmpty);
      expect(parsed.warnings.single, contains(r'$total'));
      expect(parsed.isClean, isFalse);
    });

    test('is reported once, also in a prop that no control writes', () {
      expect(
        _codes(
          'root = Col([Text(name), Title(\$name), Caption(\$name)])\n'
          'name = "Ada"',
        ),
        ['undeclared-state'],
      );
    });

    final fine = <String, String>{
      'a declared one': 'root = Col([Text(\$a), Text(a)])\n\$a = 1\na = 2',
      'one without a statement of that name': r'root = Text("Hi " + $a)',
      'one that a control writes':
          'root = Col([Input(\$a, "Name"), Text(\$a), Text(a)])\na = 2',
      'one that @Set writes':
          'root = Col([Button("Go", @Set(\$a, 1)), Text(\$a), Text(a)])\na = 2',
      'one that @Reset takes':
          'root = Col([Button("Go", @Reset(\$a)), Text(\$a), Text(a)])\na = 2',
      r'the $value of a control':
          'root = Col([Text(value), Text("" + \$value)])\nvalue = 2',
    };
    for (final MapEntry(key: what, value: program) in fine.entries) {
      test('is not $what', () => expect(_codes(program), isEmpty));
    }

    test('is not a bound name', () {
      const program = 'root = Col([Text("" + \$a), Text("" + a)])\na = 2';
      expect(_codes(program, bound: {r'$a'}), isEmpty);
      expect(_codes(program), ['undeclared-state']);
    });

    test('is not one that an action of the app takes', () {
      final library = OpenUiLibrary(
        components: intelligentUi.components.values.toList(),
        functions: intelligentUi.functions,
        actions: [
          ...intelligentUi.actions,
          ActionSpec(
            'Scan',
            description: 'Scans into a variable.',
            params: {'into': S.string()},
          ),
        ],
        root: intelligentUi.components['Col']!,
      );
      expect(
        _codes(
          'root = Col([Button("Scan", @Scan(\$a)), Text(\$a), Text(a)])\na = 2',
          library: library,
        ),
        isEmpty,
      );
    });

    test('is not reported for a prop from a spec that does not say whether a '
        'component writes it', () {
      final spec = CompiledSchema.fromJsonSchema(intelligentUi.toJsonSchema());
      List<String> codes(String program) => [
        for (final warning in parseProgram(
          program,
          spec,
          rootName: 'Col',
        ).meta.warnings)
          warning.code,
      ];
      expect(codes('root = Col([Text(\$a), Text(a)])\na = 2'), isEmpty);
      expect(codes('root = Col([Text("" + \$a), Text(a)])\na = 2'), [
        'undeclared-state',
      ]);
    });
  });

  group('**', () {
    test('is a warning that names @Pow', () {
      const program = 'root = Text("" + sum)\nsum = 100 * (1 + 0.08)**30';
      final report = intelligentUi.validate(program);
      expect(report.ok, isTrue);
      expect(report.issues.single.toJson(), {
        'code': 'unknown-operator',
        'severity': 'warning',
        'message': '"**" is not an operator: use @Pow(base, exponent)',
        'statementId': 'sum',
      });
      expect(intelligentUi.parse(program).isClean, isFalse);
    });

    test('says to multiply where the library has no @Pow', () {
      final library = OpenUiLibrary(
        components: intelligentUi.components.values.toList(),
        root: intelligentUi.components['Col']!,
      );
      expect(library.parse('root = Text("" + 2 ** 3)').warnings, [
        '"**" is not an operator: multiply instead',
      ]);
    });

    test('is fine in a text, and one * is an operator', () {
      expect(_codes('root = Text("**bold** " + 2 * 3 + "2 ** 3")'), isEmpty);
    });
  });

  test("lang-core's result does not have these warnings", () {
    const program = 'root = Text("" + 2 ** 3 + \$a + a)\na = 1';
    final result = parseProgram(program, intelligentUi.compiled);
    expect(result.meta.warnings, hasLength(2));
    expect(result.meta.errors, isEmpty);
    expect((result.toJson()['meta']! as Map)['errors'], isEmpty);
  });

  test('a program that is still arriving has none', () {
    final parser = StreamParser(intelligentUi.compiled, rootName: 'Col');
    const program = 'root = Text("" + \$a + a)\na = 1\nb = 2';
    expect(parser.set(program).meta.warnings, isEmpty);
    expect(
      parser.set(program, complete: true).meta.warnings.single.code,
      'undeclared-state',
    );
  });
}
