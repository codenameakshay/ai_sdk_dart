## 4.0.0

- No code changes. Released with the other AI SDK Dart packages at 4.0.0; sibling constraints now
  require `^4.0.0`. The major version is for the move of the Flutter packages to `material_ui`:
  there is no breaking API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- No code changes.
- Docs: a clearer README, and dartdoc for the main public API.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Add optional local Draft 7 and 2020-12 runtime validation for AI SDK Dart.
- Reject remote references, unsupported dialects, and out-of-bounds JSON trees.
- Enforce `maxNodes` before traversing additional siblings so broad inputs cannot exceed the configured work bound.
