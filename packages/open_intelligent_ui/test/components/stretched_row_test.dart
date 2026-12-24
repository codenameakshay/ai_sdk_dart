import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import '../support/pump.dart';

const _long =
    'Repeated strikes of up to four times the body weight stress the knee, so '
    'run on soft ground and take short steps.';

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The height of the box that is drawn around [text].
double _boxHeight(WidgetTester tester, String text) => tester
    .getSize(
      find.ancestor(
        of: find.text(text),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration is BoxDecoration,
        ),
      ),
    )
    .height;

void main() {
  for (final (name, row) in [
    ('Carousel', 'Carousel([a, b], 240)'),
    ('Grid', 'Grid([a, b], 2, 0)'),
    ('Row', 'Row([a, b], 2, "stretch")'),
  ]) {
    testWidgets(
      'a card in a $name makes room when the user picks larger text',
      (tester) async {
        _phone(tester);
        await pumpProgram(tester, '''
root = Col([$row])
a = Card([Text("$_long")])
b = Card([Text("Other")])''');
        final before = _boxHeight(tester, 'Other');
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(_boxHeight(tester, _long), greaterThan(before + 20));
        expect(_boxHeight(tester, 'Other'), _boxHeight(tester, _long));
      },
    );

    testWidgets('a card in a $name makes room for the question of a button', (
      tester,
    ) async {
      _phone(tester);
      final events = <String>[];
      await pumpProgram(
        tester,
        '''
root = Col([$row])
a = Card([Button("Pay", @Pay())])
b = Card([Text("Other")])''',
        library: intelligentUi.extend(
          LibraryExtension(
            addActions: [
              ActionSpec(
                'Pay',
                description: 'Pays',
                params: {},
                confirm: 'Pay this order?',
                handler: (invocation) async {
                  events.add(invocation.name);
                  return const ActionSuccess();
                },
              ),
            ],
          ),
        ),
      );
      final before = _boxHeight(tester, 'Other');
      await tester.tap(find.text('Pay'));
      await tester.pumpAndSettle();
      expect(_boxHeight(tester, 'Other'), greaterThan(before + 20));
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(events, ['Pay']);
      expect(_boxHeight(tester, 'Other'), before);
    });

    testWidgets('a card in a $name makes room when its text grows', (
      tester,
    ) async {
      _phone(tester);
      await pumpProgram(tester, '''
root = Col([Button("More", @Set(\$more, true)), $row])
\$more = false
a = Card([Text(\$more ? "$_long" : "Short")])
b = Card([Text("Other")])''');
      await tester.pumpAndSettle();
      final short = _boxHeight(tester, 'Other');

      await tester.tap(find.text('More'));
      // An overflow is an exception, which fails the test.
      await tester.pumpAndSettle();
      expect(_boxHeight(tester, _long), greaterThan(short + 20));
      expect(_boxHeight(tester, 'Other'), _boxHeight(tester, _long));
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

  testWidgets('a Grid follows the font of its cards when it loads late', (
    tester,
  ) async {
    _phone(tester);
    await pumpProgram(
      tester,
      '''
root = Grid([a, b], 2, 0)
a = Card([Text("$_long")])
b = Card([Text("Other")])''',
      theme: OpenUiTheme.light.copyWith(fontFamily: 'Loads late'),
    );
    // The test font is much wider than this one.
    final before = _boxHeight(tester, 'Other');
    await tester.runAsync(() async {
      final here = (goldenFileComparator as LocalFileComparator).basedir;
      final file = File.fromUri(
        here.resolve('../../assets/fonts/InterVariable.ttf'),
      );
      final font = FontLoader('Loads late')
        ..addFont(file.readAsBytes().then(ByteData.sublistView));
      await font.load();
    });
    await tester.pumpAndSettle();
    expect(_boxHeight(tester, 'Other'), lessThan(before - 20));
  });

  testWidgets('the cards of a RadioGroup in a stretched Row keep their state '
      'when another part changes', (tester) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The Row measures the group at the full width, where it has two columns.
    final pumped = await pumpProgram(tester, '''
root = Row([RadioGroup(\$pace, ["Slow", "Fast", "Any"], "Pace", "cards"), Card([Text("$_long"), Text(\$other)])], 2, "stretch")
\$pace = "Fast"
\$other = "One"''');
    final cards = tester.stateList(find.byType(AnimatedContainer)).toList();
    expect(cards, hasLength(3));
    pumped.session.field(r'$other', null).set('Two');
    await tester.pumpAndSettle();
    expect(find.text('Two'), findsOneWidget);
    expect(tester.stateList(find.byType(AnimatedContainer)), cards);
  });
}
