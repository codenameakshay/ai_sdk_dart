import 'dart:io';

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/readme_chat.dart';

/// "Other languages" in the README, with the chat of the root README.
final app = MaterialApp(
  locale: const Locale('de'),
  supportedLocales: const [Locale('de')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  builder: (context, child) => AiSdkUiStringsScope(
    strings: const AiSdkUiStrings(
      messageHint: 'Nachricht …',
      sendMessage: 'Nachricht senden',
      approve: 'Erlauben',
      deny: 'Ablehnen',
      denied: 'Abgelehnt',
    ),
    child: child!,
  ),
  home: Scaffold(
    body: AiChatScaffold.conversation(conversationController: chat),
  ),
);

void main() {
  test('the README shows this sample', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    final folder = '${root}packages/ai_sdk_flutter_ui';
    final code = File(
      '$folder/test/other_language_test.dart',
    ).readAsStringSync();
    final sample = code.substring(
      code.indexOf('final app'),
      code.indexOf('void main'),
    );
    expect(
      plain(File('$folder/README.md').readAsStringSync()),
      contains(plain('$sample```')),
    );
  });

  testWidgets('translates our texts and those of Flutter', (tester) async {
    await tester.pumpWidget(app);
    final context = tester.element(find.byType(ChatComposer));
    expect(MaterialLocalizations.of(context).copyButtonLabel, 'Kopieren');
    expect(find.text('Nachricht …'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'Ein Tisch');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Nachricht senden'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('Erlauben'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Ablehnen'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('Abgelehnt'), findsOneWidget);
  });
}
