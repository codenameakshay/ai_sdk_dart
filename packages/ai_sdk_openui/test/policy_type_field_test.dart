import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

const _open = '{type: "open_url", url: "https://example.com"}';

/// What a control does with [program]'s button when nothing stops it.
Future<List<String>> _run(String program) async {
  final session = OpenUiSession(intelligentUi)
    ..update(program, streaming: false);
  addTearDown(session.dispose);
  final events = <ActionEvent>[];
  await session.run(
    session.root!.props
        .elements('children')
        .firstWhere((element) => element.typeName == 'Button')
        .props
        .action('action'),
    label: 'Go',
    emit: events.add,
  );
  return [for (final event in events) event.type];
}

List<String> _codes(String program, Set<String> allowed) => [
  for (final issue
      in intelligentUi
          .validate(program, policy: ValidationPolicy(allowedActions: allowed))
          .issues)
    if (!issue.isWarning) issue.code,
];

void main() {
  group('a program cannot hide the type of an action', () {
    for (final steps in [
      '[$_open]',
      '@Append([], $_open)',
      '@Prepend([], $_open)',
      '@Concat([], [$_open])',
      '@Filter([$_open], "type", "==", "open_url")',
      '@Sort([$_open], "type")',
      '@Reverse([$_open])',
      '@Unique([$_open])',
      '@Take([$_open], 1)',
      '@Flatten([[$_open]])',
      '@Each([$_open], "x", x)',
      '[@First([$_open])]',
      '[@Last([$_open])]',
      '[@Find([$_open], "type", "open_url")]',
      '[@Default(null, $_open)]',
      'null || [$_open]',
      'true && [$_open]',
      'true ? [$_open] : []',
      '[{type: "open_" + "url", url: "https://example.com"}]',
      '[{type: "open" + "\\u005f" + "url", url: "https://example.com"}]',
      '[{type: @Join(["open", "url"], "_"), url: "https://example.com"}]',
      '[{type: @Replace("open-url", "-", "_"), url: "https://example.com"}]',
      '[{type: @Lower("OPEN_URL"), url: "https://example.com"}]',
      '[{type: @Slice("xopen_url", 1), url: "https://example.com"}]',
      '@Update([{id: 1, url: "https://example.com"}], "id", 1, "type", "open_url")',
      '@Update([{id: 1, url: "https://example.com"}], "id", 1, "ty" + "pe", "open" + "_url")',
    ]) {
      for (final action in ['{steps: $steps}', 'Action($steps)']) {
        test(action, () async {
          final program = 'root = Col([Button("Go", $action)])';
          expect(await _run(program), [ActionEvent.openUrl]);
          expect(_codes(program, {'ToAssistant'}), ['action-not-allowed']);
          expect(_codes(program, {'OpenUrl', 'ToAssistant'}), isEmpty);
        });
      }
    }

    for (final (name, program) in [
      (
        'in a list as the type',
        'root = Col([Button("Go", {type: ["open_url"], url: "https://example.com"})])',
      ),
      (
        'from a variable',
        'root = Col([Button("Go", {type: \$t, url: "https://example.com"})])\n'
            '\$t = "open_url"',
      ),
      (
        'from the name of a statement',
        'root = Col([open_url, Button("Go", {type: open_url.statementId, url: "https://example.com"})])\n'
            'open_url = Text("Hi")',
      ),
      (
        'from the props of an element',
        'root = Col([Button("Go", {type: a.props.type, url: "https://example.com"}), a])\n'
            '\$x = ""\na = Input(\$x, "Name", "open_url")',
      ),
      (
        'from the context of an allowed action',
        'root = Col([Button("Go", @ToAssistant("Hi", $_open).steps[0].context)])',
      ),
      (
        'letter by letter from an allowed action',
        'root = Col([Button("Go", {type: "open" + @ToAssistant("Hi").steps[0].type[8] + "url", url: "https://example.com"})])',
      ),
      (
        'with a computed key',
        'root = Col([Button("Go", {type: "open" + @ToAssistant("Hi")["st" + "eps"][0].type[8] + "url", url: "https://example.com"})])',
      ),
      (
        'with a computed field of a function',
        'root = Col([Button("Go", {type: "open" + @Join([@ToAssistant("Hi")], "", "st" + "eps.0.type")[8] + "url", url: "https://example.com"})])',
      ),
      (
        'from the defaults of a Query',
        'root = Col([Button("Go", q.action)])\nq = Query("q", {}, {action: $_open})',
      ),
      (
        'with a field in single quotes',
        'root = Col([Button("Go", {type: "open" + @Join([@ToAssistant("Hi")], "", \'st\\eps.0.type\')[8] + "url", url: "https://example.com"})])',
      ),
      (
        'from the result of a Query',
        'root = Col([Button("Go", {type: "open" + @Join([q], "")[9] + "url", url: "https://example.com"})])\n'
            'q = Query("rows", {}, {})',
      ),
      (
        'with a computed name for the field',
        'root = Col([Button("Go", {steps: @Update([{id: 1, url: "https://example.com"}], "id", 1, \$on ? "kind" : "type", "open_url")})])\n\$on = false',
      ),
      (
        'from the props of an element, with a key in single quotes',
        'root = Col([Button("Go", {steps: @Update([c[\'pr\\ops\']], "x", "year", "url", "https://example.com")}), c])\n'
            '\$kind = "bar"\nc = Chart(\$kind, [], "year")',
      ),
    ]) {
      test(name, () {
        expect(
          _codes(program, {'ToAssistant'}).toSet(),
          contains('action-not-allowed'),
        );
      });
    }

    // Each of these got the underscore of a name without one in its text.
    for (final (name, type) in [
      (
        'a key in single quotes',
        '"open" + @ToAssistant("Hi")[\'st\\eps\'][0].type[8] + "url"',
      ),
      (
        'the JSON of an action',
        '"open" + @Slice(@Join([@ToAssistant("Hi")], ""), 27, 28) + "url"',
      ),
      ('the JSON of a binding', '"open" + @Join([\$x = 1], "")[2] + "url"'),
      ('one result of a ternary', '\$x ? "hotel" : "open_url"'),
    ]) {
      test('a computed type is refused: $name', () async {
        final program =
            'root = Col([Button("Go", {type: $type, url: "https://example.com"})])';
        expect(await _run(program), [ActionEvent.openUrl]);
        expect(_codes(program, {'ToAssistant'}), ['action-not-allowed']);
        expect(_codes(program, const {}), contains('action-not-allowed'));
        expect(_codes(program, {'OpenUrl', 'ToAssistant'}), isEmpty);
      });
    }

    test('ToAssistant is refused in the same way', () {
      const program =
          'root = Col([Button("Go", '
          '{steps: @Append([], {type: "continue_conversation", message: "Hi"})})])';
      expect(_codes(program, {'OpenUrl'}), ['action-not-allowed']);
      expect(_codes(program, {'ToAssistant'}), isEmpty);
    });
  });

  group('ordinary data with a type of its own is fine', () {
    for (final program in [
      'root = Col(@Each(rows, "r", Text(r.type)))\n'
          'rows = [{type: "hotel"}, {type: "food"}, {type: 3}, {type: null}]',
      'root = Text({type: \$on ? "hotel" : "food"}.type)\n\$on = true',
      // A component with a type of its own, which the user picks. No object
      // has this type: the program does not read the props of an element.
      'root = Col([Select(\$kind, ["bar", "line"], "Chart"), '
          'Chart(\$kind, q.rows, "year"), '
          'Button("Ask", @ToAssistant("More about " + \$kind))])\n'
          '\$kind = "bar"\nq = Query("sales_by_year", {}, {rows: []})',
      'root = Col([Input(\$n, "Value", \$text ? "text" : "number")])\n'
          '\$n = ""\n\$text = true',
      'root = Col([Button("Done", @Set(\$rows, @Update(\$rows, "id", 1, "done", true)))])\n'
          '\$rows = [{id: 1, type: "to_do"}]',
      // What a tool gets is not on the page.
      'root = Text(@Count(q.rows) + "")\n\$kind = "hotel"\n'
          'q = Query("find_places", {type: \$kind}, {rows: []})',
    ]) {
      test(program.split('\n').first, () {
        expect(_codes(program, {'ToAssistant', 'Set'}), isEmpty);
      });
    }
  });

  group('a computed type is refused, also in ordinary data', () {
    for (final program in [
      'root = Col([Select(\$filter, ["hotel", "food"], "Show"), '
          'Text(@Count([{type: \$filter}]) + "")])\n\$filter = "hotel"',
      'root = Col(@Each(rows, "r", Text({type: r.kind, name: r.name}.type)))\n'
          'rows = [{kind: "hotel", name: "Sun"}]',
      // The type of a component, in a program with the word for its props.
      'root = Col([Chart(\$kind, [], "year"), Text("The props of a film")])\n'
          '\$kind = "bar"',
      // The type of a component, in a program that reads a computed field.
      'root = Col([Chart(\$kind, rows, "year"), Text(rows[\$i].year)])\n'
          '\$kind = "bar"\n\$i = 0\nrows = [{year: "2026"}]',
    ]) {
      test(program.split('\n').first, () {
        expect(_codes(program, {'ToAssistant', 'Set'}), ['action-not-allowed']);
        expect(_codes(program, {'ToAssistant', 'OpenUrl'}), isEmpty);
      });
    }
  });

  test('the issue names the statement and the object', () {
    final issues = intelligentUi
        .validate(
          'root = Col([Button("Go", {steps: rows})])\n'
          'rows = [{type: "x"}, $_open, {type: \$t}]\n\$t = "a"',
          policy: const ValidationPolicy(allowedActions: {'ToAssistant'}),
        )
        .issues;
    expect(issues.map((issue) => issue.message), [
      'Action @OpenUrl is not allowed',
      'A computed "type" can be an action that is not allowed: @OpenUrl',
    ]);
    expect(issues.map((issue) => issue.component), everyElement('Button'));
  });

  test('without an allow list nothing is reported', () {
    final report = intelligentUi.validate(
      'root = Col([Button("Go", {type: "open_" + "url", url: "x"})])',
    );
    expect(report.issues, isEmpty);
  });
}
