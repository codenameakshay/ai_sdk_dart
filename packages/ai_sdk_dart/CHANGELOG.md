## 4.0.0

- **Security fix: a tool made with the constructor `Tool()` ignored its `needsApproval`**, and could
  run without asking the user. In every version up to 3.3.1. This affects you only if you make a
  tool with `Tool(...)`, or with a subclass of it, and give it a `needsApproval` (or
  `needsApprovalDynamic` without `approvalPolicy`) and an `executeDynamic`. Tools from `tool()`,
  `toolWithContext()` and `dynamicTool()` always asked, and so did tools with
  `ToolApprovalPolicy.always`. What to do: update, or make the tool with `tool()`. `execute` of the
  constructor works now too.
- **Security fix: one approval could run a repeated call again.** When the model made the same call
  with the same id and arguments once more in a run, it ran without a new question. In every version
  up to 3.3.1. This affects you only if you pass `toolApprovalResponses` to `generateText`,
  `streamText`, or `generate` and `stream` of a `ToolLoopAgent`. `ToolLoopAgent.resume` and `ai_sdk_server`
  always asked again, and so do the chat widgets since 3.0.0. What to do: update. One answer is now
  for one call.
- **Changed: `generateObject` and `streamObject` try a failed request again**, up to 2 times, as
  `generateText` does. After the last try they throw an `AiRetryError`. What to do: if you catch
  `AiApiCallError` there, also catch `AiRetryError` and read its `lastError`. `maxRetries: 0` turns
  the tries off.
- **Changed: `ai_sdk_dart` exports the types of its own API**, such as `LanguageModelV4` and the
  types for approvals. What to do: if the analyzer now calls an import of `ai_sdk_provider`
  unnecessary, remove it, or run `dart fix --apply`.
- Added `stopOnToolWithoutExecute` to `generateText`, `streamText` and `ToolLoopAgent`. With true, a
  run stops when the model calls a tool without `execute`, so that your app can run it and send the
  result back. The default is false, and nothing changes.
- The events of `onToolExecutionEnd` have `toolResult`, the result that the model gets. It is null
  for a call that was cancelled or timed out.
- `streamText` sends the result of a tool as soon as the earlier calls of the step are done, and no
  longer only after the whole step.
- Added `ToolApprovalReplay.fromResponse` and `answer(approved: ...)` for a request, and
  [`example/approval_cli.dart`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_dart/example/approval_cli.dart),
  which asks on the terminal before a tool runs. `example/ask_in_tool.dart` asks inside a tool.
- Added to `MockLanguageModelV4`: `delay`, to try a Stop button and time limits, and `respond`, to
  choose the answer from the prompt.
- Changed: the text of an error says more, for your log: see `ai_sdk_provider` 4.0.0. The text of
  `SchemaValidationException` has the path and the message of the first 5 issues, without the input
  values. The model and the user still get the short text.
- Changed: when a tool throws an error of this SDK, its text for the model, the user and the saved
  chat is one line of at most 500 characters. The page of a failed server came whole before.
- Fixed: the text of a `SchemaValidationException` could have an input value, such as an email
  address, and the model could read the path of a schema file.
- Fixed: `text` of `streamText` was empty when the provider left out the end of a text block.
- Fixed: a cancel between two tries is an `AiOperationCancelledError`, and leaves no timer that
  keeps a program open.
- Fixed: `ToolLoopAgent.resume` with a total time limit always fails as timed out, not sometimes as
  cancelled.
- Fixed: when a validator refuses the input of a tool, the model reads which fields are wrong and
  why.
- Fixed: `Output.choice` reads an answer between Markdown fences.
- Fixed: `extractReasoningMiddleware` takes every reasoning block out of a text, not only the first.
- Fixed: `simulateStreamingMiddleware` gives the input of a tool call as JSON.
- Docs: every public member has an API comment. Wrong ones are corrected, such as the one of
  `never`, which turns `maxSteps` off.
- The major version is for the move of the Flutter packages to `material_ui`: there is no breaking
  API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- Added `responses` to `MockLanguageModelV4`: one answer for each call, so that a mock can play
  a tool loop.
