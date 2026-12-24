# open_intelligent_ui_math

Math component for Open Intelligent UI: LaTeX formulas drawn with flutter_math_fork. It brings
flutter_math_fork, which bundles the KaTeX fonts.

Install:

```sh
flutter pub add open_intelligent_ui_math
```

> **Needs Flutter 3.44 or later.** The widgets use the [`material_ui`](https://pub.dev/packages/material_ui)
> package. An app that still uses `package:flutter/material.dart` works too, and needs a wrapper to pass on its
> colors: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

## Use

```dart
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_math/open_intelligent_ui_math.dart';

final builders = composeBuilders([mathBuilders]);
final library = intelligentUiFor(builders);
final session = OpenUiSession(library)..update(textSoFar, streaming: true);

OpenUiView(session: session, builders: builders);
```

The library from `intelligentUiFor` lists `Math`, so `library.systemPrompt(chatPromptFor(library))`
tells the model it exists.

Part of [open_intelligent_ui](https://pub.dev/packages/open_intelligent_ui); see its README.
