# Using the Flutter packages in a `material_ui` app

Flutter 3.50 marks `package:flutter/material.dart` and `package:flutter/cupertino.dart` as deprecated in favour of the [`material_ui`](https://pub.dev/packages/material_ui) and [`cupertino_ui`](https://pub.dev/packages/cupertino_ui) packages. `ai_sdk_flutter_ui` and the `open_intelligent_ui` packages still use the old libraries, because they support Flutter 3.41.3 and later, and `material_ui` 1.0.0 needs Flutter 3.44.

Checked on 23 December 2026 with Flutter 3.50.4, `material_ui` 1.14.0 and `cupertino_ui` 1.1.8.

## Are you affected?

| Your app imports | What to do |
|---|---|
| `package:flutter/material.dart` | Nothing. Our widgets use your theme as before. |
| `package:material_ui/material_ui.dart` | Add the two wrappers below. |

The two libraries have separate `Theme`, `Material` and `MaterialLocalizations` classes, so widgets from one do not find the other's. Without the wrappers, in a `material_ui` app:

- text fields and selectable text fail to build. A debug build shows "No MaterialLocalizations found" or "No Material widget found"; a release build shows a grey box;
- everything else uses Flutter's default light theme, also in dark mode.

| Without the wrappers (debug build) | With both wrappers |
|---|---|
| ![A dark app where the chat widgets are light and show a red error](screenshots/material_ui_without_wrappers.png) | ![The same chat in the app's own dark colours](screenshots/material_ui_with_wrappers.png) |

## The fix

You need Flutter 3.44 or later and `material_ui` 1.0.0 or later.

1. Put `MaterialUiCompatibilityBridge`, from `material_ui`, in `MaterialApp.builder`. It passes your colours, text styles, platform, visual density and localizations to old widgets.
2. Put a transparent `Material` from the old library around our widgets. The bridge does not add one, and `ChatComposer` and the `Slider` of an Open Intelligent UI answer, among others, do not build without it.

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as old show Material, MaterialType;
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
      body: OldMaterial(
        child: AiChatScaffold(controller: chat, agent: agent),
      ),
    ),
  );
}

/// The old library's [old.Material], which widgets from packages that have not
/// moved to material_ui look for above them.
class OldMaterial extends StatelessWidget {
  const OldMaterial({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      old.Material(type: old.MaterialType.transparency, child: child);
}
```

- **Keep the bridge in `MaterialApp.builder`.** Around a single widget it does not reach dialogs: the date picker in an Open Intelligent UI answer and the text selection menu then fail with "No MaterialLocalizations found". It also resets a `Directionality` that you set above it.
- **Put `OldMaterial` inside each page, dialog or sheet that shows our widgets**, below your own `Scaffold`. Above the `Scaffold` nothing fails, but the scaffold covers the ink splashes.
- `MaterialUiCompatibilityBridge` is itself marked deprecated, because it is temporary. That is why the code has `ignore` comments.

### Your own `OpenUiTheme`

With the bridge, Open Intelligent UI answers follow your app's light or dark mode. `OpenUiTheme` is an extension of the old `ThemeData`, so `ThemeData.extensions` in `material_ui` does not accept it. Use `OpenUiThemeScope` below the bridge instead. This one takes your app's colours:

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

- **Component themes.** The bridge does not pass on `cardTheme`, `inputDecorationTheme`, `chipTheme` and the like, or theme extensions. Our cards, fields and chips use your colours and text styles with the default Material 3 shapes. To change them, put an old `Theme` with those settings around our widgets, below the bridge.
- **Old Material types in our API.** `OpenUiTheme.fromMaterial` and `OpenUiTheme.fromColorScheme` take the old `ThemeData` and `ColorScheme`.
- **The bridge will go away.** Flutter [plans to remove it](https://github.com/flutter/flutter/issues/199223) and has not given a date. If a `material_ui` release drops it before our packages have moved, stay on the last version that has it.

## What happens in 4.0.0

Moving our packages to `material_ui` breaks apps that still use the old library, so it will not happen in a 3.x release. 4.0.0 is the earliest version that can do it. There is no date for that yet.

After the move, our packages will need Flutter 3.44 or later (perhaps later still), and `material_ui` apps will not need the wrappers on this page. Apps that still use the old library can stay on 3.x until they move too. Flutter's maintainers [expect to delete the old libraries](https://github.com/flutter/flutter/issues/172942#issuecomment-5966003785) from the SDK in 2027.