- Ships a skill for coding assistants, `ai-sdk-dart-basics`: keys, `maxSteps`, approval, model
  ids and tests. Install it with `dart run skills@ get --all --agent claude`, or name another
  assistant.
- Docs: a new README that starts with examples that run without a key, and guides for
  [moving from `google_generative_ai`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/moving-from-google-generative-ai.md)
  and for [choosing a package](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/choosing-a-package.md).
- Docs: the examples use models that are still served, and the `rerank` example calls the right
  method, `cohere.rerank`.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- Isolated `extractReasoningMiddleware` parser buffers and reasoning lifecycles per text ID.
  Interleaved IDs can no longer combine tag fragments or steal one another's text/reasoning.
  Extracted reasoning IDs use a per-stream namespace to avoid collisions with native reasoning
  and nested middleware.
- Kept partial reasoning tags across unrelated stream parts, including raw chunks and sources.
  Only the matching text-end, stream finish/error, or EOF resolves pending fragments. Delta-only
  text streams get a matching start; open reasoning and text lifecycles close before finish.
- Assembled streamed text content in delta-arrival order instead of text-end order. Interleaved
  text can occupy multiple contiguous content parts so final `text`, `textStream`, and the text
  projection of `content` agree for a single step; per-ID provider metadata is retained.
  Structured output previews use the same delta order as final output.

- Added `ModelMessage.text`, which returns a message's plain text: `content`, or its text parts
  joined in order. Reasoning, tool, file, and source parts are excluded.
- Fixed `extractReasoningMiddleware` streaming when one text delta holds a whole
  `<think>...</think>` block, several blocks, or a close tag followed by a new open tag. The
  answer text after the close tag is no longer emitted as reasoning.
- Fixed `extractReasoningMiddleware` to close an open reasoning section at stream finish or EOF,
  including when no reasoning text remains buffered.
- Fixed `extractReasoningMiddleware` streaming dropping text after a closing reasoning tag from
  the final `text` and `content`. Buffered text now keeps the upstream text part id, and text
  parts the source leaves open, including empty parts, are closed before the stream finishes.

---

## 3.0.0

- Added v3 instruction precedence, canonical lifecycle callbacks, per-step result semantics,
  generated-only response history, and typed body inclusion.
- Separated embedding request batch limits from concurrency and added result validation for
  cardinality, indexes, dimensions, and finite values.
- Clarified structured streaming previews and final-output validation; operation failures now
  settle exposed result surfaces consistently.
- Fixed cancellation settlement, validation before approval side effects, typed tool choice,
  per-step array previews, typed array results, nullable JSON, and inclusion of newly
  executed approval results in response history.

---

## 2.0.0

- Migrated generation, streaming, middleware, mocks, and tools to the V4
  language-model contract.
- Added scoped total/step/chunk/tool timeouts, provider-backed cancellation,
  stable `runtimeContext`/`telemetry` names, explicit approval policies, and
  machine-readable structured-stream benchmarks.
- Tools now execute only after a complete validated stream tool call, not when
  its input stream ends.

### Error Corrections

- `withRetry` now throws `AiRetryError` after retryable provider failures
  exhaust the configured retry count, including the ordered `errors` history.
  Cancellation, timeout-budget exhaustion, and non-retryable failures retain
  their existing error types.
- Removed the unsupported `AiToolCallRepairError` and `AiDownloadError` types;
  the SDK has no tool-call repair callback or downloader subsystem that could
  throw them.

---

## 1.2.0

### Errors

- Provider HTTP failures now surface as a typed **`AiApiCallError`** carrying the provider's
  `message` / `type` / `code` / `statusCode` (and the raw response body), instead of a raw
  `DioException`. The `AiSdkError` hierarchy was relocated into `ai_sdk_provider` so all provider
  packages can throw it; `ai_sdk_dart`'s public surface is unchanged via a re-export shim, and
  existing `import`s keep working.

### Bug Fixes

- **`onAbort` now interrupts streaming.** Cancelling the `CancellationToken` during a `streamText`
  run stops the read loop immediately, instead of firing the callback while the underlying stream
  kept draining to completion.
