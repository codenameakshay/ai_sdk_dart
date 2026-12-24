## 4.0.0

- Added `body` to `RemoteConversationTransport`: it adds fields to the body of a request, such as a
  chat id. Send an `id` only for chats that had it from their first message.
- Added `statusCode` and `serverText`, the server's sentence for the user, to
  `RemoteProtocolException`, and `isRemoteConnectionError`, for a connection that failed.
- Fixed: a tool result that is a string showed in quotes in a chat with a server. Its `outputKind`
  is now `text`.
- Fixed: a name in `headers` or `authHeaders` with other capitals, such as `Content-Type`, could
  replace a header of the protocol, and the server refused the request.
- Fixed: when a server answered a denied approval with an error (because the call may have run
  before), the next request sent it back as denied instead of keeping the server's error result.
- Docs: the exceptions are documented in full.
- The major version is for the move of the Flutter packages to `material_ui`: there is no breaking
  API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- Fixed: a frame field of the wrong type, such as a numeric `messageId`, is now a
  `RemoteProtocolException`. It was a `TypeError`.
- Fixed: `dispose()` during a running stream ends that stream without an error. A stream that
  still waits for its response ends with a `RemoteCancelledException`.
- Docs: a clearer README, and dartdoc for the main public API.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Added the optional Vercel AI UI-message stream transport and typed reducer.
- Added strict SSE framing, cancellation, authentication hooks, and unknown
  event preservation.
- Added validated UIMessage request conversion, per-request aborts, terminal
  finish enforcement, and pinned AI SDK reference-server coverage.
- Preserve existing assistant content and prior tool results when a continuation
  reuses the same message ID.
- The JS reference backend now assigns distinct assistant IDs per turn and
  survives clients aborting partial request bodies.
