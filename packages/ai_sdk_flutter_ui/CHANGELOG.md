## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the widgets use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do, and can remove
  `MaterialUiCompatibilityBridge` if it was only for these widgets. An app on the old library keeps
  working, with Flutter's default colors and English texts, until you add the wrapper from
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
  A test that finds a part of our widgets by its type, such as `TextField`, has to import that type
  from `material_ui`.
- **Changed:** the user's message appears in a remote chat at once, and no longer only with the
  answer. What to do: if your app shows its own copy until then, remove it.
- **Fixed: a question for an approval was lost when the conversation was interrupted.**
  `interrupt()` of a `LocalConversationBackend` ended a turn that waited for the user, also in the
  saved chat. Since 3.0.0. This affects you if your app calls `interrupt()`, for example before it
  changes the chat. You only need to update. The question now stays open, also after `stop()` and
  after you open the chat again. A new message still takes its place.
- **Fixed: with a `ChatController`, a tool card stood below its answer and was gone after the next
  message.** It now stands above the answer and stays. `ChatMessage.toolCalls` and `toolResults`
  have the calls of each turn, in memory only.
- **Fixed: the chat showed "Bad state: Conversation request failed." instead of the text that the
  server sent.** Without such a text, or when the server broke (5xx), it shows a sentence that you
  can translate: `connectionFailed` and `requestFailed` of `AiSdkUiStrings`. `error` keeps the
  original error. For a failed answer it is a `ConversationFailedError`: its `cause` has the error
  of a local run, such as a refused key, and debug builds print it.
- **Fixed: an answer to an approval was lost when the server did not get it.** The question is open
  again, and Retry sends the same answer.
- **Fixed: a conversation that was saved in the middle of an answer waited for ever after a
  restart.** A backend that starts with it, or restores it, has it as a stopped answer.
- **Fixed: a long saved chat opened at its oldest message, and nothing followed the conversation
  after that.** It opens at the newest one now, and a message that the user sends always comes into
  view. A `scrollController` with an `initialScrollOffset` opens where that says.
- **Fixed: `ChatMessageList` pulled a reader back to the end while an answer arrived.** Within 120
  pixels of the end it went on following, also during the user's own drag. Now any scroll up stops
  it, by finger, wheel, trackpad or keyboard, and nothing moves the list while a finger is on it. It
  follows again when the user is back at the end or sends a message.
- **Fixed: a keyboard, a panel or a rotation hid the newest message** from a reader at the end.
- **Fixed: a second tap on an approval could end the turn with an error**, while another question
  still waited. The first answer counts.
- **Fixed: `AiChatScaffold` offered Retry although a tool may have run**, when a
  `ConversationChatController` was its `controller`. You only need to update.
- **Changed: a tool call that the user denied no longer looks like an error.** The card has a
  neutral color and `AiSdkUiStrings.denied`, and shows a reason only when somebody gave one. A
  `toolCallBuilder` gets a `ToolResultOutputExecutionDenied`.
- Fixed: a stop or an error no longer loses the finished tools of a step. The next request has every
  call with its result, or says that it is not known whether it ran.
- Fixed: a new message instead of an answer to an approval no longer sends a call without a result.
- Fixed: a tool that throws no longer ends the turn of a `LocalConversationBackend`, and its error
  is stored once.
- Fixed: text that a stopped turn already sent to the model is not sent twice.
- Fixed: text that the model writes before it asks for an approval stays in `messages`. After a stop,
  or a new message instead of an answer, it is a message with the status `interrupted`.
- Fixed: a call that waits for approval showed twice in a conversation chat, and a failed answer
  left an empty row.
- Fixed: when a provider gives two calls of one step the same id, a local chat fails the turn
  instead of asking about the wrong one.
- Fixed: `ObjectStreamController.submit` works for every type that the schema makes, not only for a
  map.
- Fixed: `clearError` removes an error that is still there after `stop`.
- Fixed: the reason that a user gave for a refusal is stored with the approval in a
  `LocalConversationBackend`, so the model also gets it after a stop.
