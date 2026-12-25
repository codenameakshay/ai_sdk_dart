import 'dart:io';

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/own_component.dart';

/// "Add a component of your own" in the README.
void main() {
  test('the README shows this component', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    final folder = '${root}packages/open_intelligent_ui';
    final app = File(
      '$folder/test/support/own_component.dart',
    ).readAsStringSync();
    final page = plain(File('$folder/README.md').readAsStringSync());
    final spec = app.indexOf('/// The model reads this');
    final widget = app.indexOf('final builders');
    expect(page, contains(plain('${app.substring(spec, widget)}```')));
    expect(page, contains(plain('${app.substring(widget)}```')));
  });

  testWidgets('the model learns the component, and the chat draws it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold(
            controller: controller,
            agent: answers.agent,
            chatMessageBuilder: answers.buildMessage,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'A hotel?');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Send message'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(
      model.streamCalls.single.prompt.system,
      contains('Stars(count: number, label?: string) — A rating of 0 to 5'),
    );
    expect(find.text('★★★★☆ Old Town Inn'), findsOneWidget);
    expect(find.text('★★★★★ '), findsOneWidget, reason: 'in a Row in a Card');
    expect(find.text('Good night'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
