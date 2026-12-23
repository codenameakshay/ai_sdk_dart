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

- Fixed: a tool now runs when the provider sends no text for its arguments, through the fixes
  in `ai_sdk_openai_compatible` and `ai_sdk_openai`. Not seen live with Azure.
- Chat Completions: `max_completion_tokens` in `providerOptions['azure']` now replaces
  `max_tokens`, which reasoning deployments reject. `maxOutputTokens` is still sent as
  `max_tokens`.
- Chat Completions adds a warning when you set `reasoning` or `topK`, because it does not send
  them.
- Responses keeps the call's reasoning effort when provider options add other `reasoning`
  fields, and accepts the camelCase `reasoningEffort` and `reasoningSummary`.
- Streamed Responses tool arguments are kept when the final event leaves them out, and
  Responses streams report their warnings on the stream result too.
- Settings are never adjusted to the model, because a deployment name does not say which model
  it runs. The README explains what to set for GPT-5 and later deployments.
- Not tested against the live API.
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Added Azure's v1 Responses API endpoint alongside Chat Completions, using deployment IDs as
  the model and Azure credential headers.
- Retain the dated `api-version` endpoint for Azure Chat Completions and embeddings.

---

## 2.0.0

- Migrated Azure chat models to the shared V4 language-model contract,
  including unified tools, response formats, lifecycle metadata, and nested
  usage.

---

## 1.2.0

- Rebuilt on the shared **`ai_sdk_openai_compatible`** base. Azure deployments now get real
  **tool use**, **multimodal image input**, and native **`response_format` JSON-schema** output
  (previously text + streaming only). The Azure `api-version` query parameter and `api-key` auth
  scheme are supplied through the shared config.
- **Errors:** non-2xx responses now surface as a typed **`AiApiCallError`** (via the shared base).
- Now requires `ai_sdk_openai_compatible ^1.2.0`.
- **100%** line coverage.

---

## 1.1.0

- Bumped `ai_sdk_provider` constraint to `^1.1.0`.
- Version aligned with the rest of the monorepo.

## 1.0.0

First stable release.

- `azureOpenAI(deploymentId)` factory — create language model instances for Azure-hosted OpenAI models.
- `azureOpenAIEmbedding(deploymentId)` — text embedding models via Azure OpenAI.
- Configurable `resourceName`, `apiVersion`, and `apiKey`.
- Full SSE streaming with tool call delta accumulation.
- Tool choice mapping: auto / required / none / specific.
- `response_format` structured output forwarding.
