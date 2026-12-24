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

- **Fixed: streamed calls to tools that take no arguments.** Claude sends no argument text for
  them. In 3.1.0 the tool got an empty string as its input and never ran, and the next step
  failed with HTTP 400.
- **Behavior change: a higher default output limit.** Without `maxOutputTokens`, the package
  now sends 16000 instead of 1024 for models that think by default (Claude 5 and later) and
  for adaptive thinking on Claude 4.6 to 4.8. Thinking counts against the limit, so 1024
  could end a response before any text. Long answers can now use more tokens. Set
  `maxOutputTokens` to choose the limit yourself.
- **Behavior change: `refusal` finishes as `contentFilter`** instead of `other`. Update code
  that checks for `other`. `rawFinishReason` is unchanged.
- **Behavior change: settings that a Claude model rejects are dropped or mapped**, with an
  entry in `result.warnings` for each one, instead of failing with HTTP 400. This covers
  thinking settings, `temperature`, `topP`, `topK` and `effort`. API fields that you write
  into `providerOptions['anthropic']` yourself are sent unchanged.
- Fixed: calling a model directly, with `doGenerate` or `doStream`, failed without a system
  prompt. The request had `system: null`, which the API rejects with HTTP 400. `generateText`
  and `streamText` were not affected.
- `model_context_window_exceeded` and `server_timeout` now finish as `length`, and
  `schema_enforcement_failed` as `error`. All three were `other`.
- `topK` is now sent to the models that accept it. It was ignored before.
- `reasoning: LanguageModelV4Reasoning.none` now turns thinking off on the Claude 5 models
  that allow it, such as Haiku 5.5, Opus 5 and Sonnet 5. It only lowered the effort before.
- `seed`, `presencePenalty` and `frequencyPenalty` add a warning, because the API has no such
  settings.
- Thinking tokens are reported in `usage.outputTokens.reasoning`, with the rest in
  `usage.outputTokens.text`.
- Checked against the live API on 2026-12-22 with Claude Haiku 5.5 and Sonnet 5.6. The
  [canary results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md)
  list what was checked and what was not.
- Docs: a clearer README, and examples with current models and adaptive thinking.
- Docs: the dartdoc of `apiKey` said that the key defaults to an environment variable. It does
  not: only a key compiled in with `--define` or `--dart-define` is read.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- Keep signed thinking blocks that have empty text, as adaptive thinking on
  current Claude models returns them. They now appear as reasoning parts with
  their signature and are sent back in tool-use continuations.
- Streamed `redacted_thinking` blocks are now sent back in tool-use
  continuations, the same as generated ones.
- A signed thinking block is always sent back as `thinking`, even when its
  reasoning part also carries `redactedData` metadata. Unsigned reasoning with
  text is not sent back.
- Streams no longer emit an empty reasoning part for a thinking block that has
  no text and no signature, or a redacted block with no data. This matches
  generate.

---

## 3.0.0

- Honor disabled Anthropic tool choice while retaining extended-thinking request controls.
- Stream API errors now become typed failures and stop parsing; premature EOF is reported as
  truncation.
- Keep generated thinking budgets below `max_tokens`, size defaults for explicit budgets, and
  preserve explicit maxima above the budget.

---

## 2.0.0

- Migrated language generation and streaming to V4 lifecycle, metadata,
  structured warnings, nested usage, and unified tool contracts.
- Mapped cache reads and cache writes into the nested input-token usage
  breakdown for both generated and streamed responses.
- Cancelling an abort signal now cancels the in-flight Dio request.

---

## 1.2.0

- **Errors:** non-2xx API responses now throw a typed **`AiApiCallError`** (carrying Anthropic's
  error `message` / `type` and the `statusCode`) instead of a raw `DioException`, on both the
  generate and stream paths.
- Version aligned with the rest of the monorepo (1.2.0).

---

## 1.1.0

### New Features

- **`AnthropicThinkingOptions`** — typed options for Claude's extended thinking (reasoning) API.
  - `budgetTokens` — maximum tokens to allocate for the thinking block.
  - `enabled` — whether thinking is active (default `true`).
  - `speed: 'fast'` — convenience shorthand that disables the thinking block for lower-latency responses.
  - Use via `providerOptions: {'anthropic': AnthropicThinkingOptions(budgetTokens: 5000).toMap()}`.
- **`AnthropicLanguageModelOptions`** — top-level wrapper for Anthropic provider options; currently wraps `AnthropicThinkingOptions`.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Depends on `ai_sdk_dart` 1.0.0.

- `anthropic('claude-sonnet-4-5')` factory — create language model instances.
- Full SSE streaming with `thinking` content block → `ReasoningPart` mapping.
- `tool_use` content block → `ToolCallPart` mapping.
- Tool choice mapping (Anthropic wire format).
- Tool input examples forwarding via description enrichment.
- Usage extraction from both `message_start` and `message_delta` events.
- Source, file content, and raw finish reason forwarding.
- Configurable `baseUrl`.

---

## 0.2.0

- Initial release.
- `anthropic(modelId)` factory for language model instances.
- Full SSE streaming with extended thinking support.
- Tool choice mapping (Anthropic wire format).
- Tool input examples forwarding via description enrichment.
- Source and file content extraction.
- Provider metadata and raw finish reason forwarding.