- **`stopWhen` can extend the tool loop past `maxSteps`.** Custom stop conditions are now the
  authoritative loop terminator: a higher `stepCountIs(...)` (or any custom condition) is honored
  even when `maxSteps` alone would have stopped earlier, matching Vercel AI SDK v6 semantics. A
  1000-step safety cap still backstops runaway loops.

### Removed (breaking for the unused video API)

- **`generateVideo`**, **`AiNoVideoGeneratedError`**, the provider registry's video model category,
  and the `mockVideoModelV1` test helper. No provider ever implemented `VideoModelV1` (also removed
  from `ai_sdk_provider`), so this API could not be exercised. If you referenced any of these
  symbols, delete the reference — there was no working code path behind them.

### Internal

- Extracted a shared tool-loop run policy (`resolveStopConditions`, `resolveStepBudget`,
  `shouldStopAfterStep`) and a `completeIfPending` fan-out helper, de-duplicating `generateText`
  and `streamText`. No public API change.

### Coverage

- `ai_sdk_dart` now has **100%** line coverage of `lib/`.

---

## 1.1.0

### New APIs

- **`embedMany()`** — batch embedding that fans out to the provider's `doEmbed` in configurable chunks, with merged usage stats.
- **`wrapEmbeddingModel()`** — middleware pipeline for embedding models, mirroring `wrapLanguageModel` for language models.
- **`customProvider()`** — on-the-fly provider construction from plain model-factory maps without a full `createProviderRegistry` setup.
- **`onAbort` callback in `streamText`** — fires synchronously when the caller's `CancellationToken` is cancelled, enabling graceful cleanup.
- **`timeout` parameter** — `Duration?` timeout added to `generateText`, `streamText`, `generateObject`, `streamObject`, `embed`, `embedMany`, `generateImage`, `generateSpeech`, `transcribe`, `rerank`. Wraps each underlying model call with `Future.timeout`.
- **`smoothStream` `delayInMs` option** — `smoothStream(delayInMs: 20)` adds per-chunk delay; `experimentalTransform` type is now `Stream<String> Function(Stream<String>)` (async), enabling arbitrary async transforms.
- **`generateObject` / `streamObject` pass `outputSchema`** — `LanguageModelV3CallOptions.outputSchema` is now set to `schema.jsonSchema` so providers that support native structured output (e.g. OpenAI `response_format: json_schema`) use it automatically.

### New Error Types

- `AiToolCallRepairError` — thrown when a tool-call repair attempt fails.
- `AiNoImageGeneratedError` — thrown when `generateImage` receives no image content.
- `AiNoVideoGeneratedError` — thrown when `generateVideo` receives no video content.
- `AiNoSpeechGeneratedError` — thrown when `generateSpeech` receives no speech content.
- `AiNoTranscriptGeneratedError` — thrown when `transcribe` receives no transcript.
- `AiRetryError` — wraps the list of errors from all exhausted retry attempts.
- `AiDownloadError` — thrown when an attachment download fails.

### Registry Expansion

- `createProviderRegistry` now supports 6 model categories: language, embedding, image, speech, transcription, and rerank models (previously language + embedding only).
- `RegistrableProvider` exposes `imageModelFactory`, `speechModelFactory`, `transcriptionModelFactory`, and `rerankModelFactory` factories.

### Testing Utilities

- `MockEmbeddingModelV3` — fake embedding model for conformance tests, mirroring `MockLanguageModelV2`.

### Bug Fixes

- **`pruneMessages`** — removed duplicate messages that were incorrectly appended in multi-step loops when `messages` was pre-populated; semantics now match Vercel AI SDK v6.

### New Provider Packages

- **`ai_sdk_azure`** — Azure OpenAI provider (`AzureOpenAIProvider`). Language models and embeddings via Azure-hosted deployments; configurable `endpoint`, `apiKey`, and `apiVersion`.
- **`ai_sdk_cohere`** — Cohere provider (`cohere`). Language models, text embeddings, and reranking (Command R, Command R+, embed-english-v3.0, rerank-english-v3.0).
- **`ai_sdk_groq`** — Groq provider (`groq`). Ultra-low latency inference for Llama, Mixtral, Gemma, and other Groq-hosted models.
- **`ai_sdk_mistral`** — Mistral AI provider (`mistral`). Language models and embeddings (Mistral Large, Mistral Small, Codestral, mistral-embed).
- **`ai_sdk_ollama`** — Ollama provider (`ollama`). Local inference for any model pulled via Ollama; no API key required.

