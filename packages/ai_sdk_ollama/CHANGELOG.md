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
- Not tested against a real Ollama server.
- Docs: a clearer README, and examples with models that are still served.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Decode fragmented NDJSON safely and surface Ollama error lines received after
  streaming has started.
- Canceled active streams close cleanly; premature EOF is typed, and non-text
  tool-result content fails before dispatch instead of being discarded.


---

## 2.0.0

- Migrated Ollama language generation and streaming to the V4 contract,
  including complete tool calls, metadata, raw chunks, and nested usage.
- Added abort-signal cancellation for in-flight requests.

---

## 1.2.0

- Added **tool use** and **multimodal image input** to the Ollama implementation, and fixed
  prompt / completion **usage token** reporting.
- **Errors:** non-2xx API responses now throw a typed **`AiApiCallError`** (carrying Ollama's
  `error` string and the `statusCode`) instead of a raw `DioException`.

---

## 1.1.0

- Bumped `ai_sdk_provider` constraint to `^1.1.0`.
- Version aligned with the rest of the monorepo.

## 1.0.0

First stable release.

- `ollama(modelId)` factory — create language model instances for locally-running Ollama models.
- `ollamaEmbedding(modelId)` — text embedding models via Ollama.
- Full SSE streaming via Ollama's OpenAI-compatible `/api/chat` endpoint.
- Tool call support for models that support function calling.
- Configurable `baseUrl` (default `http://localhost:11434`).
