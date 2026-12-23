import 'package:ai_sdk_dart/ai_sdk_dart.dart'
    show ModelMessage, ModelMessageRole;
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDatePicker;
import 'package:flutter/foundation.dart';
// An app that has not moved to material_ui yet.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as old;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import 'support/material_ui_wrapper.dart';

/// Shows [child] in an app on the old library that wraps only this page, in
/// German. The dialogs and menus of the page open above the wrapper.
Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  old.MaterialApp(
    home: MaterialUiWrapper(
      child: Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: const Locale('de'),
          child: old.Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  ),
);

Future<void> _pumpAnswer(WidgetTester tester, String program) async {
  final session = OpenUiSession(intelligentUi)
    ..update(program, streaming: false);
  addTearDown(session.dispose);
  await _pump(
    tester,
    OpenUiView(session: session, builders: intelligentUiBuilders),
  );
  await tester.pump();
}

/// Answers in a page that has a wrapper of its own.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('the date picker opens in the language of the page', (
    tester,
  ) async {
    await _pumpAnswer(tester, r'''
root = Card([DatePicker($due, "Due"), Text($due)])
$due = "2030-05-17"''');
    await tester.tap(find.text('17.5.2030'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Mai 2030'), findsOneWidget);
    // Its text menu would open above the wrapper too.
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.tap(find.text('20'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('2030-05-20'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('so does the one of iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await _pumpAnswer(tester, 'root = DatePicker("2030-05-17", "Due")');
    await tester.tap(find.text('17.5.2030'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    expect(find.text('Mai'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a select opens and picks', (tester) async {
    await _pumpAnswer(tester, r'''
root = Card([Select($pick, [{value: "a", label: "Alpha"}, {value: "b", label: "Beta"}], "Pick"), Text($pick)])
$pick = "a"''');
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Beta').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('the filter of a map opens, also when the map is expanded', (
    tester,
  ) async {
    await _pumpAnswer(
      tester,
      'root = Map([MapMarker("A place", 10, 20, "Food"), MapMarker("B place", 11, 21, "Views")])',
    );
    Future<void> filter() async {
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Views').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    }

    await filter();
    await tester.tap(find.text('Expand'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await filter();
  });

  testWidgets('a date picker in a chat opens', (tester) async {
    final controller = ChatController(
      initialMessages: const [
        ModelMessage(
          role: ModelMessageRole.assistant,
          content: 'root = Card([DatePicker("2030-05-17", "Due")])',
        ),
      ],
    );
    final chat = OpenUiChat(controller: controller, send: (_) async {});
    addTearDown(() {
      chat.dispose();
      controller.dispose();
    });
    await _pump(
      tester,
      SizedBox(
        height: 400,
        child: ChatMessageList(
          controller: controller,
          chatMessageBuilder: chat.buildMessage,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('17.5.2030'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Mai 2030'), findsOneWidget);
  });
}
