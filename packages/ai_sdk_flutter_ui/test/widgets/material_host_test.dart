import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_flutter_ui/src/widgets/material_host.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoApp, CupertinoThemeData, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// An app that has not moved to material_ui yet.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as old;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// An app without the theme, localizations and Material of material_ui.
Widget _bareApp(
  Widget child, {
  Locale locale = const Locale('en'),
  List<LocalizationsDelegate<dynamic>> delegates = const [],
}) => WidgetsApp(
  color: const Color(0xFF00695C),
  locale: locale,
  supportedLocales: [locale],
  localizationsDelegates: [...delegates, DefaultWidgetsLocalizations.delegate],
  onGenerateRoute: (_) => PageRouteBuilder<void>(
    pageBuilder: (_, _, _) => DefaultTextStyle(
      style: const TextStyle(fontSize: 15, color: Color(0xFF123456)),
      child: Center(child: child),
    ),
  ),
);

/// An app that still uses package:flutter/material.dart.
Widget _oldApp(Widget child, {Brightness brightness = Brightness.light}) =>
    old.MaterialApp(
      theme: old.ThemeData(brightness: brightness),
      home: old.Scaffold(body: Center(child: child)),
    );

Widget _materialApp(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

const _call = LanguageModelV4ToolCallPart(
  toolCallId: 'call',
  toolName: 'weather',
  input: {'city': 'Pune'},
);

ModelMessage _assistant(List<LanguageModelV4ContentPart> parts) =>
    ModelMessage.parts(role: ModelMessageRole.assistant, parts: parts);

/// Opens the text menu as the platform does, and expects it to show.
Future<void> _openMenu(WidgetTester tester, Finder text) async {
  // On the first letter: next to the text, some versions of Flutter select
  // nothing and open no menu.
  final letter = tester.getTopLeft(text) + const Offset(6, 6);
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    await tester.longPressAt(letter);
  } else {
    final mouse = await tester.startGesture(
      letter,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.up();
  }
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
}

typedef _Use = Future<void> Function(WidgetTester tester);

/// Every widget family, with what a user does with it.
final Map<String, (Widget Function(), _Use)> _families = {
  'ChatComposer': (
    () => ChatComposer(onSend: (_) {}, onAttach: () {}),
    (tester) async {
      await tester.longPress(find.byIcon(Icons.add_rounded));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Attach file'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Hello');
      await _openMenu(tester, find.byType(EditableText));
    },
  ),
  'AssistantMessageView': (
    () => AssistantMessageView(
      message: _assistant(const [
        LanguageModelV4TextPart(text: 'Sunny today'),
        LanguageModelV4DocumentSourcePart(
          id: 'doc',
          mediaType: 'application/pdf',
          title: 'Report',
        ),
      ]),
    ),
    (tester) async {
      await _openMenu(tester, find.text('Sunny today'));
      await tester.longPress(find.text('Report'));
      await tester.pump(const Duration(seconds: 1));
    },
  ),
  'ChatMessageBubble': (
    () => const ChatMessageBubble(
      message: ModelMessage(role: ModelMessageRole.user, content: 'Weather?'),
    ),
    (tester) => _openMenu(tester, find.text('Weather?')),
  ),
  'StreamingTextView': (
    () => const StreamingTextView(text: 'Sunny', selectable: true),
    (tester) => _openMenu(tester, find.byType(EditableText)),
  ),
  'ReasoningView': (
    () => const ReasoningView(text: 'Because'),
    (tester) async {
      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();
      await _openMenu(tester, find.text('Because'));
    },
  ),
  'ToolCallCard': (
    () => const ToolCallCard(call: _call),
    (tester) => _openMenu(tester, find.textContaining('Pune')),
  ),
  'ToolApprovalCard': (
    () => ToolApprovalCard(
      request: const LanguageModelV4ToolApprovalRequestPart(
        approvalId: 'approval',
        toolCall: _call,
      ),
      showReasonField: true,
      onApprove: (_) {},
      onDeny: (_) {},
    ),
    (tester) async {
      await tester.enterText(find.byType(TextField), 'Fine');
      await _openMenu(tester, find.text('Fine'));
    },
  ),
  'SourceCitations': (
    () => SourceCitations(
      sources: const [
        LanguageModelV4SourcePart(
          id: 'source',
          url: 'https://example.com',
          title: 'Example',
        ),
      ],
      onTap: (_) {},
    ),
    (tester) => tester.tap(find.byType(ActionChip)),
  ),
  'PromptSuggestions': (
    () => PromptSuggestions(suggestions: const ['Hi'], onSelected: (_) {}),
    (tester) => tester.tap(find.text('Hi')),
  ),
  'ChatErrorView': (
    () => ChatErrorView(error: 'Offline', onRetry: () {}, onDismiss: () {}),
    (tester) => tester.tap(find.byType(TextButton)),
  ),
  'MessageActionsBar': (
    () => MessageActionsBar(onRegenerate: () {}),
    (tester) => tester.longPress(find.byType(IconButton)),
  ),
  'MessageAttachment': (
    () => MessageAttachment(
      file: const LanguageModelV4FilePart(
        data: DataContentBase64('AA=='),
        mediaType: 'application/pdf',
      ),
      onTap: () {},
    ),
    (tester) => tester.tap(find.byType(MessageAttachment)),
  ),
};

