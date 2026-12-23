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

- **OpenAI shuts down models in January 2027.** `gpt-4o`, `gpt-4o-mini`, `gpt-4.1` and
  `gpt-4.1-mini` end on January 14. OpenAI names `gpt-6-luna` as the replacement: use it with
  `openai.responses('gpt-6-luna')`. Every `/v1/audio/speech` model ends on January 6.
  `openai.speech` then works only with another server that has this endpoint. `google.speech`
  in `ai_sdk_google` is an alternative.
- **Fixed: tool calls without argument text.** In 3.1.0 the tool never ran when the provider
  sent no text for its arguments. Seen live only with Claude, not with OpenAI. The fix covers
  Responses here, and Chat Completions through `ai_sdk_openai_compatible`.
- **Behavior change: settings that OpenAI's reasoning models reject are dropped or mapped**,
  with an entry in `result.warnings` for each one, instead of failing. On the o-series,
  GPT-5 and later, this covers unsupported `reasoning` levels, the penalties, and
  `temperature` and `topP` while the model reasons. On GPT-6 and later it also covers stop
  sequences. Values in `providerOptions['openai']` are still sent.
- **Behavior change: on Chat Completions, reasoning is turned off when a model can call tools
  there only without it.** The result has a warning. Use `openai.responses(modelId)` to
  reason with tools.
- `reasoningSummary` is left out of Chat Completions requests to OpenAI, with a warning. Only
  the Responses API returns summaries. `topK` also adds a warning on Chat Completions.
- Responses accepts the camelCase `reasoningEffort` and `reasoningSummary` provider options,
  and keeps the call's effort when provider options add other `reasoning` fields.
- Responses streams keep tool arguments when the final event leaves them out, and report their
  warnings on the stream result too.
- Image generation: `response_format` is never sent to OpenAI, whose image models reject it,
  `mediaType` is the format that the API returned instead of always `image/png`, and ignored
  `aspectRatio`, `seed`, input images and masks add warnings to the model result.
- Transcription: `gpt-transcribe` gets `language` in the form it accepts, and list options
  such as `languages` and `keywords` work.
- Speech: the `alloy` voice is sent to OpenAI when you set none, because OpenAI requires one.
- An error for a missing or retired model now also says where to find a replacement, and a
  Chat Completions error asking for `v1/responses` points to `openai.responses(modelId)`. The
  API's own message comes first.
- The Chat Completions warning for GPT-6 models now covers later generations too.
- Not tested against the live API. These changes follow OpenAI's documentation.
- Docs: a clearer README, and examples with models that are still served.
- Docs: the dartdoc of `apiKey` said that the key defaults to an environment variable. It does
  not: only a key compiled in with `--define` or `--dart-define` is read.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- Chat Completions models for `gpt-6*` IDs now add a `compatibility` warning
  that points to `openai.responses(modelId)`.
- Preserve that compatibility warning when a streamed response also contains
  provider warnings.

---

## 3.0.0

- Added the OpenAI Responses API language model with streaming, reasoning, hosted tools, and validated function/tool continuation history.
- Added Files and Batches clients with request lifecycle handling and runnable examples.
- Added multipart media serialization, cancellation/error coverage, and terminal handling for Responses streams.


---

## 2.0.0

- Migrated chat language models to the V4 provider contract and added
  provider-neutral reasoning controls, structured response formats, nested
  usage, and in-flight request cancellation through the shared base.
- **Fixed:** streaming and non-streaming reasoning/thinking is now surfaced
  (via the shared `ai_sdk_openai_compatible` base). When an OpenAI-compatible
  endpoint returns reasoning deltas (`reasoning_content` / `reasoning` /
  `thinking`), they are emitted as reasoning parts, so `streamText`'s
  `fullStream` reasoning events, `result.reasoning`, and
  `generateText(...).reasoning` are populated. Fixes #3.

## 1.2.0

- Refactored onto the shared **`ai_sdk_openai_compatible`** base. The OpenAI Chat Completions wire
  format (multimodal content parts, `tools` / `tool_choice`, `response_format` JSON schema, SSE
  streaming + usage, non-streaming tool-call parsing) now lives in one place that the OpenAI
  provider configures. No public API or behavior change.
- **Errors:** non-2xx responses on the embeddings / image / speech / transcription endpoints (and
  chat, via the shared base) now throw a typed **`AiApiCallError`** instead of a raw `DioException`.
- **Fixed:** no longer sends `response_format` when generating images with `gpt-image-1` (the model
  rejects the parameter with a 400).
- Now requires `ai_sdk_openai_compatible ^1.2.0`.
- **100%** line coverage.

---

## 1.1.0

### New Features

- **`OpenAILanguageModelOptions`** — typed options class for OpenAI-specific call settings.
  - `reasoningEffort` — `'low' | 'medium' | 'high'` passed as `reasoning_effort` in the request body (for `o1`, `o3`, `o4-mini` reasoning models).
  - `reasoningSummary` — `'auto' | 'concise' | 'detailed'` passed as `reasoning_summary`.
  - Pass via `providerOptions: {'openai': options.toMap()}` or directly as snake_case keys.
- **Native structured output (`response_format: json_schema`)** — when `LanguageModelV3CallOptions.outputSchema` is set (automatically set by `generateObject` / `streamObject`), the provider sends `response_format: {type: 'json_schema', json_schema: {name: 'response', schema: ..., strict: true}}` instead of relying solely on system-prompt instructions.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Depends on `ai_sdk_dart` 1.0.0.

- `openai('gpt-4.1-mini')` factory — create language model instances for any OpenAI-compatible endpoint.
- `openaiEmbedding(modelId)` — text embedding models (text-embedding-3-small / large).
- `openaiImage(modelId)` — image generation (DALL-E 3).
- Full SSE streaming with tool call delta accumulation.
- `stream_options: {include_usage: true}` for streaming usage reporting.
- Tool choice mapping: auto / required / none / specific.
- Strict tool schema forwarding (`strict: true`).
- Extended thinking passthrough via provider metadata.
- Source, file content, and raw finish reason forwarding.
- Configurable `baseUrl` for Azure OpenAI and compatible endpoints.

---

## 0.2.0

- Initial release.
- `openai(modelId)` factory for language model instances.
- `openaiEmbedding(modelId)` factory for embedding model instances.
- `openaiImage(modelId)` factory for image generation model instances.
- Full SSE streaming with tool call accumulation.
- Tool choice mapping (`auto` / `required` / `none` / specific tool).
- Strict tool schema forwarding (`strict: true`).
- Source and file content extraction from responses.
- Provider metadata and raw finish reason forwarding.
