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

- **Fixed: tool calls without argument text.** In 3.1.0 the tool never ran when the provider
  sent no text for its arguments, streamed or not. Seen live only with Claude, which has its
  own adapter.
- Not tested against the live API.
- Docs: a clearer README, and examples with models that are still served.
- Docs: the dartdoc of `apiKey` said that the key defaults to an environment variable. It does
  not: only a key compiled in with `--define` or `--dart-define` is read.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Decode fragmented NDJSON responses and detach cancellation observers when
  request serialization fails.
- Canceled active streams close cleanly; premature EOF is reported as a typed
  truncation error.


---

## 2.0.0

- Migrated Cohere streaming to explicit V4 text and tool-input lifecycle parts
  with one complete tool call and reliable message-end finalization.
- Added abort-signal cancellation for in-flight requests.

---

## 1.2.0

- Added **tool use** and **multimodal image input** to the Cohere v2 implementation. Cohere uses a
  bespoke wire format rather than the OpenAI Chat Completions one, so these were implemented
  natively rather than via `ai_sdk_openai_compatible`.
- **Errors:** non-2xx API responses now throw a typed **`AiApiCallError`** (carrying Cohere's error
  `message` and the `statusCode`) instead of a raw `DioException`.

---

## 1.1.0

- Bumped `ai_sdk_provider` constraint to `^1.1.0`.
- Version aligned with the rest of the monorepo.

## 1.0.0

First stable release.

- `cohere(modelId)` factory — create language model instances (Command R, Command R+, etc.).
- `cohereEmbedding(modelId)` — text embedding models (embed-english-v3.0, etc.).
- `cohereRerank(modelId)` — reranking models (rerank-english-v3.0, etc.).
- Full streaming via Cohere Chat API.
- Tool use support with Cohere tool definitions.
- Source and document grounding forwarding.
