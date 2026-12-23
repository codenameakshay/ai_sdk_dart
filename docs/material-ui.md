# Moving to 4.0.0 and `material_ui`

Since 4.0.0, `ai_sdk_flutter_ui` and the `open_intelligent_ui` packages use the [`material_ui`](https://pub.dev/packages/material_ui) and [`cupertino_ui`](https://pub.dev/packages/cupertino_ui) packages. Flutter 3.50 marks the libraries that these replace, `package:flutter/material.dart` and `package:flutter/cupertino.dart`, as deprecated.

Our widgets work in both kinds of app:

| Your app imports | What to do |
|---|---|
| `package:material_ui/material_ui.dart` | Nothing. Our widgets use your theme and language. [Remove the bridge](#your-app-uses-material_ui) if you added it for 3.x. |
| `package:flutter/material.dart` | Nothing has to change: our widgets work, with Flutter's default colors and English texts. [Add a wrapper](#your-app-uses-the-old-library) to use your own, or stay on 3.x. |

Checked on 23 December 2026 with Flutter 3.50.4, `material_ui` 1.14.0 and `cupertino_ui` 1.1.8.

Move all `ai_sdk` and `open_intelligent_ui` constraints in your `pubspec.yaml` to `^4.0.0` together. The packages without Flutter have no breaking API change.

## Still on 3.3.x

In 3.3.x our widgets use the old library, so an app that uses `material_ui` needs a bridge for its own colors and language. Put it in `MaterialApp.builder`, and read [the page for 3.3.1](https://github.com/codenameakshay/ai_sdk_dart/blob/3.3.1/docs/material-ui.md) for the details.

```dart
import 'package:material_ui/material_ui.dart';

final app = MaterialApp(
  builder: (context, child) =>
      // ignore: deprecated_member_use
      MaterialUiCompatibilityBridge(child: child!),
);
```

## Lowest versions

| | 3.x | 4.0.0 |
|---|---|---|
| `ai_sdk_flutter_ui` and all `open_intelligent_ui` packages | Flutter 3.41.3, Dart 3.11.1 | Flutter 3.44.0, Dart 3.12.0 |
| All other packages | Dart 3.11.1 | Dart 3.11.1 |

`material_ui` 1.0.0 needs Flutter 3.44, and 1.4.0 and later need Flutter 3.47. Pub picks the newest one that your Flutter supports.

## Your app uses `material_ui`

Our widgets find your theme, component themes and localizations without any setup.

- **Remove `MaterialUiCompatibilityBridge`** if you added it only for our widgets. It does no harm if another package still needs it.
- **Put your `OpenUiTheme` in `ThemeData.extensions`** if you like. `material_ui` accepts it now. An `OpenUiThemeScope` still works too.
- **Pass new types.** `OpenUiTheme.fromMaterial` and `OpenUiTheme.fromColorScheme` take the `ThemeData` and `ColorScheme` of `material_ui`. If you imported the old library only for this, remove that import.

## Your app uses the old library

Our widgets work without a wrapper, with these limits:

- They use Flutter's default colors: the dark ones where your app's text is light, else the light ones.
- Texts that come from Flutter, such as "Copy" in the text menu, are in English, and dates are in the US format.
- The date picker of an Open Intelligent UI answer offers the calendar, but not typing a date.

| Without the wrapper | With the wrapper |
|---|---|
| ![A chat in a dark app, in Flutter's default purple](screenshots/old_library_without_wrapper.png) | ![The same chat in the app's own colors](screenshots/old_library_with_wrapper.png) |

You can also stay on 3.x, which uses the old library and stays on pub.dev. New work goes into 4.x. Flutter's maintainers [plan to delete the old libraries](https://github.com/flutter/flutter/issues/172942#issuecomment-5966003785) from the SDK in 2027.

### Pass on your colors and language

Run `flutter pub add material_ui`, and copy this wrapper into your app:

```dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' as material_ui;

/// Passes the colors, font and language of this app to widgets that use
/// `material_ui`.
class MaterialUiWrapper extends StatelessWidget {
  const MaterialUiWrapper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return material_ui.Theme(
      data: material_ui.ThemeData(
        platform: theme.platform,
        fontFamily: theme.textTheme.bodyMedium?.fontFamily,
        colorScheme: material_ui.ColorScheme.fromSeed(
          seedColor: colors.primary,
          brightness: colors.brightness,
          primary: colors.primary,
          onPrimary: colors.onPrimary,
          tertiary: colors.tertiary,
          surface: colors.surface,
          onSurface: colors.onSurface,
          onSurfaceVariant: colors.onSurfaceVariant,
          surfaceContainerHigh: colors.surfaceContainerHigh,
          surfaceContainerHighest: colors.surfaceContainerHighest,
          outlineVariant: colors.outlineVariant,
          error: colors.error,
          errorContainer: colors.errorContainer,
          onErrorContainer: colors.onErrorContainer,
        ),
      ),
      child: Localizations.override(
        context: context,
        delegates: material_ui.GlobalMaterialLocalizations.delegates,
        child: child,
      ),
    );
  }
}
```

Then set `builder: (context, child) => MaterialUiWrapper(child: child!)` in your `MaterialApp`. There it also reaches the menus and dialogs that our widgets open.

- It passes on the colors that our widgets use. Flutter derives the others from your primary color.
- It does not pass on text sizes or component themes, such as `chipTheme` and `inputDecorationTheme`. To change those, set them in the `material_ui.ThemeData` of the wrapper.
- It uses the translations of `material_ui`, in the language and text direction of your app's locale. If you set another direction with a `Directionality`, put that inside the wrapper.

### Your own `OpenUiTheme`

`OpenUiTheme` is now an extension of the `ThemeData` of `material_ui`, so the old `ThemeData.extensions` no longer accepts it. Set it in the wrapper instead: pass `extensions: [OpenUiTheme.light]`, or your own theme, to `material_ui.ThemeData`.

## Your widget tests

A test that finds a part of our widgets by its type needs the type from `material_ui`. With `TextField` from `package:flutter/material.dart`, `find.byType(TextField)` no longer finds the field of a chat. `find.byType(EditableText)` works with both libraries.

## What still uses the old library

These packages that ours depend on still import it, so your app still compiles parts of it. Your app does not have to do anything.

- `flutter_math_fork`, for the formulas of `open_intelligent_ui_math`.
- `flutter_map`, for the maps of `open_intelligent_ui_maps`.
- `webview_flutter`, for the web views of `open_intelligent_ui_web`.
