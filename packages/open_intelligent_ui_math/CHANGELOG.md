## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the widgets use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do. An app on the
  old library keeps working, and needs a small wrapper only for its own colors and language: see
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- `flutter_math_fork`, which draws the formulas, still uses the old library. Your app does not have
  to do anything for it.
- New dependency: `material_ui`.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- No code changes.
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and a screenshot.

---

## 3.1.0

- First release: the Math component, split from open_intelligent_ui.
