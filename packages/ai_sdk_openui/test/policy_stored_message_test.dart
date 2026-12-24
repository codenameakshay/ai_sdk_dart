import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

const _policy = ValidationPolicy(allowedActions: {'ToAssistant'});

/// What the button of [text] does in a client that has no policy.
Future<List<String>> _run(String text) async {
  final answers = OpenUiAnswers(library: intelligentUi);
  addTearDown(answers.dispose);
  final session = answers.update('1', text, streaming: false);
  final events = <ActionEvent>[];
  await session.run(
    session.root!.props.elements('children').single.props.action('action'),
    label: 'Go',
    emit: events.add,
  );
  return [for (final event in events) event.type];
}

List<(String, String?, String?)> _issues(
  String text, [
  ValidationPolicy policy = _policy,
]) => [
  for (final issue in intelligentUi.validate(text, policy: policy).issues)
    if (!issue.isWarning) (issue.code, issue.statementId, issue.path),
];

void main() {
  group('a text with marker lines is checked as the client reads it', () {
    for (final (name, text) in [
      (
        'a statement after the context marker does not replace one',
        'root = Col([Button("Go", @OpenUrl("https://example.com"))])\n'
            ']]>openui:context\n'
            'root = Col([Button("Go")])',
      ),
      (
        'a content marker in a string starts the program',
        'root = Col([Text("\n'
            ']]>openui:content\n'
            "root = Col([Button('Go', @OpenUrl('https://example.com'))])\n"
            '#")])',
      ),
      (
        'only the last content section is the program',
        'root = Col([Button("Go", go)])\n'
            ']]>openui:content\n'
            'root = Col([Button("Go", go)])\n'
            'go = @OpenUrl("https://example.com")\n'
            ']]>openui:context\n'
            'go = null',
      ),
    ]) {
      test(name, () async {
        expect(await _run(text), [ActionEvent.openUrl]);
        expect(_issues(text).map((issue) => issue.$1), ['action-not-allowed']);
        expect(_issues(text, const ValidationPolicy()), isEmpty);
      });
    }

    test('the saved state of its context is checked as data', () async {
      const text =
          'root = Col([Button("Go", \$go)])\n\$go = null\n'
          ']]>openui:context\n'
          '[{"\$go": {"type": "open_url", "url": "https://example.com"}}]';
      expect(await _run(text), [ActionEvent.openUrl]);
      expect(_issues(text), [('action-not-allowed', 'context', r'/0/$go')]);
      expect(_issues(text, const ValidationPolicy()), isEmpty);
    });

    test('an issue of both readings is reported once', () {
      const text =
          ']]>openui:content\n'
          'root = Col([Button("Go", @OpenUrl("https://example.com"))])\n'
          ']]>openui:context\n'
          '[{"\$n": 2}]';
      expect(_issues(text), [
        ('action-not-allowed', 'root', '/children/0/action'),
      ]);
    });

    test('a stored message with ordinary state passes', () {
      const text =
          ']]>openui:content?name=Trip\n'
          'root = Col([Text(\$n + ""), Button("Ask", @ToAssistant("More"))])\n'
          '\$n = 1\n'
          ']]>openui:context\n'
          '[{"\$n": 2, "\$place": {"type": "hotel"}}]\n'
          ']]>openui:end';
      final report = intelligentUi.validate(text, policy: _policy);
      expect(report.issues, isEmpty);
      expect(report.ok, isTrue);
      expect(
        report.toJson(),
        intelligentUi.validate(text).toJson(),
        reason: 'the stats are those of the whole text',
      );
    });

    test(
      'a fake fence in context does not bypass non-action policy limits',
      () {
        const text =
            'root = Col([Col([Col([Text("AAAAAAAAAAAAAAAAAAAA"), '
            'UnknownComp()])])])\n'
            ']]>openui:context\n'
            '```\n'
            'root = Text("ok")\n'
            '```';
        const policy = ValidationPolicy(
          maxNodes: 2,
          maxDepth: 2,
          maxStringLength: 10,
          unknownComponents: UnknownComponentPolicy.fail,
        );
        final report = intelligentUi.validate(text, policy: policy);
        expect(report.ok, isFalse);
        expect(
          report.issues.where((i) => !i.isWarning).map((i) => i.code),
          containsAll([
            'unknown-component',
            'too-deep',
            'string-too-long',
            'too-many-nodes',
          ]),
        );
      },
    );

    test('a content marker in a string does not bypass policy limits', () {
      const text =
          'root = Text("\n'
          ']]>openui:content\n'
          "root = Col([Col([Text('hi')])])\n"
          '#")';
      const policy = ValidationPolicy(maxNodes: 2, maxDepth: 2);
      final report = intelligentUi.validate(text, policy: policy);
      expect(report.ok, isFalse);
      expect(
        report.issues.where((i) => !i.isWarning).map((i) => i.code),
        containsAll(['too-deep', 'too-many-nodes']),
      );
    });

    test('saved pending actions in context obey allowedActions', () async {
      const text =
          'root = Col([Text("Hi")])\n'
          ']]>openui:context\n'
          '[{"__openui_actions": {"deadbeef01234567": '
          '{"phase": "pending", "attempt": 1, "name": "Pay", "params": {}}}}]';
      final resolved = <String>[];
      final restored = messageState(parseMessage(text).context);
      final session = OpenUiSession(
        intelligentUi,
        initialState: restored,
        resolveAction: (invocation) async {
          resolved.add(invocation.name);
          return const ActionSuccess();
        },
      )..update(text, streaming: false);
      addTearDown(session.dispose);
      await pumpEventQueue();
      expect(resolved, ['Pay']);
      expect(_issues(text), [
        (
          'action-not-allowed',
          'context',
          '/0/__openui_actions/deadbeef01234567',
        ),
      ]);
      expect(
        _issues(text, const ValidationPolicy(allowedActions: {'Pay'})),
        isEmpty,
      );
    });
  });
}
