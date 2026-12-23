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
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example.

---

## 3.1.0

- Added `OpenAICompatibleConfig.warnings`, which the chat model adds ahead of
  provider-returned warnings on every result.

---

## 3.0.0

- Send schema-free JSON mode when requested and retain usage reported after the
  choice terminal event.
- Abort canceled stream consumers and report EOF before the protocol terminal
  as a typed truncation error.


---

## 2.0.0

- **Breaking:** migrated the shared language model to the V4 provider contract
  with unified tools, typed response formats, nested usage, and full stream
  lifecycle events.
- Mapped cached prompt tokens into the nested input-token usage breakdown for
  OpenAI-compatible providers.
- Abort signals now cancel live Dio requests and surface a typed cancellation
  error; streamed warnings are normalized into structured warning types.
- Provider-managed authentication headers now take precedence over per-call
  headers; custom non-conflicting headers are still forwarded.
- **Fixed:** the streaming (`doStream`) and non-streaming (`doGenerate`) paths
  now surface model reasoning/thinking. Streaming `delta` reasoning is emitted
  as `StreamPartReasoningDelta`, and non-streaming `message` reasoning as a
  `LanguageModelV4ReasoningPart`, so `streamText(...).fullStream` /
  `result.reasoning` and `generateText(...).reasoning` are populated when the
  provider returns it. Previously reasoning was silently dropped.
- **New:** `OpenAICompatibleConfig.reasoningKeys` — the response field names
  checked (in order) for reasoning text. Defaults to
  `['reasoning_content', 'reasoning', 'thinking']`, covering DeepSeek
  (`reasoning_content`), OpenRouter (`reasoning`), and `thinking`-style hosts;
  set to `const []` to disable extraction. Benefits every provider built on this
  base (OpenAI, Azure, Groq, Mistral, …).

## 1.2.0

First release (versioned 1.2.0 to align with the AI SDK Dart monorepo).

- `OpenAICompatibleChatLanguageModel` — a full `LanguageModelV3` implementation
  of the OpenAI Chat Completions wire format: multimodal content parts (text +
  image + audio + file), `tools` / `tool_choice` (with `strict`),
  `response_format` JSON-schema, SSE streaming (text deltas + index-based
  tool-call delta state machine + finish + usage), non-streaming tool-call
  parsing, and finish-reason mapping.
- `apiErrorFromDioException(...)` — a shared Dio→`AiApiCallError` bridge (delegating to
  `AiApiCallError.fromResponse`) so non-2xx responses surface as a typed `AiApiCallError` on both
  the non-streaming and stream-setup paths. Imported by the OpenAI / Azure / Groq / Mistral
  providers.
- `OpenAICompatibleConfig` — a small config object parameterizing the
  per-provider quirks: auth header scheme, base URL, query parameters
  (e.g. Azure `api-version`), body field name overrides (`seed` vs
  `random_seed`, `max_tokens` vs `max_completion_tokens`), feature flags
  (`supportsTools`, `supportsMultimodal`, `supportsResponseFormatJsonSchema`),
  an `extraBody` hook for provider-specific fields, and a `Dio` factory.
