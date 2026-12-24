## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the widgets use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do. An app on the
  old library keeps working, and needs a small wrapper only for its own colors and language: see
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- Added `OpenUiChat.toolCallBuilder`, which draws the tool calls of a message above its page, with
  their results and the state of their approval. Its types are `OpenUiToolCall` and
  `OpenUiToolCallBuilder`.
- **Security fix: a page could show what the user had entered in a page of another chat**, after
  `ConversationController.restore`, when both messages had the same id. That is normal with a
  `LocalConversationBackend`. The answer after a retry had the same fault. Since 3.1.0. You only need to
  update.
- **Fixed: the values of controls that are bound to state, such as `Input($city)`, did not show with
  the user's message.**
- Debug builds print the mistakes in the page of a new answer once, such as an unknown component or
  a name that is not defined. A production app reads `OpenUiChat.sessionOf(id)?.errors`, now as soon
  as the controller has the answer. Names that are not defined are not in it: they are in
  `library.parse(text).unresolved`.
- New direct dependencies: `material_ui`, `ai_sdk_conversation` and `ai_sdk_provider`.

---

## 3.3.1

- Added `OpenUiChat.policy`, the policy for the answers of a chat. If your server validates with
  `allowedActions`, give the chat the same policy: see the security fix in `ai_sdk_openui` 3.3.1.

---

## 3.3.0

- **Fixed: a user turn with form values, and the text menu of a plain answer, showed errors in
  new Flutter apps**, which use `material_ui`. To use your app's colors and
  language too, add one wrapper: see
  [the guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and a screenshot.

---

## 3.1.0

- An answer that is not a program renders as Markdown (`MarkdownBlocks`) inside the answer's `OpenUiView`, not
  as plain text, so it takes the view's theme, font and services. Fences registered in
  `OpenUiServices.markdownFences` draw there too.
- `OpenUiChat(library:)` passes the host library through `intelligentUiFor`, so a host component with no
  builder throws an `ArgumentError` and a built-in component the builders cannot draw is left out.
- First release: OpenUiChat and OpenUiUserMessage, split from open_intelligent_ui.
- `OpenUiChat` takes `send` instead of an agent for any transport (`agent` is now optional), renders answers
  stored as text parts (as `ConversationChatController` stores them), passes `locale` and `records` to each
  answer's session, and scopes action keys to the message id. `OpenUiAnswerView` renders an `OpenUiAnswers`
  message.
- Migration: `OpenUiChat.agent` is nullable; code that reads it needs `!` or a null check.
