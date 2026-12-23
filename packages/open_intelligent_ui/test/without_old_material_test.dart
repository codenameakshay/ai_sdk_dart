import 'package:ai_sdk_dart/ai_sdk_dart.dart'
    show ModelMessage, ModelMessageRole, ToolLoopAgent;
import 'package:ai_sdk_dart/test.dart' show MockLanguageModelV4;
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart'
    show AiChatScaffold, ChatController;
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_intelligent_ui/chat.dart' show OpenUiChat;
import 'package:open_intelligent_ui/open_intelligent_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart'
    hide OpenUiChat;

/// Shows [child] in an app without the theme, localizations and Material of
/// package:flutter/material.dart, as an app that uses material_ui is to our
/// widgets.
Future<void> _pump(WidgetTester tester, Widget child, {Color? text}) =>
    tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF00695C),
        onGenerateRoute: (_) => PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => DefaultTextStyle(
            style: TextStyle(color: text ?? const Color(0xFF000000)),
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );

Future<void> _pumpAnswer(
  WidgetTester tester,
  String program, {
  Color? text,
}) async {
  final session = OpenUiSession(intelligentUi);
  addTearDown(session.dispose);
  session.update(program, streaming: false);
  await _pump(
    tester,
    OpenUiView(session: session, builders: intelligentUiBuilders),
    text: text,
  );
  await tester.pump();
}

/// Opens the text menu as the platform does, and expects it to show.
Future<void> _openMenu(WidgetTester tester, Finder text) async {
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    // On the first letter: a press on empty space selects nothing.
    await tester.longPressAt(tester.getTopLeft(text) + const Offset(6, 6));
  } else {
    final mouse = await tester.startGesture(
      tester.getCenter(text),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.up();
  }
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
}

