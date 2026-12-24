## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the widgets use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do. An app on the
  old library keeps working, and needs a small wrapper only for its own colors and language: see
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- Fixed: a card in a stretched row overflowed when the page in an `HtmlView` reported its height.
- Fixed: a `YouTube` could show another video when a limit of `ai_sdk_openui` left out a part of its
  video id. It now takes no space.
- Fixed: an `HtmlView` could show a page that a limit had cut. It now takes no space.
- New dependency: `material_ui`.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- **Fixed: `HtmlView` cut off its page in compiled web apps.** Its automatic height did not
  work there, so it stayed at 360 px. It works now, compiled to JavaScript or to WebAssembly.
- Fixed: on the web, a changed YouTube id loads the new video, and the frame's title follows
  the answer.
- In native apps, the YouTube player's page can open only YouTube pages, no longer other Google
  sites. Not tested with playback on a real device.
- Docs: a clearer README, and what `HtmlView` and `YouTube` load from the network without
  `OpenUiServices.imageLoader`.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and a screenshot.

---

## 3.1.0

- First release: HtmlView and YouTube, split from open_intelligent_ui.
