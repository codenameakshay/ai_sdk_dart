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
