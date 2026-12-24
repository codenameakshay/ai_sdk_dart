import 'dart:io';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

/// Verifies `doc/validation.md` against `validateProgram` and `OpenUiSession`.
void main() {
  final docPath = File('doc/validation.md').existsSync()
      ? 'doc/validation.md'
      : 'packages/ai_sdk_openui/doc/validation.md';

  test('doc/validation.md describes marker-line checks for all policies '
      'and __openui_actions', () {
    // Prove the real behavior: a content marker inside a string triggers
    // non-action limits even without allowedActions.
    const hiddenLimit =
        'root = Text("\n]]>openui:content\nroot = Col([Col([Text(\'hi\')])])\n#")';
    final limitReport = intelligentUi.validate(
      hiddenLimit,
      policy: const ValidationPolicy(maxNodes: 2),
    );
    expect(limitReport.ok, isFalse);
    expect(
      limitReport.issues.where((i) => !i.isWarning).map((i) => i.code),
      contains('too-many-nodes'),
    );

    // Prove the real behavior: pending __openui_actions in context JSON are
    // checked against allowedActions.
    const hiddenAction =
        'root = Col([Text("Hi")])\n'
        ']]>openui:context\n'
        '[{"__openui_actions": {"id1": '
        '{"phase": "pending", "attempt": 1, "name": "Pay", "params": {}}}}]';
    final actionReport = intelligentUi.validate(
      hiddenAction,
      policy: const ValidationPolicy(allowedActions: {'ToAssistant'}),
    );
    expect(actionReport.ok, isFalse);
    expect(
      actionReport.issues.map((i) => (i.code, i.statementId, i.path)),
      contains(('action-not-allowed', 'context', '/0/__openui_actions/id1')),
    );

    final doc = File(docPath).readAsStringSync();
    expect(
      doc,
      isNot(contains('So with `allowedActions`, a text that contains `]]>`')),
    );
    expect(
      doc,
      isNot(
        contains(
          '`stats`, and every issue with another code, are those of the whole text.',
        ),
      ),
    );
    expect(doc, contains('__openui_actions'));
  });

  test('CHANGELOG.md states the full scope of marker-line validation and '
      'the Query refresh limit', () {
    // OpenUiSession splits every input text on ]]>openui: lines, not only
    // stored messages.
    const freshModelOutput =
        'root = Text("\n]]>openui:content\nroot = Col([Text(\'hidden\')])\n#")';
    final session = OpenUiSession(intelligentUi)
      ..update(freshModelOutput, streaming: false);
    addTearDown(session.dispose);
    expect(session.root?.typeName, 'Col');

    final changelogPath = File('CHANGELOG.md').existsSync()
        ? 'CHANGELOG.md'
        : 'packages/ai_sdk_openui/CHANGELOG.md';
    final section400 = File(
      changelogPath,
    ).readAsStringSync().split('\n## 3.3.1').first;
    expect(
      section400,
      isNot(contains('if you check stored messages with `validate`')),
    );
    expect(section400, contains('validateProgram'));
    expect(section400, contains('openui validate'));
    expect(section400, isNot(contains('over 24 days is now none')));
  });
}
