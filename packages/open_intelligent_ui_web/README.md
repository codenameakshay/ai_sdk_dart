# open_intelligent_ui_web

HtmlView and YouTube components for Open Intelligent UI, drawn in a web view. It brings webview_flutter
and web.

Install:

```sh
flutter pub add open_intelligent_ui_web
```

> **Needs Flutter 3.44 or later.** The widgets use the [`material_ui`](https://pub.dev/packages/material_ui)
> package. An app that still uses `package:flutter/material.dart` works too, and needs a wrapper to pass on its
> colors: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

## Use

```dart
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_web/open_intelligent_ui_web.dart';

final builders = composeBuilders([webBuilders]);
final library = intelligentUiFor(builders);
final session = OpenUiSession(library)..update(textSoFar, streaming: true);

OpenUiView(session: session, builders: builders);
```

The library from `intelligentUiFor` lists `HtmlView` and `YouTube`, so `library.systemPrompt(chatPromptFor(library))`
tells the model they exist.

## Network

- HtmlView renders its page in a web view, or a sandboxed frame on the web. The page may load scripts from
  cdn.jsdelivr.net, unpkg.com, cdnjs.cloudflare.com and esm.sh, styles and fonts from fonts.googleapis.com
  and fonts.gstatic.com, and images from any https host. Its Content Security Policy sets these limits.
- YouTube embeds load from www.youtube-nocookie.com. Its thumbnail is an image, so `imageLoader` gates it.
- To keep these off, leave this package out of your app. The library then does not list `HtmlView` or
  `YouTube`, so the model does not ask for them.

Part of [open_intelligent_ui](https://pub.dev/packages/open_intelligent_ui); see its README.
