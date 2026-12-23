## 4.0.0

- Added `ChatTurn.headers`, the headers of the request. Like `body`, they are untrusted input.
- The major version is for the move of the Flutter packages to `material_ui`: there is no breaking
  API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- First release. `ChatHandler` turns a `streamText` or `ToolLoopAgent` run into a
  chat backend for `ai_sdk_remote` and the JavaScript `ai` package (tested with
  7.0.111 and 7.1.18).
- Signed tool calls, tool results, reasoning and approvals, so that a client
  cannot forge them. No storage is needed for this.
- Tool approval over two requests. An approved call runs at most once.
- Limits for the body, the number of messages and a slow client.
- `package:ai_sdk_server/io.dart` serves a `dart:io` `HttpRequest`.
