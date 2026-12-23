import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/pump.dart';

const _long =
    'Repeated strikes of up to four times the body weight stress the knee, so '
    'run on soft ground and take short steps.';

void main() {
  for (final (name, row) in [
    ('Carousel', 'Carousel([a, b], 240)'),
    ('Grid', 'Grid([a, b], 2, 0)'),
    ('Row', 'Row([a, b], 2, "stretch")'),
  ]) {
    testWidgets('a card in a $name makes room when its text grows', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpProgram(tester, '''
root = Col([Button("More", @Set(\$more, true)), $row])
\$more = false
a = Card([Text(\$more ? "$_long" : "Short")])
b = Card([Text("Other")])''');
      await tester.pumpAndSettle();
      double height(String text) => tester
          .getSize(
            find.ancestor(
              of: find.text(text),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Container && widget.decoration is BoxDecoration,
              ),
            ),
          )
          .height;
      final short = height('Other');

      await tester.tap(find.text('More'));
      // An overflow is an exception, which fails the test.
      await tester.pumpAndSettle();
      expect(height(_long), greaterThan(short + 20));
      expect(height('Other'), height(_long));
    });
  }

  testWidgets('a field in a Carousel keeps its focus when a card grows', (
    tester,
  ) async {
    final pumped = await pumpProgram(
      tester,
      'root = Carousel([a, b])\n'
      'a = Card([Input("", "Name")])\n'
      'b = Card([Text("Short")])',
    );
    await tester.enterText(find.byType(TextField), 'Ana');
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    pumped.session.update(
      'root = Carousel([a, b])\n'
      'a = Card([Input("", "Name")])\n'
      'b = Card([Text("$_long")])',
      streaming: true,
    );
    await tester.pumpAndSettle();
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(field),
    );
    expect(field.widget.focusNode.hasFocus, isTrue);
    expect(field.widget.controller.text, 'Ana');
  });
}