### Test Count

- 562+ tests covering all public APIs, conformance cases, and new features.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Package renamed from `ai` → `ai_sdk_dart` to avoid conflicts with existing pub.dev packages.

### Core APIs
- `generateText` / `streamText` with full v6 result parity — text, finishReason, usage, steps, toolCalls, toolResults, reasoning, sources, files, providerMetadata, request/response envelopes.
- `generateObject` / `streamObject` with `Output.text/object/array/choice/json` API.
- `embed` / `embedMany` with `cosineSimilarity`.
- `generateImage`, `generateSpeech`, `transcribe`, `rerank`.

### Agentic Tools
- Multi-step tool loop with `maxSteps`, `stopConditions`, and `prepareStep`.
- Typed tool definitions (`tool<INPUT, OUTPUT>`, `dynamicTool`, `Schema<T>`).
- Tool choice controls (`ToolChoiceAuto`, `ToolChoiceRequired`, `ToolChoiceNone`, `ToolChoiceSpecific`).
- Tool approval flow (`needsApproval`) and `ToolLoopAgent` for autonomous agentic loops.

### Middleware & Registry
- Middleware system: `wrapLanguageModel`, `extractReasoningMiddleware`, `extractJsonMiddleware`, `simulateStreamingMiddleware`, `defaultSettingsMiddleware`, `addToolInputExamplesMiddleware`.
- `createProviderRegistry` — resolve models by `'provider:modelId'` string at runtime.

### Streaming
- `smoothStream` / `experimentalTransform` stream transform hooks.
- Full `fullStream` event taxonomy — 22 typed `StreamTextEvent` subtypes.
- Lifecycle callbacks: `onFinish`, `onStepFinish`, `onChunk`, `onError`, `experimentalOnStart`, `experimentalOnStepStart`.

### Other
- Complete `AiSdkError` sealed class hierarchy.
- Utilities: `generateId`, `createIdGenerator`, `simulateReadableStream`.
- 230-test conformance suite covering all public APIs and provider wire formats.

---

## 0.2.0

- Initial release.
- `generateText` / `streamText` with full v6 result parity (text, finishReason, usage, steps, toolCalls, toolResults, reasoning, sources, files, providerMetadata, request/response envelopes).
- `generateObject` / `streamObject` with `Output.text/object/array/choice/json` API.
- Multi-step tool loop with `maxSteps`, `stopWhen`, and `prepareStep`.
- Typed tool definitions (`tool<INPUT, OUTPUT>`, `dynamicTool`, `Schema<T>`).
- Tool choice controls (`ToolChoiceAuto`, `ToolChoiceRequired`, `ToolChoiceNone`, `ToolChoiceSpecific`).
- Tool approval flow (`needsApproval`).
- `ToolLoopAgent` for autonomous agentic loops.
- Middleware system (`wrapLanguageModel`, `extractReasoningMiddleware`, `extractJsonMiddleware`, `simulateStreamingMiddleware`, `defaultSettingsMiddleware`, `addToolInputExamplesMiddleware`).
- `embed` / `embedMany` with `cosineSimilarity`.
- `generateImage`, `generateSpeech`, `transcribe`, `rerank` interfaces.
- `createProviderRegistry` for multi-provider model lookup.
- `smoothStream` / `experimentalTransform` stream transform hooks.
- Full `fullStream` event taxonomy (`StreamTextEvent` hierarchy).
- Lifecycle callbacks: `onFinish`, `onStepFinish`, `onChunk`, `onError`, `experimentalOnStart`, `experimentalOnStepStart`, `experimentalOnToolCallStart`, `experimentalOnToolCallFinish`.
- Complete error type hierarchy (`AiSdkError` subclasses).
- Utility functions: `generateId`, `createIdGenerator`, `simulateReadableStream`.
