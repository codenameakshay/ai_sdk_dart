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
