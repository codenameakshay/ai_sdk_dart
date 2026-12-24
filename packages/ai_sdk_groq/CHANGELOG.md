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

- Fixed: a tool now runs when the provider sends no text for its arguments, through the fix in
  `ai_sdk_openai_compatible`. Not seen live with this provider. No other code changes.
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

- Inherits the shared adapter's trailing-usage handling, schema-free JSON mode,
  and active-stream cancellation behavior.


---

## 2.0.0

- Migrated Groq chat models to the shared V4 language-model contract,
  including unified tools, response formats, lifecycle metadata, and nested
  usage.

---

## 1.2.0

- Rebuilt on the shared **`ai_sdk_openai_compatible`** base; Groq models now get real **tool use**
  and **multimodal image input** in addition to streaming + usage reporting.
- **Errors:** non-2xx responses now surface as a typed **`AiApiCallError`** (via the shared base).
- Now requires `ai_sdk_openai_compatible ^1.2.0`.
- **100%** line coverage.

---

## 1.1.0

- Bumped `ai_sdk_provider` constraint to `^1.1.0`.
- Version aligned with the rest of the monorepo.

## 1.0.0

First stable release.

- `groq(modelId)` factory — create language model instances for Groq-hosted models (Llama, Mixtral, Gemma, etc.).
- Full SSE streaming via Groq's OpenAI-compatible API.
- Tool call support with delta accumulation.
- `stream_options: {include_usage: true}` for streaming usage reporting.
- Configurable `apiKey` and `baseUrl`.
