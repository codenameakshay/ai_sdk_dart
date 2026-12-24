## 4.0.0

- Changed: the text of an error says more, for your log. `AiRetryError` has the number of attempts
  and the last error, `AiApiCallError` has the status, and `AiNoObjectGeneratedError`,
  `AiNoImageGeneratedError`, `AiNoSpeechGeneratedError` and `AiNoTranscriptGeneratedError` have the
  cause. The text is one line with a limit. It leaves out what the model wrote, and the password,
  the query and the fragment of a URL, where a key can be. `message` and the other fields
  are the same. What to do: if you compare the text of an error, read its fields instead.
- The major version is for the move of the Flutter packages to `material_ui`: there is no breaking
  API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1.

---

## 3.3.0

- Added `parseToolArguments`, which adapters use to read a tool call's arguments. Blank text
  gives an empty map.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0.

---

## 3.0.0

- Added canonical `AbortSignal` observation and shared Dio cancellation scopes for provider
  request lifetimes.
- Added embedding batch-size and parallel-call capability declarations for bounded `embedMany`
  requests with stable result order.
- Added lifecycle and cancellation conformance coverage for request setup, streaming, and disposal.

---

## 2.0.0

- **Breaking:** replaced the language-model V3 seam with `LanguageModelV4` and
  removed the obsolete V3 language-model paths.
- Added unified typed tools, response formats, reasoning controls, abort
  signals, supported URLs, structured warnings, request/response metadata,
  nested token usage, and the complete V4 stream lifecycle.

---

## 1.2.0

### Error hierarchy

- The full `AiSdkError` hierarchy now lives here (relocated from `ai_sdk_dart`) so that every
  provider package — which depends on `ai_sdk_provider`, not `ai_sdk_dart` — can throw the same
  typed errors. `ai_sdk_dart` re-exports the hierarchy, so its public surface is unchanged.
- **`AiApiCallError`** is enriched with `statusCode`, `url`, `responseBody`, `responseHeaders`,
  `type`, `code`, `isRetryable`, and `cause`, plus an `AiApiCallError.fromResponse(...)` factory
  that tolerantly parses each provider's error-body shape (OpenAI/Groq/Mistral, Anthropic, Google,
  Cohere, Ollama). The original positional-message constructor stays `const` and backward-compatible.

### Removed

- **`VideoModelV1`** and its `VideoModelV1CallOptions` / `VideoModelV1GenerateResult` types. No
  provider ever implemented video generation, so the interface was dead surface area. The matching
  `generateVideo` entry point was removed from `ai_sdk_dart` in the same release.

---

## 1.1.0

- **`LanguageModelV3CallOptions.outputSchema`** — new optional `Map<String, dynamic>?` field. When non-null, providers that support native structured output (e.g. OpenAI `response_format: json_schema`) should use it to request schema-validated responses directly from the model API.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Defines the provider interface contract for all AI SDK Dart providers.

- `LanguageModelV3` — `doGenerate` / `doStream` interface.
- `EmbeddingModelV2<VALUE>` — `doEmbed` interface.
- `ImageModelV3` — `doGenerate` interface.
- `SpeechModelV1` — `doGenerate` interface.
- `TranscriptionModelV1` — `doGenerate` interface.
- `RerankModelV1` — `doRerank` interface.
- Full `LanguageModelV3StreamPart` sealed class hierarchy (text, tool call, reasoning, source, file, finish, error parts).
- `LanguageModelV3CallOptions` with all v6 call-time options.
- `LanguageModelV3GenerateResult` and `LanguageModelV3StreamResult`.
- Shared types: `JsonValue`, `ProviderMetadata`, content parts, finish reasons, tool definitions, usage.

---

## 0.2.0

- Initial release.
- `LanguageModelV3` interface with `doGenerate` / `doStream`.
- `EmbeddingModelV2<VALUE>` interface with `doEmbed`.
- `ImageModelV3` interface with `doGenerate`.
- `SpeechModelV1` interface with `doGenerate`.
- `TranscriptionModelV1` interface with `doGenerate`.
- `RerankModelV1` interface with `doRerank`.
- Full `LanguageModelV3StreamPart` sealed class hierarchy.
- `LanguageModelV3CallOptions` with all v6 call-time options.
- `LanguageModelV3GenerateResult` and `LanguageModelV3StreamResult`.
- Shared types: `JsonValue`, `ProviderMetadata`, content parts, finish reasons, tool definitions.