- Fixed: when a question had to be asked again, earlier ones of the same turn, whose tool had run,
  showed as open too.
- Fixed: the reason of a denial was lost when the app was closed while a second question waited.
- Fixed: a chat that was restored during a request stayed in the state `submitted`, and could show
  the error of the old request.
- Fixed: long file names, large text and long button labels overflowed in attachments and in the
  approval card.
- Fixed: `ConversationChatController.reload()` does nothing while a request runs.
- **Fixed: the chat could overflow for one frame while the iOS keyboard closed**
  ([flutter/flutter#193343](https://github.com/flutter/flutter/issues/193343)).
- Fixed: the label of `TypingIndicator` wraps when large text needs the room.
- **Added `toolCallBuilder`** to `AiChatScaffold` and `ChatMessageList`: a card of your own for one
  tool, and the default look for the rest.
- Changed: no Retry button when the server would refuse the same request again, such as with a 401
  or a 403.
- Added: a chat with a `RemoteConversationBackend` can retry a question whose answer failed or was
  stopped, unless the turn shows a tool call. After an error, `AiChatScaffold` shows its Retry
  button. After a stop, call `retryLastTurn()`. A tool that must not run twice needs an approval, or
  its own check.
- Added: `RemoteConversationBackend` saves edits made with `updateMessage`.
- A `LocalConversationBackend` publishes the result of a tool as soon as the tool ends, and no longer
  only after the whole step.
- Added `ConversationController.restoreCount`, for a widget that keeps something for each message.
- Added `ToolApprovalCard.inputBuilder`, which draws the input of the tool instead of its JSON.
- Docs: every public member has an API comment. A `RemoteConversationBackend` disposes its
  transport, so make one for each backend.
- New dependencies: `material_ui` and `cupertino_ui`.

---

## 3.3.1

- **Fixed: an approval that waits in the `initial` conversation can be answered.** After a
  restart of the app, `RemoteConversationBackend` and `LocalConversationBackend` showed the
  question, but an answer did nothing.
- Fixed: in a remote chat, an approval that is answered while its stream is still open is kept,
  and sent when the stream has ended. This also holds for several approvals.
- Fixed: an open question of an earlier turn no longer blocks a later one, and is no longer
  offered after a new message.
- Fixed: after `LocalConversationBackend.restore`, an answer did nothing while an approved tool of
  the conversation before was still running.
- `ConversationChatController` reports an answer that no approval waits for as its `error`. It
  was ignored before.

---

## 3.3.0

- **Fixed: the widgets showed an error in new Flutter apps.** `flutter create` in Flutter 3.50
  makes an app that uses `material_ui`. There, text fields, selectable text and chips failed
  with errors such as "No Material widget found". They work now. To use your app's colors and
  language too, add one wrapper: see
  [the guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- **Fixed: `reload()` after an error or a stop could run a tool a second time.** The model did
  not get the tool's result, so it asked for the tool again. `ChatController` now keeps the
  calls and results of the finished steps and sends them with the next request. One case is
  left: the model called several tools at once, and one of them had not finished.
- Fixed: after a second approval in one turn, the model gets the results of all approved
  tools.
- Fixed: `LocalConversationBackend` keeps the result of an approved tool when the turn is
  stopped or fails.
- Fixed: after a tool approval, `ChatController.lastToolResults` and the tool card show the
  result, the error or the refusal.
- Fixed: `AiChatScaffold.conversation` shows tool results in its tool cards.
- Fixed: `ToolCallCard` prints JSON results, errors and refusals. It printed text such as
  "Instance of 'ToolResultOutputJson'".
- Ships a skill for coding assistants, `ai-sdk-flutter-ui-chat`: where the model and the key
  live, a chat with a server, and widget tests. Install it with
  `dart run skills@ get --all --agent claude`, or name another assistant.
- Docs: a clearer README, and examples with models that are still served.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added screenshots.

---

## 3.1.0

- Added `ChatController.streamingMessageId` (the id the in-flight answer commits under),
  `ChatController.updateMessage`, and a `chatMessageBuilder` on `ChatMessageList` and
  `AiChatScaffold` that receives each row's `ChatMessage`, so per-message UI state can be keyed
  by id from the first streamed token. `ConversationChatController.updateMessage` saves through a
  backend that implements the new `ConversationMessageEditBackend` (`LocalConversationBackend` does)
  and returns false for other backends.
- Raised the `ai_sdk_dart` dependency floor to `^3.1.0`: parts-based message rendering uses
  `ModelMessage.text`, which is absent from core 3.0.0. The new floor also includes the
  interleaved reasoning/text fixes used by streaming controllers.
- Added a controller regression for independent reasoning IDs and tags split around raw
  chunks, checking the visible streamed reply, completed transcript, and turn lifecycle.

- Added `ChatController.chatMessages`: each message with a stable `id`, the `provider` and
  `modelId` of the agent model that generated it, its `finishReason`, and an `interrupted`
  status when `stop()` cut the turn short. `messages` is unchanged. Added the optional
  `generateId` constructor argument. `ConversationChatController.chatMessages` reports the
  snapshot ids and statuses.
- Fixed reentrant sends and cancellation lifecycle handling so an earlier operation cannot
  take ownership of a later turn. Reloads and tool-approval resumes retain the model metadata
  for the agent that handled that operation.
- `ChatController.errorPartialContent` keeps the text that streamed before a mid-stream
  error, instead of dropping it. It stays out of `messages`, so `reload()` retries the same turn.
- `ChatMessageBubble` now renders the text parts of a parts-based message instead of a
  placeholder ellipsis.

---

## 3.0.0

- Added conversation controllers and local/remote backends, persisted conversation snapshots,
  and capability-aware safe retry for completed turns.
- Preserved tool results and assistant history across chained approval resumes; invalidated stale
  approvals on a new send.
- Added RTL-aware text rendering and localized accessible labels.

---

## 2.0.0

- Hardened controller cancellation/disposal and coalesced streaming updates to
  frame boundaries.
- URL-backed model images are blocked by default to prevent untrusted automatic
  network requests; opt in with `remoteImageProviderBuilder` after validation.
- Improved error/retry/stop/approval states, citation semantics and keyboard
  access, live reduced-motion behavior, and long-history scrolling.

---

## 1.2.0

Turns `ai_sdk_flutter_ui` into a one-stop Flutter UI hub: prebuilt widgets, hardened controllers,
and full test coverage.

### Visual design

- Reworked the widget set toward a restrained Material 3 look: a **bubbleless assistant transcript**
  (user turns keep a bubble; assistant turns are plain text with a subtle marker), a shared motion +
  haptics vocabulary (`AiMotion`, built only from core Flutter primitives — no animation
  dependency), gentle ease-out curves over bounce, and a first-class **reduced-motion** path. The
  design system is documented in `DESIGN.md`.

### Prebuilt widget library (new)

19 composable, themeable Material widgets that read only the controllers' public state and
`Theme.of(context)`. No heavy platform dependencies — attachment rendering and link-opening are
exposed as callbacks.

**Scaffolding & message list**

- `AiChatScaffold` — drop-in chat body (`ChatMessageList` + `ChatComposer`) wired to a
  `ChatController` + `ToolLoopAgent`.
- `ChatMessageList` — renders message history + an optimistic streaming bubble; auto-scrolls;
  optional `messageBuilder`.
- `ChatMessageBubble` — a single message styled by role, with selectable text.
- `AssistantMessageView` — a rich assistant turn composing text, reasoning, tool calls, sources,
  and media together.
- `MessageMedia` / `MessageImage` / `MessageAttachment` — render image and file attachments on a
  message, with an `onOpen` callback.
- `MessageActionsBar` — a per-message action row (copy, retry, …) with callbacks.

**Streaming & status**

- `StreamingTextView` — streaming text with a subtle blinking cursor.
- `TypingIndicator` — animated "assistant is typing" dots.
- `UsageView` — a compact token-usage summary (prompt / completion / total).

**Reasoning, tools & sources**

- `ReasoningView` — a collapsible panel for reasoning / "thinking" text.
- `ToolCallCard` — a tool call (name + pretty-printed JSON args) and its result/error.
- `ToolApprovalCard` — approve/reject UI for tools gated by `needsApproval`.
- `SourceCitations` — a wrap of citation chips for source parts, with an `onTap` callback.

**Input & navigation**

- `ChatComposer` — text field + send button; disabled while loading; optional `onStop`/`onAttach`.
- `PromptSuggestions` — tappable starter-prompt chips.
- `ScrollToBottomButton` — appears when the list is scrolled up; jumps to the latest message.
- `ChatErrorView` — an inline error banner with a retry callback.

**Object streaming**

- `ObjectStreamView` — renders an `ObjectStreamController`'s partial JSON as it streams.

### Controller improvements

- `ObjectStreamController` — added a `useObject`-style convenience: pass `model`/`schema` to the
  constructor and call `submit(prompt)`, which runs `streamText(output: Output.object(schema:))`
  and binds the partial-output stream. `bind(Stream<T>)` is still available for full flexibility.
  `submit` throws a clear `StateError` if `model`/`schema` are missing.
- `ChatController` — added an `isStreaming` getter (`status == ChatStatus.streaming`) for
  consistency with `CompletionController` and `ObjectStreamController`.
- `ChatController` and `CompletionController` now surface streaming errors. Errors raised during a
  `streamText` run arrive on the full event stream rather than the text stream; both controllers
  now watch it, so `error`/`onError` (and `ChatStatus.error`) fire on streaming failures, not just
  setup failures. Subscriptions are cleaned up on `stop`/`clear`/`dispose`.

### Tests

- Added the package's first test suite: **133 tests** (controller + widget) covering state
  transitions, `streamingContent`, `append`/`reload`/`clear`/`stop`, `onFinish`/`onError`,
  `isStreaming`, `ObjectStreamController.submit`/`bind`, and a `testWidgets` pass for every widget.
  **99.5%** line coverage.

### Fixes

- **`PressableScale`** no longer throws when disposed after being built under reduced motion. Its
  animation controller is now created in `initState` instead of lazily in `build`, so tearing the
  widget down (when it never built the animated path) no longer constructs a `Ticker` against a
  defunct element ("Looking up a deactivated widget's ancestor is unsafe").

## 1.1.0

- Bumped `ai_sdk_dart` constraint to `^1.1.0` to pick up `timeout`, `onAbort`, and all other 1.1.0 core improvements.
- No controller-level behaviour changes; version aligned with the rest of the monorepo.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Package renamed from `ai_sdk_flutter` → `ai_sdk_flutter_ui` to avoid conflicts with existing pub.dev packages. Depends on `ai_sdk_dart` 1.0.0.

- `ChatController` — manages a chat message list, streams assistant replies, handles optimistic UI updates. Implements `Listenable` for use with `ListenableBuilder`.
- `CompletionController` — single-turn text completion with streaming and status tracking.
- `ObjectStreamController<T>` — streams partial structured objects, providing live partial updates as JSON arrives.
- Full hook parity with Vercel AI SDK v6 React hooks: `append`, `reload`, `clear` / `reset`, `isStreaming`, `onFinish`, `onError`.

---

## 0.2.0

- Initial release.
- `ChatController` — manages a chat message list, streams assistant replies, handles optimistic UI updates.
- `CompletionController` — single-turn text completion with streaming support.
- `ObjectStreamController` — streams partial structured objects with live UI updates.
- Full hook parity: `append`, `reload`, `clear`/`reset`, `isStreaming`, `onFinish`, `onError`.
