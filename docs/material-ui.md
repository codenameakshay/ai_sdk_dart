# Using the Flutter packages in a `material_ui` app

Flutter 3.50 marks `package:flutter/material.dart` and `package:flutter/cupertino.dart` as deprecated in favour of the [`material_ui`](https://pub.dev/packages/material_ui) and [`cupertino_ui`](https://pub.dev/packages/cupertino_ui) packages. `ai_sdk_flutter_ui` and the `open_intelligent_ui` packages still use the old libraries, because they support Flutter 3.41.3 and later, and `material_ui` 1.0.0 needs Flutter 3.44.

Checked on 23 December 2026 with Flutter 3.50.4, `material_ui` 1.14.0 and `cupertino_ui` 1.1.8.

## Are you affected?

| Your app imports | What to do |
|---|---|
| `package:flutter/material.dart` | Nothing. Our widgets use your theme as before. |
| `package:material_ui/material_ui.dart` | Add the two wrappers below. |

A new app from `flutter create` in Flutter 3.50 uses `material_ui`, so it needs the wrappers too.

The two libraries have separate `Theme`, `Material` and `MaterialLocalizations` classes, so widgets from one do not find the other's. Without the wrappers, in a `material_ui` app:

- text fields, chips, sliders, date pickers and selectable text fail to build in debug builds, with "No MaterialLocalizations found" or "No Material widget found". In release builds, text fields and date pickers show a grey box, and other controls fail when interacted with.
- everything else uses Flutter's default light theme, also in dark mode.

| Without the wrappers (debug build) | With both wrappers |
|---|---|
| ![A dark app where the chat widgets are light and show a red error](screenshots/material_ui_without_wrappers.png) | ![The same chat in the app's own dark colours](screenshots/material_ui_with_wrappers.png) |

## The fix

You need Flutter 3.44 or later and `material_ui` 1.0.0 or later. `material_ui` 1.4.0 and later need Flutter 3.47.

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

- **Keep the bridge in `MaterialApp.builder`.** Around a single widget it does not reach routes and overlays. The date picker in an Open Intelligent UI answer, `Select` menus and the text selection menu then fail with "No MaterialLocalizations found", or "No CupertinoLocalizations found" on iOS. The bridge also resets any `Directionality` above it, so put custom `Directionality` widgets below the bridge.
- **Put `OldMaterial` inside each pushed page, dialog or sheet that shows our widgets**, below your `Scaffold` or `Dialog`. Above a `Scaffold` or `Dialog` nothing fails, but its opaque surface covers the ink splashes. In `showModalBottomSheet`, putting `OldMaterial` at the root of the sheet's builder is already inside the sheet's surface.
- Both `package:flutter/material.dart` and `MaterialUiCompatibilityBridge` are marked deprecated. That is why the code has `ignore` comments.

### Your own `OpenUiTheme`

With the bridge, Open Intelligent UI answers follow your app's light or dark mode. `OpenUiTheme` is an extension of the old `ThemeData`, so `ThemeData.extensions` in `material_ui` does not accept it. Use `OpenUiThemeScope` below the bridge instead, still inside `OldMaterial`. This one takes your app's colours and body font:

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

- **Component themes and `iconTheme`.** The bridge does not pass on component themes (`chipTheme`, `inputDecorationTheme`, button themes, `cardTheme` and the like), `iconTheme`, or theme extensions. Our chips, buttons and the optional approval reason field use the default Material 3 styling instead of your component themes. To override them, put an old `Theme` with those settings around our widgets, below the bridge. Because `IconTheme` is shared, the bridge also resets a custom `ThemeData.iconTheme` for the whole app. If your app sets one, restore it inside the bridge with `IconTheme(data: Theme.of(context).iconTheme, child: child!)`.
- **Old Material types in our API.** `OpenUiTheme.fromMaterial` and `OpenUiTheme.fromColorScheme` take the old `ThemeData` and `ColorScheme`.
- **The bridge will go away.** Flutter [plans to remove it](https://github.com/flutter/flutter/issues/199223) and has not given a date. If a `material_ui` release drops it before our packages have moved, stay on the last version that has it.

## Moving our packages to `material_ui`

Moving our packages to `material_ui` breaks apps that still use the old library, so it cannot happen in a 3.x release. Nothing has been decided for 4.0.0 or any later major version, and there is no date.

If our packages move to `material_ui`, they will need at least the Flutter version that `material_ui` requires. That is Flutter 3.44 for `material_ui` 1.0.0, and Flutter 3.47 for 1.4.0 and later. After such a move, `material_ui` apps would not need the wrappers on this page, and apps that still use the old library could stay on 3.x. Flutter's maintainers [expect to delete the old libraries](https://github.com/flutter/flutter/issues/172942#issuecomment-5966003785) from the SDK in 2027.
