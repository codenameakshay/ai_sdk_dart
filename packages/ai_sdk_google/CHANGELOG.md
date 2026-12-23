## 4.0.0

- **Changed:** an answer that Google stopped for blocked content now has the finish reason
  `contentFilter`. Before, `BLOCKLIST`, `PROHIBITED_CONTENT`, `SPII` and the image reasons arrived
  as `other`. What to do: check code that switches on the finish reason. `rawFinishReason` is
  unchanged.
- The major version is for the move of the Flutter packages to `material_ui`: there is no breaking
  API change here, and this package still needs only Dart 3.11.1.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- **Security fix: the API key is no longer in the request URL.** It is now sent in the
  `x-goog-api-key` header. Every release up to 3.1.0 sent it as `?key=...`, so
  `AiApiCallError.url` also held the key. This affects you if your code reads or records that
  field, or if anything, such as a proxy, logs request URLs. Printing the error does not show
  the URL. If such logs exist, rotate the key.
- **Behavior change for proxies:** a proxy that reads the `key` query parameter must read the
  `x-goog-api-key` header instead.
- **Behavior change: a `generationConfig` provider option is merged** over the generated one,
  key by key. It replaced the whole object before, which dropped settings such as
  `maxOutputTokens`.
- **Behavior change: settings that a Gemini model ignores are dropped**, with an entry in
  `result.warnings` for each one. This covers `temperature`, `topP` and `topK` on Gemini 3.5
  and later. The penalties were never sent, and now add a warning too.
- Fixed: tool schemas with `additionalProperties`, `$ref`, `const` or a list of types no longer
  fail with HTTP 400.
- Fixed: tool calls without a thought signature, for example from another provider's history, no
  longer fail on Gemini 3 and later. They add a warning.
- Fixed: embedding options such as `outputDimensionality` are now sent in the place where the
  API reads them. On `gemini-embedding-2`, `taskType` is dropped with a warning.
- Fixed: streams keep the order of thoughts, text and tool calls, finish once after the last
  event, and report malformed stream events as `AiApiCallError`. Empty text or reasoning parts,
  images and files keep their thought signature.
- Added `google.speech(modelId)` for the Gemini text-to-speech models. It returns WAV by
  default, and MP3, PCM, mu-law or A-law on request.
- `reasoning` maps to the thinking levels that each Gemini 3 and Gemini 4 model accepts, with
  a warning when the level changes.
- `seed` is now sent.
- An error for an unknown model links to Google's list of retired models.
- Checked against the live API on 2026-12-22 with four Gemini models. The
  [canary results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md)
  list what was checked and what was not.
- Docs: a clearer README, and examples with models that are still served.
- Docs: the dartdoc of `apiKey` said that the key defaults to an environment variable. It does
  not: only a key compiled in with `--define` or `--dart-define` is read.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.

---

## 3.1.0

- No changes. Released with the other AI SDK Dart packages at 3.1.0; sibling
  constraints now require `^3.1.0`.

---

## 3.0.0

- Preserved signed answer text across replay, kept distinct streamed function-call identities, and counted thinking tokens in output usage.
- Candidate-less prompt safety blocks now finish as content-filter results; truncated streams report an error.


---

## 2.0.0

- Migrated Gemini generation and streaming to V4 lifecycle, response formats,
  nested usage, and complete tool-call events.
- Mapped cached content tokens into the nested input-token usage breakdown.
- Fixed streamed usage accounting and added in-flight request cancellation.

---

## 1.2.0

- **Errors:** non-2xx API responses now throw a typed **`AiApiCallError`** (carrying Google's error
  `message` / `status` / `code` and the `statusCode`) instead of a raw `DioException`.
- Version aligned with the rest of the monorepo (1.2.0).

---

## 1.1.0

- Bumped `ai_sdk_provider` constraint to `^1.1.0` to pick up `LanguageModelV3CallOptions.outputSchema`.
- No provider-specific behaviour changes; version aligned with the rest of the monorepo.

---

## 1.0.0+1

- Improved pubspec descriptions for better pub.dev discoverability.
- Added `example/example.md` with usage examples and links to runnable apps.

## 1.0.0

First stable release. Depends on `ai_sdk_dart` 1.0.0.

- `google('gemini-2.0-flash')` factory — create language model instances.
- `googleEmbedding(modelId)` — text embedding models.
- Full SSE streaming via `:streamGenerateContent` endpoint.
- `functionCall` parts → `ToolCallPart` mapping.
- Function tool declarations and `toolConfig` choice mapping.
- `STOP` / `MAX_TOKENS` / `SAFETY` finish reason mapping.
- Source, file content, and raw finish reason forwarding.
- Configurable `baseUrl`.

---

## 0.2.0

- Initial release.
- `google(modelId)` factory for language model instances.
- `googleEmbedding(modelId)` factory for embedding model instances.
- Full SSE streaming with tool call support.
- Function tool declarations and tool choice config mapping.
- Source and file content extraction.
- Provider metadata and raw finish reason forwarding.
