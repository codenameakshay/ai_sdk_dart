## 3.2.0 - 2026-12-23

- No code changes.
- Documented the main public API.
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
