import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show DatePickerDialog;

import '../support/pump.dart';

void main() {
  for (final (name, control) in [
    ('list of radio buttons', r'RadioGroup($a, ["Slow", "Fast"], "Pace")'),
    ('row of pills', r'RadioGroup($a, ["Slow", "Fast"], "Pace", "pills")'),
    ('set of cards', r'RadioGroup($a, ["Slow", "Fast"], "Pace", "cards")'),
    ('checkbox', r'Checkbox($on, "Pace")'),
    ('field', r'Input($a, "Pace")'),
    ('select', r'Select($a, ["Slow", "Fast"], "Pace")'),
    ('timer', 'Timer(10, "Pace")'),
  ]) {
    testWidgets('a screen reader hears the label of a $name once', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpProgram(tester, 'root = $control\n\$a = "Slow"\n\$on = true');
      final heard = <String>[];
      void visit(SemanticsNode node) {
        heard.addAll(node.getSemanticsData().label.split('\n'));
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.text('Pace')));
      expect(heard.where((label) => label == 'Pace'), hasLength(1));
      expect(find.text('Pace'), findsOneWidget);
      handle.dispose();
    });
  }

  testWidgets('a checkbox still has its state and can be tapped by a screen '
      'reader', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpProgram(tester, 'root = Checkbox(\$on, "Pace")\n\$on = false');
    final box = find.bySemanticsLabel('Pace');
    expect(
      tester.getSemantics(box),
      isSemantics(label: 'Pace', hasCheckedState: true, isChecked: false),
    );
    tester.semantics.tap(find.semantics.byLabel('Pace'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(box),
      isSemantics(label: 'Pace', hasCheckedState: true, isChecked: true),
    );
    handle.dispose();
  });

  testWidgets('a screen reader hears an IconButton label once, not again as '
      'a tooltip', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpProgram(
      tester,
      'root = IconButton("plus", @ToAssistant("a"), "Pace")',
    );
    final data = tester
        .getSemantics(find.bySemanticsLabel('Pace'))
        .getSemanticsData();
    expect(data.label, 'Pace');
    expect(data.tooltip, isEmpty);
    expect(findTooltip('Pace'), findsOneWidget);
    handle.dispose();
  });

  for (final (program, label) in [
    ('DatePicker("2026-03-10", "Due")', 'Due'),
    ('DatePicker("2026-03-10")', 'Date'),
  ]) {
    testWidgets(
      'a screen reader hears the date of a $label picker once and can '
      'open it',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpProgram(tester, 'root = $program');
        expect(
          tester.getSemantics(find.bySemanticsLabel(label)),
          isSemantics(
            label: label,
            value: '2026-03-10',
            isButton: true,
            isFocusable: true,
            hasTapAction: true,
          ),
        );
        tester.semantics.tap(find.semantics.byLabel(label));
        await tester.pumpAndSettle();
        expect(find.byType(DatePickerDialog), findsOneWidget);
        handle.dispose();
      },
    );
  }
}