/// Answers and what surrounds them, in an app without the old Material library.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('an input takes text and opens its menu', (tester) async {
    await _pumpAnswer(tester, r'root = Card([Input("", "Name")])');
    await tester.enterText(find.byType(TextField), 'Asha');
    await _openMenu(tester, find.byType(EditableText));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.all());

  testWidgets('code opens its menu', (tester) async {
    await _pumpAnswer(tester, r'root = Card([Code("abc", "dart")])');
    await _openMenu(tester, find.byType(EditableText));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a slider can be dragged', (tester) async {
    await _pumpAnswer(
      tester,
      r'root = Card([Slider(40, 0, 100, 5, "Budget")])',
    );
    await tester.drag(find.byType(Slider), const Offset(200, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('40'), findsNothing);
  });

  testWidgets('a select opens and picks', (tester) async {
    await _pumpAnswer(
      tester,
      r'''
$pick = "a"
root = Card([Select($pick, [{value: "a", label: "Alpha"}, {value: "b", label: "Beta"}], "Pick"), Text($pick)])''',
    );
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('b'), findsOneWidget);
  });

  // The typing mode is left out: Flutter opens the menu of its text field in
  // the overlay of the app, where nothing can add the localizations.
  testWidgets('the date picker picks from the calendar', (tester) async {
    await _pumpAnswer(tester, r'''
$due = "2030-05-17"
root = Card([DatePicker($due, "Due"), Text($due)])''');
    await tester.tap(find.text('05/17/2030'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.tap(find.text('20'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2030-05-20'), findsOneWidget);
  });

  // The chat adds the localizations before the answer does, so the answer
  // finds them. The overlay of the app still has none.
  testWidgets('the date picker of an answer in a chat offers no typing', (
    tester,
  ) async {
    final controller = ChatController(
      initialMessages: const [
        ModelMessage(
          role: ModelMessageRole.assistant,
          content:
              r'root = Card([DatePicker($due, "Due"), Text($due)])'
              '\n'
              r'$due = "2030-05-17"',
        ),
      ],
    );
    final agent = ToolLoopAgent(model: MockLanguageModelV4());
    final chat = OpenUiChat(controller: controller, agent: agent);
    addTearDown(() {
      chat.dispose();
      controller.dispose();
    });
    await _pump(
      tester,
      SizedBox(
        height: 500,
        child: AiChatScaffold(
          controller: controller,
          agent: agent,
          chatMessageBuilder: chat.buildMessage,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('05/17/2030'));
    await tester.pumpAndSettle();
    if (find.byIcon(Icons.edit_outlined).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(EditableText).last);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.tap(find.text('20'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2030-05-20'), findsOneWidget);
  });

  testWidgets('the date picker of iOS opens and closes', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await _pumpAnswer(
      tester,
      r'root = Card([DatePicker("2030-05-17", "Due")])',
    );
    await tester.tap(find.text('05/17/2030'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(CupertinoDatePicker), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'the iOS date picker works when the app has MaterialLocalizations only',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final session = OpenUiSession(intelligentUi);
      addTearDown(session.dispose);
      session.update(
        r'root = Card([DatePicker("2030-05-17", "Due")])',
        streaming: false,
      );
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF00695C),
          localizationsDelegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => SingleChildScrollView(
              child: OpenUiView(
                session: session,
                builders: intelligentUiBuilders,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('05/17/2030'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CupertinoDatePicker), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('the date picker of a Material app still takes typed dates', (
    tester,
  ) async {
    final session = OpenUiSession(intelligentUi);
    addTearDown(session.dispose);
    session.update(
      r'root = Card([DatePicker("2030-05-17", "Due")])',
      streaming: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OpenUiView(session: session, builders: intelligentUiBuilders),
        ),
      ),
    );
    await tester.tap(find.text('05/17/2030'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });

  testWidgets('a map expands and collapses', (tester) async {
    await _pumpAnswer(
      tester,
      r'root = Card([Map([MapMarker("A place", 10, 20)])])',
    );
    await tester.tap(find.text('Expand'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Collapse'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Expand'), findsOneWidget);
  });

  testWidgets('text on the page is light in a dark app', (tester) async {
    await _pumpAnswer(
      tester,
      r'root = Col([Text("On the page")])',
      text: const Color(0xFFFFFFFF),
    );
    final view = tester.element(find.text('On the page'));
    expect(OpenUiTheme.of(view).brightness, Brightness.dark);
  });

  testWidgets('a markdown answer opens a dark menu in a dark app', (
    tester,
  ) async {
    final answers = OpenUiAnswers(library: intelligentUi);
    addTearDown(answers.dispose);
    answers.update('m1', 'Plain markdown prose', streaming: false);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF00695C),
        textStyle: const TextStyle(
          color: Color(0xD0FF0000),
          decorationColor: Color(0xFFFFFF00),
        ),
        onGenerateRoute: (_) => PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => DefaultTextStyle(
            style: const TextStyle(color: Color(0xFFFFFFFF)),
            child: SingleChildScrollView(
              child: OpenUiAnswerView(answers: answers, id: 'm1'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _openMenu(tester, find.text('Plain markdown prose'));
    final menu = tester.element(find.byType(AdaptiveTextSelectionToolbar));
    expect(Theme.of(menu).brightness, Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the buttons of a preview are light in a dark app', (
    tester,
  ) async {
    final session = OpenUiSession(intelligentUi);
    addTearDown(session.dispose);
    session.update('root = Card([Text("Hi")])', streaming: false);
    await _pump(
      tester,
      OpenUiPreview(
        view: OpenUiView(session: session, builders: intelligentUiBuilders),
      ),
      text: const Color(0xFFFFFFFF),
    );
    final button = tester.element(find.byType(TextButton).first);
    expect(Theme.of(button).brightness, Brightness.dark);
    await tester.tap(find.byType(TextButton).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a user turn unfolds its form values', (tester) async {
    await _pump(
      tester,
      const OpenUiUserMessage(
        text:
            ']]>openui:content\nBook it\n]]>openui:context\n'
            '["User clicked: Book it",'
            '{"trip":{"city":{"value":"Lisbon","componentType":"Input"}}}]',
      ),
    );
    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('city: Lisbon'), findsOneWidget);
  });
}
