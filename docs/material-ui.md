# Using the Flutter packages in a `material_ui` app

Flutter 3.50 marks `package:flutter/material.dart` and `package:flutter/cupertino.dart` as deprecated in favour of the [`material_ui`](https://pub.dev/packages/material_ui) and [`cupertino_ui`](https://pub.dev/packages/cupertino_ui) packages, and a new app from `flutter create` uses `material_ui`. `ai_sdk_flutter_ui` and the `open_intelligent_ui` packages still use the old libraries, because they support Flutter 3.41.3 and later, and `material_ui` 1.0.0 needs Flutter 3.44.

Since 3.3.0 our widgets work in both kinds of app. In a `material_ui` app, add one wrapper so that they also use your theme and language. Earlier versions show errors in such an app, so upgrade first.

Checked on 23 December 2026 with Flutter 3.50.4, `material_ui` 1.14.0 and `cupertino_ui` 1.1.8.

| Your app imports | What to do |
|---|---|
| `package:flutter/material.dart` | Nothing. Our widgets use your theme as before. |
| `package:material_ui/material_ui.dart` | Add the wrapper below. |

| Without the wrapper | With the wrapper |
|---|---|
| ![A chat in a dark app, in Flutter's default purple](screenshots/material_ui_without_wrapper.png) | ![The same chat in the app's own colours](screenshots/material_ui_with_wrapper.png) |

## Use your theme

Put `MaterialUiCompatibilityBridge`, from `material_ui`, in `MaterialApp.builder`. It passes your colours, text styles, platform, visual density and localizations to our widgets.

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.chat, required this.agent});

  final ChatController chat;
  final ToolLoopAgent agent;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData(colorSchemeSeed: Colors.teal),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.teal,
      brightness: Brightness.dark,
    ),
    builder: (context, child) =>
        // ignore: deprecated_member_use
        MaterialUiCompatibilityBridge(child: child!),
    home: Scaffold(
      appBar: AppBar(title: const Text('Chat')),
      body: AiChatScaffold(controller: chat, agent: agent),
    ),
  );
}
```

- **Keep the bridge in `MaterialApp.builder`.** Around a single widget it does not reach the menus and dialogs that the widget opens. It also resets any `Directionality` above it.
- The bridge is marked deprecated because it is temporary. That is why the code has an `ignore` comment.
- The bridge also resets a custom `ThemeData.iconTheme` for the whole app. If your app sets one, restore it inside the bridge with `IconTheme(data: Theme.of(context).iconTheme, child: child!)`.

### Without the bridge

Our widgets work, with these limits:

- They use Flutter's default colours: the dark ones where your app's text is light, else the light ones.
- Texts that come from Flutter, such as "Copy" in the text menu, are in English, and dates are in the US format.
- The date picker of an Open Intelligent UI answer offers the calendar, but not typing a date.

### Your own `OpenUiTheme`

`OpenUiTheme` is an extension of the old `ThemeData`, so `ThemeData.extensions` in `material_ui` does not accept it. Use `OpenUiThemeScope` instead. This one takes your app's colours and body font, and needs the bridge:

```dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as old show Theme;
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

Widget brandedAnswer(BuildContext context, OpenUiSession session) =>
    OpenUiThemeScope(
      theme: OpenUiTheme.fromMaterial(old.Theme.of(context)),
      child: OpenUiView(session: session, builders: intelligentUiBuilders),
    );
```

## What still does not work

- **Component themes.** The bridge does not pass on component themes (`chipTheme`, `inputDecorationTheme`, button themes and the like) or theme extensions. Our chips, buttons and the optional approval reason field use the default Material 3 styling. To change it, put an old `Theme` with those settings around our widgets, below the bridge.
- **Old Material types in our API.** `OpenUiTheme.fromMaterial` and `OpenUiTheme.fromColorScheme` take the old `ThemeData` and `ColorScheme`.
- **The bridge will go away.** Flutter [plans to remove it](https://github.com/flutter/flutter/issues/199223) and has not given a date. If a `material_ui` release drops it before our packages have moved, our widgets keep working with the limits above. Stay on the last version that has it to keep your colours.

## Moving our packages to `material_ui`

Moving our packages to `material_ui` breaks apps that still use the old library, so it cannot happen in a 3.x release. Nothing has been decided for 4.0.0 or any later major version, and there is no date.

If our packages move to `material_ui`, they will need at least the Flutter version that `material_ui` requires. That is Flutter 3.44 for `material_ui` 1.0.0, and Flutter 3.47 for 1.4.0 and later. After such a move, `material_ui` apps would not need the wrappers on this page, and apps that still use the old library could stay on 3.x. Flutter's maintainers [expect to delete the old libraries](https://github.com/flutter/flutter/issues/172942#issuecomment-5966003785) from the SDK in 2027.