/// What of the menu a user sees: each widget and text, without identities.
List<String> _menu(WidgetTester tester) => [
  for (final element
      in find
          .descendant(
            of: find.byType(AdaptiveTextSelectionToolbar),
            matching: find.byWidgetPredicate((_) => true, skipOffstage: false),
          )
          .evaluate())
    switch (element.widget) {
      final Text text => 'Text ${text.data}',
      final widget => '${widget.runtimeType}',
    },
];

void main() {
  _families.forEach((name, family) {
    final (build, use) = family;

    testWidgets('$name works in an app without any Material library', (
      tester,
    ) async {
      await tester.pumpWidget(_bareApp(build()));
      await use(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      testWidgets('$name works in a ${brightness.name} app on the old Material '
          'library', (tester) async {
        await tester.pumpWidget(_oldApp(build(), brightness: brightness));
        final host = find.byType(MaterialHost).first;
        final inside = find.descendant(of: host, matching: find.byType(Theme));
        expect(tester.widget<Theme>(inside.first).data.brightness, brightness);
        await use(tester);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.all());
    }

    testWidgets('$name is unchanged in an app that uses material_ui', (
      tester,
    ) async {
      await tester.pumpWidget(_materialApp(build()));
      final hosts = find.byType(MaterialHost).evaluate();
      expect(hosts, isNotEmpty);
      for (final host in hosts) {
        host.visitChildren((child) {
          expect(child.widget, isNot(isA<Builder>()));
          expect(child.widget, isNot(isA<Localizations>()));
          expect(child.widget, isNot(isA<Theme>()));
        });
      }
      expect(
        find.descendant(
          of: find.byType(MaterialHost),
          matching: find.byType(Localizations),
        ),
        findsNothing,
      );
    });
  });

  testWidgets('a chat works in an app without any Material library', (
    tester,
  ) async {
    final chat = ChatController();
    addTearDown(chat.dispose);
    final agent = textAgent('Sunny today');
    await tester.pumpWidget(
      _bareApp(AiChatScaffold(controller: chat, agent: agent)),
    );
    await tester.runAsync(() async {
      await chat.sendMessage(agent: agent, text: 'Weather?');
      await pumpUntil(() => chat.status == ChatStatus.ready);
    });
    await tester.pump();
    expect(find.text('Sunny today'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // The magnifier is carried through InheritedThemes too, but has to stay a
  // direct child of the overlay.
  testWidgets('dragging a handle shows the magnifier', (tester) async {
    await tester.pumpWidget(_bareApp(ChatComposer(onSend: (_) {})));
    await tester.enterText(find.byType(TextField), 'Hello there');
    final press = await tester.startGesture(
      tester.getCenter(find.byType(EditableText)),
    );
    await tester.pump(const Duration(seconds: 1));
    await press.moveBy(const Offset(10, 0));
    await tester.pump();
    expect(find.byType(TextMagnifier), findsOneWidget);
    await press.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('MaterialHost', () {
    testWidgets(
      'keeps the text style, direction and localizations of the app',
      (tester) async {
        late BuildContext inside;
        await tester.pumpWidget(
          _bareApp(
            Directionality(
              textDirection: TextDirection.rtl,
              child: MaterialHost(
                builder: (context) {
                  inside = context;
                  return const SizedBox();
                },
              ),
            ),
            locale: const Locale('de'),
            delegates: const [_GreetingDelegate()],
          ),
        );
        await tester.pumpAndSettle();
        expect(DefaultTextStyle.of(inside).style.fontSize, 15);
        expect(Directionality.of(inside), TextDirection.rtl);
        expect(Localizations.localeOf(inside), const Locale('de'));
        expect(Localizations.of<_Greeting>(inside, _Greeting)!.text, 'Hallo');
        expect(MaterialLocalizations.of(inside).okButtonLabel, 'OK');
      },
    );

    testWidgets('follows a change of the app\'s language', (tester) async {
      Widget app(String language) => _bareApp(
        MaterialHost(
          builder: (context) =>
              Text(Localizations.of<_Greeting>(context, _Greeting)!.text),
        ),
        locale: Locale(language),
        delegates: const [_GreetingDelegate()],
      );
      await tester.pumpWidget(app('de'));
      await tester.pumpAndSettle();
      expect(find.text('Hallo'), findsOneWidget);
      await tester.pumpWidget(app('en'));
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsOneWidget);
    });

    testWidgets('an open dialog follows a change of the app\'s language', (
      tester,
    ) async {
      Widget greeting(BuildContext context) => Text(
        '${Localizations.of<_Greeting>(context, _Greeting)!.text} '
        '${Localizations.localeOf(context)} ${Directionality.of(context).name}',
      );
      Widget app(String language) => _bareApp(
        locale: Locale(language),
        delegates: const [_GreetingDelegate(), _DirectionDelegate()],
        MaterialHost(
          // A host in a host, as an answer in a chat.
          builder: (_) => MaterialHost(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(child: Builder(builder: greeting)),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app('de'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Hallo de ltr'), findsOneWidget);
      await tester.pumpWidget(app('ar'));
      await tester.pumpAndSettle();
      expect(find.text('Hello ar rtl'), findsOneWidget);
    });

    testWidgets('stops adding localizations once the app has them', (
      tester,
    ) async {
      Widget app(List<LocalizationsDelegate<dynamic>> delegates) => _bareApp(
        MaterialHost(builder: (_) => const Text('Hi')),
        delegates: delegates,
      );
      final added = find.descendant(
        of: find.byType(MaterialHost),
        matching: find.byType(Localizations),
      );
      await tester.pumpWidget(app(const []));
      expect(added, findsOneWidget);
      await tester.pumpWidget(
        app(const [DefaultMaterialLocalizations.delegate]),
      );
      await tester.pump();
      expect(added, findsNothing);
      expect(find.text('Hi'), findsOneWidget);
    });

    testWidgets('adds nothing when the app has everything', (tester) async {
      await tester.pumpWidget(
        _materialApp(MaterialHost(builder: (_) => const Text('Hi'))),
      );
      tester
          .element(find.byType(MaterialHost))
          .visitChildren((child) => expect(child.widget, isA<Text>()));
    });

    testWidgets('adds a Material below a LookupBoundary', (tester) async {
      late BuildContext inside;
      await tester.pumpWidget(
        _materialApp(
          LookupBoundary(
            child: MaterialHost(
              builder: (context) {
                inside = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(Material.maybeOf(inside), isNotNull);
    });

    testWidgets(
      'dragging a ReorderableList item works inside a nested Navigator',
      (tester) async {
        await tester.pumpWidget(
          _bareApp(
            SizedBox(
              height: 300,
              child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => MaterialHost(
                    builder: (_) => ReorderableListView(
                      // ignore: deprecated_member_use
                      onReorder: (_, _) {},
                      children: const [
                        SizedBox(
                          key: ValueKey('a'),
                          height: 48,
                          child: Text('Item A'),
                        ),
                        SizedBox(
                          key: ValueKey('b'),
                          height: 48,
                          child: Text('Item B'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final drag = await tester.startGesture(
          tester.getCenter(find.text('Item A')),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await drag.moveBy(const Offset(0, 60));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'opens text menu on iOS when the app has MaterialLocalizations only',
      (tester) async {
        await tester.pumpWidget(
          _bareApp(
            ChatComposer(onSend: (_) {}),
            delegates: const [_CustomMaterialLocalizationsDelegate()],
          ),
        );
        await tester.enterText(find.byType(TextField), 'Hello');
        await _openMenu(tester, find.byType(EditableText));
        final menu = tester.element(find.byType(AdaptiveTextSelectionToolbar));
        expect(MaterialLocalizations.of(menu).okButtonLabel, 'CUSTOM_OK');
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'does not add a semantics container when supplementing app localizations',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _bareApp(MaterialHost(builder: (_) => const Text('Hi'))),
          );
          final added = tester.widget<Localizations>(
            find.descendant(
              of: find.byType(MaterialHost),
              matching: find.byType(Localizations),
            ),
          );
          expect(added.isApplicationLevel, isTrue);
          expect(tester.getSemantics(find.byType(MaterialHost)).label, 'Hi');
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'keeps the platform locale when there is no Localizations ancestor',
      (tester) async {
        tester.platformDispatcher.localeTestValue = const Locale('de', 'DE');
        addTearDown(tester.platformDispatcher.clearLocaleTestValue);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MaterialHost(builder: (_) => const SizedBox()),
          ),
        );
        expect(
          tester.platformDispatcher.applicationLocale,
          const Locale('de', 'DE'),
        );
      },
    );

    testWidgets(
      'leaves a MaterialApp with subclassed MaterialLocalizations and nested '
      'Navigator untouched',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              _CustomMaterialLocalizationsDelegate(),
            ],
            home: Scaffold(
              body: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => MaterialHost(
                    builder: (context) =>
                        Text(MaterialLocalizations.of(context).okButtonLabel),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('CUSTOM_OK'), findsOneWidget);
        tester
            .element(find.byType(MaterialHost))
            .visitChildren((child) => expect(child.widget, isA<Text>()));
      },
    );
  });

  group('without a theme', () {
    final page = Column(
      children: [
        const AssistantMessageView(
          message: ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'Sunny today',
          ),
        ),
        ChatComposer(onSend: (_) {}),
      ],
    );
    Widget app(TextStyle style) =>
        _bareApp(DefaultTextStyle(style: style, child: page));
    Brightness answer(WidgetTester tester) =>
        ThemeData.estimateBrightnessForColor(
          tester.widget<Text>(find.text('Sunny today')).style!.color!,
        );
    const white = TextStyle(color: Color(0xFFFFFFFF));
    const black = TextStyle(color: Color(0xFF000000));

    testWidgets('the text is light where the text of the app is', (
      tester,
    ) async {
      await tester.pumpWidget(app(white));
      expect(answer(tester), Brightness.light);
    });

    for (final (name, style) in [
      ('dark', black),
      ('without a color', const TextStyle()),
      // What a MaterialApp shows above its first Scaffold.
      (
        'the red and yellow error style',
        const TextStyle(
          color: Color(0xD0FF0000),
          decorationColor: Color(0xFFFFFF00),
        ),
      ),
    ]) {
      testWidgets('the text is dark where the text of the app is $name', (
        tester,
      ) async {
        await tester.pumpWidget(app(style));
        expect(answer(tester), Brightness.dark);
      });
    }

    testWidgets('it follows the app between light and dark', (tester) async {
      final style = ValueNotifier(black);
      addTearDown(style.dispose);
      await tester.pumpWidget(
        _bareApp(
          ValueListenableBuilder(
            valueListenable: style,
            builder: (_, value, page) =>
                DefaultTextStyle(style: value, child: page!),
            child: page,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'My draft');
      style.value = white;
      await tester.pump();
      expect(answer(tester), Brightness.light);
      style.value = black;
      await tester.pump();
      expect(answer(tester), Brightness.dark);
      expect(find.text('My draft'), findsOneWidget);
    });

    // The icon style of the app would color the arrow like its page.
    testWidgets('the send arrow fits its button', (tester) async {
      await tester.pumpWidget(
        _bareApp(
          IconTheme(
            data: const IconThemeData(color: Color(0xFFABCDEF)),
            child: ChatComposer(onSend: (_) {}),
          ),
        ),
      );
      final arrow = tester.element(find.byIcon(Icons.arrow_upward_rounded));
      expect(IconTheme.of(arrow).color, Theme.of(arrow).colorScheme.onPrimary);
    });

    testWidgets(
      'text menus follow dark brightness when the overlay has the error text style',
      (tester) async {
        Widget darkPage(Widget child) => WidgetsApp(
          color: const Color(0xFF00695C),
          textStyle: const TextStyle(
            color: Color(0xD0FF0000),
            decorationColor: Color(0xFFFFFF00),
          ),
          localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => DefaultTextStyle(
              style: white,
              child: Center(child: child),
            ),
          ),
        );
        final cases = <(Widget, Future<void> Function(WidgetTester))>[
          (
            ChatComposer(onSend: (_) {}),
            (t) async {
              await t.enterText(find.byType(TextField), 'Hello');
              await _openMenu(t, find.byType(EditableText));
            },
          ),
          (
            const StreamingTextView(text: 'Hello', selectable: true),
            (t) => _openMenu(t, find.byType(EditableText)),
          ),
          (
            const ChatMessageBubble(
              message: ModelMessage(
                role: ModelMessageRole.user,
                content: 'Hello',
              ),
            ),
            (t) => _openMenu(t, find.text('Hello')),
          ),
        ];
        for (final (widget, open) in cases) {
          await tester.pumpWidget(darkPage(widget));
          await open(tester);
          final menu = tester.element(
            find.byType(AdaptiveTextSelectionToolbar),
          );
          expect(Theme.of(menu).brightness, Brightness.dark);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('reuses the fallback ThemeData across rebuilds', (
      tester,
    ) async {
      final tick = ValueNotifier(0);
      addTearDown(tick.dispose);
      final themes = <ThemeData>[];
      await tester.pumpWidget(
        _bareApp(
          DefaultTextStyle(
            style: white,
            child: ValueListenableBuilder<int>(
              valueListenable: tick,
              builder: (_, value, _) => MaterialHost(
                builder: (context) {
                  themes.add(Theme.of(context));
                  return Text('$value');
                },
              ),
            ),
          ),
        ),
      );
      tick.value = 1;
      await tester.pump();
      expect(themes.length, 2);
      expect(identical(themes[0], themes[1]), isTrue);
    });

    testWidgets(
      'dialogs opened from inside MaterialHost keep dark brightness and localizations',
      (tester) async {
        late BuildContext inside;
        await tester.pumpWidget(
          _bareApp(
            DefaultTextStyle(
              style: white,
              child: MaterialHost(
                builder: (context) {
                  inside = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        late Brightness dialogBrightness;
        late String okLabel;
        showDialog<void>(
          context: inside,
          builder: (context) {
            dialogBrightness = Theme.of(context).brightness;
            okLabel = MaterialLocalizations.of(context).okButtonLabel;
            return const AlertDialog(content: Text('Hello dialog'));
          },
        );
        await tester.pumpAndSettle();
        expect(find.text('Hello dialog'), findsOneWidget);
        expect(dialogBrightness, Brightness.dark);
        expect(okLabel, 'OK');
      },
    );
  });

  group('a theme stays, and only what is missing is added', () {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
      textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 19)),
    );
    const localizations = [
      DefaultMaterialLocalizations.delegate,
      DefaultCupertinoLocalizations.delegate,
    ];
    for (final (missing, hasLocalizations, hasMaterial) in [
      ('localizations', false, true),
      ('Material', true, false),
      ('localizations and Material', false, false),
    ]) {
      testWidgets('without $missing', (tester) async {
        late BuildContext inside;
        // Light text on the page must not turn an app's own theme dark.
        Widget page = DefaultTextStyle(
          style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 13),
          child: MaterialHost(
            builder: (context) {
              inside = context;
              return Column(
                children: [
                  const AssistantMessageView(
                    message: ModelMessage(
                      role: ModelMessageRole.assistant,
                      content: 'Sunny today',
                    ),
                  ),
                  ChatComposer(onSend: (_) {}),
                ],
              );
            },
          ),
        );
        if (hasMaterial) page = Material(child: page);
        await tester.pumpWidget(
          _bareApp(
            Theme(data: theme, child: page),
            delegates: hasLocalizations ? localizations : const [],
          ),
        );
        Finder added(Type type) => find.ancestor(
          of: find.byType(ChatComposer),
          matching: find.descendant(
            of: find.byType(MaterialHost).first,
            matching: find.byType(type),
          ),
        );
        expect(added(Theme), findsNothing);
        expect(
          added(Localizations),
          hasLocalizations ? findsNothing : findsOneWidget,
        );
        expect(added(Material), hasMaterial ? findsNothing : findsOneWidget);
        expect(Theme.of(inside).colorScheme, theme.colorScheme);
        final answer = tester.widget<Text>(find.text('Sunny today')).style!;
        expect(answer.fontSize, 19);
        expect(answer.color, theme.colorScheme.onSurface);
        expect(DefaultTextStyle.of(inside).style.fontSize, 13);

        await tester.enterText(find.byType(TextField), 'Hello');
        await _openMenu(tester, find.byType(EditableText));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('a CupertinoApp keeps its own theme', (tester) async {
    late ThemeData inside, outside;
    await tester.pumpWidget(
      CupertinoApp(
        theme: const CupertinoThemeData(
          brightness: Brightness.dark,
          primaryColor: Color(0xFFABCDEF),
        ),
        home: Builder(
          builder: (context) {
            outside = Theme.of(context);
            return MaterialHost(
              builder: (context) {
                inside = Theme.of(context);
                return const SizedBox();
              },
            );
          },
        ),
      ),
    );
    expect(inside.colorScheme, outside.colorScheme);
    expect(inside.brightness, Brightness.dark);
    expect(
      find.descendant(
        of: find.byType(MaterialHost),
        matching: find.byType(Theme),
      ),
      findsNothing,
    );
  });

  group('the text menu is the default one', () {
    final fields = <String, (Widget, Widget)>{
      'TextField': (
        TextField(controller: TextEditingController(text: 'Hello')),
        TextField(
          controller: TextEditingController(text: 'Hello'),
          contextMenuBuilder: hostedFieldMenu,
        ),
      ),
      'SelectableText': (
        const SelectableText('Hello'),
        const SelectableText('Hello', contextMenuBuilder: hostedTextMenu),
      ),
      'SelectionArea': (
        const SelectionArea(child: Text('Hello')),
        const SelectionArea(
          contextMenuBuilder: hostedAreaMenu,
          child: Text('Hello'),
        ),
      ),
    };
    fields.forEach((name, pair) {
      testWidgets(name, (tester) async {
        final menus = <List<String>>[];
        for (final field in [pair.$1, pair.$2]) {
          await tester.pumpWidget(_materialApp(field));
          await _openMenu(tester, find.text('Hello'));
          menus.add(_menu(tester));
          await tester.pumpWidget(const SizedBox());
        }
        expect(menus.first, isNotEmpty);
        expect(menus.last, menus.first);
      }, variant: TargetPlatformVariant.all());
    });

    testWidgets('TextField uses SystemContextMenu on iOS when supported', (
      tester,
    ) async {
      for (final field in [
        TextField(controller: TextEditingController(text: 'Hello')),
        TextField(
          controller: TextEditingController(text: 'Hello'),
          contextMenuBuilder: hostedFieldMenu,
        ),
      ]) {
        await tester.pumpWidget(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(supportsShowingSystemContextMenu: true),
              child: _materialApp(field),
            ),
          ),
        );
        await tester.tap(find.byType(EditableText));
        await tester.pump();
        await tester.longPressAt(
          tester.getTopLeft(find.byType(EditableText)) + const Offset(10, 10),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(SystemContextMenu), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  test('every text widget in our packages has a menu that works anywhere', () {
    // The tests run from the package and from the repository root.
    final packages = Directory(
      Directory('packages').existsSync() ? 'packages' : '..',
    );
    final forgotten = <String>[];
    var found = 0;
    for (final package in packages.listSync().whereType<Directory>()) {
      final lib = Directory('${package.path}/lib');
      if (!lib.existsSync()) continue;
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart') ||
            file.path.endsWith('material_host.dart')) {
          continue;
        }
        final code = file.readAsStringSync().replaceAll(RegExp('//.*'), '');
        for (final use in RegExp(
          r'\b(TextField|TextFormField|SelectableText(\.rich)?|SelectionArea)\(\s*(contextMenuBuilder:)?',
        ).allMatches(code)) {
          found++;
          if (use[3] == null) forgotten.add('${file.path}: ${use[1]}');
        }
      }
    }
    expect(found, greaterThan(0));
    expect(
      forgotten,
      isEmpty,
      reason:
          'Pass contextMenuBuilder first, with the helper from '
          'material_host.dart. Flutter opens the menu in the overlay of the '
          'app, where an app on the old library has no MaterialLocalizations.',
    );
  });
}

class _Greeting {
  const _Greeting(this.text);
  final String text;
}

/// Loads later, like an app's own translations from a file.
class _GreetingDelegate extends LocalizationsDelegate<_Greeting> {
  const _GreetingDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<_Greeting> load(Locale locale) => Future.delayed(
    const Duration(milliseconds: 10),
    () => _Greeting(locale.languageCode == 'de' ? 'Hallo' : 'Hello'),
  );

  @override
  bool shouldReload(_GreetingDelegate old) => false;
}

/// Arabic runs from right to left.
class _DirectionDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const _DirectionDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) => SynchronousFuture(
    locale.languageCode == 'ar'
        ? const _RightToLeft()
        : const DefaultWidgetsLocalizations(),
  );

  @override
  bool shouldReload(_DirectionDelegate old) => false;
}

class _RightToLeft extends DefaultWidgetsLocalizations {
  const _RightToLeft();

  @override
  TextDirection get textDirection => TextDirection.rtl;
}

class _CustomMaterialLocalizations extends DefaultMaterialLocalizations {
  const _CustomMaterialLocalizations();

  @override
  String get okButtonLabel => 'CUSTOM_OK';
}

class _CustomMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _CustomMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(const _CustomMaterialLocalizations());

  @override
  bool shouldReload(_CustomMaterialLocalizationsDelegate old) => false;
}
