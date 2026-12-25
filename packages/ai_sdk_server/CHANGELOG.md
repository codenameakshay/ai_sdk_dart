## 4.0.0

- **Security fix: an approval could be used again after you turn on `claimApproval`.** The new store
  did not know that the server had already used it. In 3.3.0 and 3.3.1, for approvals that are
  younger than `approvalLifetime`. What to do: update. A question from before the change is now no
  longer open, and the user has to ask again.
- **Changed: `onError` also gets each refused request**, as a `ChatException` with the reason in its
  `toString`. Before, a refusal left no trace. What to do: if `onError` raises an alarm, leave out
  the statuses that you expect, such as 401.
- **Changed:** when the server did not sign a part of the history, such as after a new secret, the
  user reads "This chat cannot go on. Please start a new one." Which part it is, is only in the log.
- **Changed: `errorText` is asked for every text that a user can read**, also for a refused request
  and for an approval that cannot count, so an app can translate them all. What to do: if yours
  returns a text for every error, it now replaces these too, also that of a `ChatException` which
  you throw. Return null to keep them.
- Added `ChatException.code`, such as `sign-in-required` or `unverified-chat`, to tell the cases
  apart.
- Added `ChatTurn.headers`, the headers of the request. Like `body`, they are untrusted input.
- Fixed: an answer to a question from before a restart got "The approval came too late". It now
  reads "This question is no longer open. Ask again."
- Fixed: a denial that arrives after an approval of the same question, too late, or after a restart
  says that the call may have run.
- Fixed: a changed request could go on with a chat whose question was still open. The tool did not
  run, but the model was called.
- Fixed: a cancel inside `needsApproval` or a streaming tool ends the run, and is no longer reported
  as an error.
- Fixed: `ChatTurn.abortSignal` no longer fires after a complete answer.
- Docs: use a 4xx status for a `ChatException` that the user should read. The chat widgets show no
  text of a 5xx.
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
