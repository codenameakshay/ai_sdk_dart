import 'dart:io';

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' as old_cupertino;
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as old;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import 'support/material_ui_wrapper.dart';

/// Texts of the old library for every language, so that the app can have one
/// that the default texts do not support.
class _OldTexts<T> extends LocalizationsDelegate<T> {
  const _OldTexts(this.texts);

  final T texts;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<T> load(Locale locale) => SynchronousFuture(texts);

  @override
  bool shouldReload(_OldTexts<T> old) => false;
}

const _primary = Color(0xFF00695C);
const _surface = Color(0xFFFFF8E1);

/// The wrapper of docs/material-ui.md, in an app on the old library.
Widget _app(String language, Widget child) => old.MaterialApp(
  locale: Locale(language),
  supportedLocales: [Locale(language)],
  localizationsDelegates: const [
    _OldTexts<old.MaterialLocalizations>(old.DefaultMaterialLocalizations()),
    _OldTexts<old_cupertino.CupertinoLocalizations>(
      old_cupertino.DefaultCupertinoLocalizations(),
    ),
  ],
  theme: old.ThemeData(
    fontFamily: 'Inter',
    colorScheme: const old.ColorScheme.light(
      primary: _primary,
      surface: _surface,
    ),
  ),
  builder: (_, child) => MaterialUiWrapper(child: child!),
  home: old.Scaffold(body: child),
);

void main() {
  test('the guide shows this wrapper', () {
    final docs = Directory('docs').existsSync() ? 'docs' : '../../docs';
    final package = Directory('packages').existsSync()
        ? 'packages/open_intelligent_ui'
        : '.';
    expect(
      File('$docs/material-ui.md').readAsStringSync(),
      contains(
        File(
          '$package/test/support/material_ui_wrapper.dart',
        ).readAsStringSync(),
      ),
    );
  });

  for (final (language, direction, selectAll, copy) in [
    ('en', TextDirection.ltr, 'Select all', 'Copy'),
    ('de', TextDirection.ltr, 'Alle auswählen', 'Kopieren'),
    ('ar', TextDirection.rtl, 'اختيار الكل', 'نسخ'),
  ]) {
    testWidgets('a chat has the colors, font and language of the app in '
        '$language', (tester) async {
      await tester.pumpWidget(_app(language, ChatComposer(onSend: (_) {})));
      final field = find.byType(TextField);
      final context = tester.element(field);
      expect(Theme.of(context).colorScheme.primary, _primary);
      expect(Theme.of(context).colorScheme.surface, _surface);
      expect(Theme.of(context).textTheme.bodyMedium!.fontFamily, 'Inter');
      expect(Directionality.of(context), direction);

      await tester.enterText(field, 'Hello');
      await tester.longPress(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(find.text(selectAll), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a date can be typed in $language', (tester) async {
      final session = OpenUiSession(intelligentUi);
      addTearDown(session.dispose);
      session.update(r'''
$due = "2030-05-17"
root = Card([DatePicker($due, "Due"), Text($due)])''', streaming: false);
      await tester.pumpWidget(
        _app(
          language,
          OpenUiView(session: session, builders: intelligentUiBuilders),
        ),
      );
      final view = tester.element(find.byType(DefaultTextStyle).last);
      final texts = MaterialLocalizations.of(view);
      String date(int day) => texts.formatCompactDate(DateTime(2030, 5, day));

      await tester.tap(find.text(date(17)));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), date(20));
      await tester.longPress(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(find.text(copy), findsOneWidget);
      await tester.tap(find.text(texts.okButtonLabel));
      await tester.pumpAndSettle();
      expect(find.text('2030-05-20'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
