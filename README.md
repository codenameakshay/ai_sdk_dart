# 🤖 AI SDK Dart

**A Dart/Flutter SDK inspired by [Vercel AI SDK](https://ai-sdk.dev) — provider-agnostic APIs for text generation, streaming, structured output, tool use, embeddings, image generation, speech, and more.**

[![ai_sdk_dart pub.dev](https://img.shields.io/pub/v/ai_sdk_dart.svg?label=ai_sdk_dart)](https://pub.dev/packages/ai_sdk_dart)
[![ai_sdk_openai pub.dev](https://img.shields.io/pub/v/ai_sdk_openai.svg?label=ai_sdk_openai)](https://pub.dev/packages/ai_sdk_openai)
[![ai_sdk_anthropic pub.dev](https://img.shields.io/pub/v/ai_sdk_anthropic.svg?label=ai_sdk_anthropic)](https://pub.dev/packages/ai_sdk_anthropic)
[![ai_sdk_google pub.dev](https://img.shields.io/pub/v/ai_sdk_google.svg?label=ai_sdk_google)](https://pub.dev/packages/ai_sdk_google)
[![ai_sdk_azure pub.dev](https://img.shields.io/pub/v/ai_sdk_azure.svg?label=ai_sdk_azure)](https://pub.dev/packages/ai_sdk_azure)
[![ai_sdk_cohere pub.dev](https://img.shields.io/pub/v/ai_sdk_cohere.svg?label=ai_sdk_cohere)](https://pub.dev/packages/ai_sdk_cohere)
[![ai_sdk_groq pub.dev](https://img.shields.io/pub/v/ai_sdk_groq.svg?label=ai_sdk_groq)](https://pub.dev/packages/ai_sdk_groq)
[![ai_sdk_mistral pub.dev](https://img.shields.io/pub/v/ai_sdk_mistral.svg?label=ai_sdk_mistral)](https://pub.dev/packages/ai_sdk_mistral)
[![ai_sdk_ollama pub.dev](https://img.shields.io/pub/v/ai_sdk_ollama.svg?label=ai_sdk_ollama)](https://pub.dev/packages/ai_sdk_ollama)
[![ai_sdk_flutter_ui pub.dev](https://img.shields.io/pub/v/ai_sdk_flutter_ui.svg?label=ai_sdk_flutter_ui)](https://pub.dev/packages/ai_sdk_flutter_ui)
[![ai_sdk_mcp pub.dev](https://img.shields.io/pub/v/ai_sdk_mcp.svg?label=ai_sdk_mcp)](https://pub.dev/packages/ai_sdk_mcp)
[![ai_sdk_provider pub.dev](https://img.shields.io/pub/v/ai_sdk_provider.svg?label=ai_sdk_provider)](https://pub.dev/packages/ai_sdk_provider)
[![ai_sdk_conversation pub.dev](https://img.shields.io/pub/v/ai_sdk_conversation.svg?label=ai_sdk_conversation)](https://pub.dev/packages/ai_sdk_conversation)
[![ai_sdk_remote pub.dev](https://img.shields.io/pub/v/ai_sdk_remote.svg?label=ai_sdk_remote)](https://pub.dev/packages/ai_sdk_remote)
[![ai_sdk_json_schema pub.dev](https://img.shields.io/pub/v/ai_sdk_json_schema.svg?label=ai_sdk_json_schema)](https://pub.dev/packages/ai_sdk_json_schema)
[![ai_sdk_telemetry pub.dev](https://img.shields.io/pub/v/ai_sdk_telemetry.svg?label=ai_sdk_telemetry)](https://pub.dev/packages/ai_sdk_telemetry)
[![ai_sdk_openui pub.dev](https://img.shields.io/pub/v/ai_sdk_openui.svg?label=ai_sdk_openui)](https://pub.dev/packages/ai_sdk_openui)
[![open_intelligent_ui pub.dev](https://img.shields.io/pub/v/open_intelligent_ui.svg?label=open_intelligent_ui)](https://pub.dev/packages/open_intelligent_ui)
[![CI](https://github.com/codenameakshay/ai_sdk_dart/actions/workflows/ci.yml/badge.svg)](https://github.com/codenameakshay/ai_sdk_dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/codenameakshay/ai_sdk_dart/blob/main/LICENSE)
[![Dart SDK](https://img.shields.io/badge/dart-%3E%3D3.11-blue?logo=dart)](https://dart.dev)

---

## What is this?

AI SDK Dart brings Vercel AI SDK concepts to Dart and Flutter with Dart types,
streams, and lifecycle primitives. Core workflows share a provider-neutral API;
provider-specific capabilities remain explicit.

## What's new in 3.2

Version 3.2 fixes the providers for current models. Move every `ai_sdk` and
`open_intelligent_ui` constraint to `^3.2.0` together, and read the behavior changes in the
changelogs of the providers you use.

- **Gemini API key** — `ai_sdk_google` now sends the key in a header. Before, the key was in the
  request URL, so a failed call had it in `AiApiCallError.url`. If anything recorded that field
  or logged request URLs, rotate the key.
- **Tools without arguments** — streamed calls to them now run when the provider sends no argument
  text, as Claude does.
- **Settings that a model rejects** — OpenAI, Anthropic and Google models drop or map them, with
  an entry in `result.warnings`, instead of failing.
- **Claude output limit** — models that think by default get 16000 output tokens instead of 1024
  when you set no `maxOutputTokens`. A `refusal` now finishes as `contentFilter`.
- **Gemini speech** — `google.speech(modelId)` works with `generateSpeech`. OpenAI shuts down its
  own `/v1/audio/speech` models on January 6, 2027.

## What's new in 3.1

Version 3.1 adds generative UI and fixes streaming bugs. Packages that existed in 3.0 need no
code changes.

- **Open Intelligent UI (new)** — a model writes its answer in
  [OpenUI Lang](https://github.com/codenameakshay/ai_sdk_dart/tree/main/packages/ai_sdk_openui) and Flutter renders it as real widgets: layout, text,
  forms, charts, tables, maps, math and web views. `ai_sdk_openui` is the pure-Dart parser,
  evaluator, validator and prompt generator. `open_intelligent_ui` is the full Flutter renderer;
  for a smaller app, depend on `open_intelligent_ui_core` and add only `_maps`, `_math`, `_web`
  or `_chat`.
- **Safe by default** — `ValidationPolicy` limits nodes, depth, unknown components and allowed
  actions at runtime. Maps and images load nothing from the network until the host allows it.
- **Host actions** — `ActionSpec(handler:)` runs an action in the app with idempotency keys,
  confirmation, pending/done/failed states, and results that survive a restore.
- **Theme, locale and time** — `OpenUiTheme` tokens (or `fromColorScheme`), localized text,
  right-to-left layout, locale-aware chart numbers, and a clock, random source and time zone for
  each session.
- **Chat UI** — `OpenUiChat` renders answers in an `ai_sdk_flutter_ui` chat over any transport.
  Plain prose answers render as Markdown, and `OpenUiServices.markdownFences` draws host widgets
  for tagged code fences.
- **`ai_sdk_flutter_ui`** — `ChatController.chatMessages` gives each message a stable id, its
  model and finish reason, and an `interrupted` flag. Also new: `streamingMessageId`,
  `updateMessage`, `chatMessageBuilder`, and `errorPartialContent`, which keeps text that
  streamed before an error.
- **`ai_sdk_dart`** — `ModelMessage.text`. `extractReasoningMiddleware` fixes for
  interleaved IDs and whole `<think>` blocks in one delta, and streamed text now keeps the
  order its deltas arrived in.
- **Providers** — Anthropic keeps signed thinking blocks with empty text and sends streamed
  `redacted_thinking` back. OpenAI Chat Completions warns when a `gpt-6*` ID should use
  `openai.responses(id)`.
- **MCP** — `clientInfo` now reports the SDK's real version.

Each package's `CHANGELOG.md` lists the full changes.

## What's new in 3.0

Version 3.0 was reviewed against Vercel AI SDK 7.0.111 / provider 4.0.17. See
the [v2-to-v3 migration guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/migration/v2-to-v3.md) for the full
upgrade path and the [contract comparison](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/v3-contract-matrix.md) for the
implementation-by-implementation audit.

- **`instructions`** — the canonical top-level instruction, retained across
  steps; `system` remains a deprecated fallback. System-role input messages
  are rejected by default unless `allowSystemInMessages: true`.
- **Canonical `stream` + callbacks** — `result.stream` is now the exhaustive
  typed event stream (the old provider-part stream moved to
  `providerStream`); `fullStream` is a deprecated alias, not a second
  producer. `onStart`, `onStepStart`, `onToolExecutionStart`,
  `onToolExecutionEnd`, `onStepEnd`, and `onEnd` are the canonical lifecycle
  callbacks (`onFinish`/`onStepFinish` remain fallbacks).
- **Aggregate results + `finalStep`** — `usage`, `content`, `toolCalls`,
  `sources`, and `files` aggregate every step; `text`, structured `output`,
  `reasoning`, `reasoningText`, and `finalStep` describe the last step only.
  `responseMessages` holds just the turns generated by that call — append it
  once to your own history with `result.responseMessages.map(ModelMessage.fromProvider)`.
- **Context, approval, and concurrency** — `toolWithContext` binds typed
  application context to a tool executor without sending it to the provider;
  `approvalPolicy` moves approval to the request/agent boundary; a restored
  approval is bound to the exact call ID, arguments, and policy revision.
  `maxToolConcurrency` admits more than one tool call at a time (serial by
  default).
- **Cancellation and deadlines** — a shared `CancellationToken`
  (`abortSignal`) reaches every adapter and closes real transport work.
  `TimeoutConfiguration` distinguishes total/step/first-chunk/chunk/tool
  deadlines for `generateText`, `streamText`, and `ToolLoopAgent`. Set
  `timeout: const TimeoutConfiguration(total: Duration(seconds: 30))`
  for a total deadline. Object, embedding, media, and reranking functions
  accept `Duration`.
- **`BodyInclusionPolicy`** — request/response bodies and raw provider
  chunks are omitted by default; opt in per call when an integration needs
  to retain them.
- **OpenAI Responses, Files and Batch** — `openai.responses(id)` with hosted
  tools (web search, file search, code interpreter, image generation, remote
  MCP), plus Files and Batch lifecycle clients.
- **Reasoning controls** — one `reasoning` option mapped to OpenAI reasoning
  effort, Anthropic thinking and Gemini thinking budgets; signed reasoning is
  replayed through `responseMessages`.
- **Provider file references** — canonical file parts distinguish bytes, a
  URL, and an opaque `DataContentProviderReference` (namespace + ID) that an
  unrelated provider must reject rather than reinterpret as a URL.
- **New companion packages** — `ai_sdk_conversation` (immutable persisted
  snapshots + codec), `ai_sdk_remote` (trusted-backend UI-message-stream
  transport), `ai_sdk_json_schema` (optional local schema validation before
  decoding), and `ai_sdk_telemetry` (OTLP/HTTP metrics export) — see the
  package table below. `ai_sdk_realtime` tracks the same contracts as an
  unpublished preview.
- **MCP modern protocol** — `MCPProtocolMode.modern`, host-owned auth
  discovery (`MCPAuthConfiguration`/`MCPAuthDiscovery`), typed progress, and
  explicit `retryOnTransportFailure` now that a lost `tools/call` reply is
  no longer retried automatically by default.

Model IDs remain open strings. The [dated capability catalog](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-capability-catalog.md)
separates upstream catalog information from protocol fixtures and live
evidence; a model appearing in that catalog does not establish every SDK
feature works with that model. Live-provider qualification (real API
canaries, device audio for `ai_sdk_realtime`) is tracked separately and
remains in progress — see [docs/provider-canaries.md](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md).

Upgrading from 2.x or earlier? The [2.0 migration guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/migration-2.0.md)
covers the V3→V4 provider-seam rename first; apply it before the 3.0 guide
above.

---

## Screenshots

### Flutter Chat App (`examples/flutter_chat`)

<table>
  <tr>
    <td align="center"><b>Multi-turn Chat</b></td>
    <td align="center"><b>Streaming Response</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/04_chat_multiturn.png" width="280" alt="Multi-turn chat"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/02_chat_response.png" width="280" alt="Chat response"/></td>
  </tr>
  <tr>
    <td align="center"><b>Completion</b></td>
    <td align="center"><b>Object Stream</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/07_completion_haiku_result.png" width="280" alt="Completion result"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/09_object_japan_result.png" width="280" alt="Object stream result"/></td>
  </tr>
  <tr>
    <td align="center"><b>Tool Approval (Local tab)</b></td>
    <td align="center"><b>Localized RTL Strings</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/11_conversation_approval.png" width="280" alt="Local conversation waiting for tool approval"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/12_conversation_rtl.png" width="280" alt="Conversation with Arabic UI strings and right-to-left layout"/></td>
  </tr>
  <tr>
    <td align="center"><b>Remote Backend (Remote tab)</b></td>
    <td align="center"><b>Chat Home</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/13_conversation_remote.png" width="280" alt="Two turns streamed from the reference backend through ai_sdk_remote"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/01_chat_home.png" width="280" alt="Chat home with the Local and Remote tabs in the navigation bar"/></td>
  </tr>
</table>

### Advanced App (`examples/advanced_app`)

<table>
  <tr>
    <td align="center"><b>Provider Chat</b></td>
    <td align="center"><b>Tools Chat</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_01_provider_chat.png" width="280" alt="Provider chat"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_02_tools_chat.png" width="280" alt="Tools chat"/></td>
  </tr>
  <tr>
    <td align="center"><b>Image Generation</b></td>
    <td align="center"><b>Multimodal</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_03_image_gen.png" width="280" alt="Image generation"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_04_multimodal.png" width="280" alt="Multimodal"/></td>
  </tr>
  <tr>
    <td align="center"><b>In-memory Conversation</b></td>
    <td align="center"><b>Responses + Web Search</b></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_10_conversation.png" width="280" alt="In-memory conversation with a pending tool approval"/></td>
    <td><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/adv_11_responses.png" width="280" alt="OpenAI Responses answer with reasoning and web-search citations"/></td>
  </tr>
</table>

---

## ✨ Features

### 🗣️ Text Generation & Streaming
- `generateText` — single-turn or multi-step text generation with full result envelope
- `streamText` — real-time token streaming with typed event taxonomy
- `smoothStream` transform — configurable chunk-size smoothing; `delayInMs` option adds per-chunk delay for UX pacing
- Multi-step agentic loops with `maxSteps`, `prepareStep`, and `stopConditions`
- `timeout` accepts `TimeoutConfiguration` for text generation, streaming, and agents; object, embedding, media, and reranking functions accept a total `Duration` deadline
- Canonical callbacks: `onStart`, `onStepStart`, `onToolExecutionStart`, `onToolExecutionEnd`, `onStepEnd`, `onEnd` (plus `onChunk`, `onError`, `onAbort`); deprecated `onFinish`/`onStepFinish` remain fallbacks

### 🧩 Structured Output
- `Output.object(schema)` — parse model output into a typed Dart object
- `Output.array(schema)` — parse model output into a typed Dart list
- `Output.choice(options)` — constrain output to a fixed set of string values
- `Output.json()` — raw JSON without schema validation
- Final structured output requires complete JSON; use `extractJsonMiddleware` when a model needs code-fence normalization

### 🔧 Type-Safe Tools & Multi-Step Agents
- `tool<Input, Output>()` — fully typed tool definitions with JSON schema
- `dynamicTool()` — tools with unknown input type for dynamic use cases
- Tool choice: `auto`, `required`, `none`, or specific tool
- Tool approval workflow with `needsApproval`
- Multi-step agentic loops with automatic tool result injection
- `onInputStart`, `onInputDelta`, `onInputAvailable` lifecycle hooks

### 🖼️ Multimodal
- `generateImage` — image generation (gpt-image-2.6-flare via OpenAI)
- `generateSpeech` — text-to-speech audio synthesis (Gemini, or a server with OpenAI's speech endpoint)
- `transcribe` — speech-to-text transcription
- Image inputs in prompts (multimodal vision)

### 🧮 Embeddings & Cosine Similarity
- `embed()` — single value embedding with usage tracking
- `embedMany()` — batch embedding for multiple values with configurable chunk size
- `cosineSimilarity()` — built-in similarity computation
- `wrapEmbeddingModel()` — composable middleware pipeline for embedding models

### 🧱 Middleware System
- `wrapLanguageModel(model: ..., middleware: ...)` — composable middleware pipeline
- `extractReasoningMiddleware` — strips `<think>` tags into `ReasoningPart`
- `extractJsonMiddleware` — strips ` ```json ``` ` fences
- `simulateStreamingMiddleware` — converts non-streaming models to streaming
- `defaultSettingsMiddleware` — applies default temperature/top-p/etc.
- `addToolInputExamplesMiddleware` — enriches tool descriptions with examples
- `wrapEmbeddingModel` / `wrapImageModel` — the same composable middleware pattern for embedding and image models

### 🌐 Provider Registry
- `createProviderRegistry` — map provider aliases to model factories
- `customProvider()` — lightweight on-the-fly provider construction without a full registry
- Resolve models by `'provider:modelId'` string at runtime
- Supports 6 model categories: language, embedding, image, speech, transcription, rerank
- Mix providers in a single registry for multi-provider apps

### 📱 Flutter UI Controllers & Widgets
- `ChatController` — multi-turn streaming chat with message history
- `CompletionController` — single-turn text completion with status
- `ObjectStreamController` — streaming typed JSON object updates
- **19 prebuilt, themeable Material widgets** — `AiChatScaffold`, message list/bubbles, composer,
  streaming text, typing indicator, tool-call & approval cards, reasoning, citations, usage, and more

### 🔌 MCP Client (Model Context Protocol)
- `MCPClient` — connect to MCP servers, discover tools, invoke them
- `StreamableHttpClientTransport` — MCP Streamable HTTP transport (`2025-06-18`) for remote servers
- `StdioMCPTransport` — stdio process transport (native platforms)
- **Web-safe** — `dart:io` is isolated behind conditional imports, so the client runs on Flutter web
- Discovered tools are directly compatible with `generateText`/`streamText`

### 🚨 Typed Errors
- Sealed `AiSdkError` hierarchy — `AiApiCallError`, `AiNoObjectGeneratedError`, and `AiRetryError` for exhausted retryable failures
- **Provider API errors are typed** — a non-2xx response throws `AiApiCallError` carrying the
  provider's `message`, `type`, `code`, `statusCode`, raw body, and an `isRetryable` flag,
  consistently across every provider

### 🧪 Conformance Suite
- Comprehensive Dart and Flutter tests across every package and the example apps
- A **99% line-coverage gate** for published package libraries enforced in CI
- Provider wire-format conformance tests for every provider (plus a typed-error conformance test per provider)
- `MockEmbeddingModelV2` testing utility for embedding model conformance

---

## 📦 Packages

| Package | pub.dev | What it gives you |
|---------|---------|-------------------|
| [`ai_sdk_dart`](https://pub.dev/packages/ai_sdk_dart) | `dart pub add ai_sdk_dart` | `generateText`, `streamText`, tools, middleware, embeddings, registry |
| [`ai_sdk_openai`](https://pub.dev/packages/ai_sdk_openai) | `dart pub add ai_sdk_openai` | `openai.responses('gpt-6-luna')` (Responses API), `openai(id)` (Chat Completions), embeddings, image gen, speech, transcription, reasoning options |
| [`ai_sdk_anthropic`](https://pub.dev/packages/ai_sdk_anthropic) | `dart pub add ai_sdk_anthropic` | `anthropic('claude-haiku-5-5')`, extended thinking, speed options |
| [`ai_sdk_google`](https://pub.dev/packages/ai_sdk_google) | `dart pub add ai_sdk_google` | `google('gemini-3.5-flash-lite')`, embeddings, speech |
| [`ai_sdk_azure`](https://pub.dev/packages/ai_sdk_azure) | `dart pub add ai_sdk_azure` | `AzureOpenAIProvider(endpoint, apiKey)`, language models, embeddings |
| [`ai_sdk_cohere`](https://pub.dev/packages/ai_sdk_cohere) | `dart pub add ai_sdk_cohere` | `cohere('command-a-plus-05-2026')`, embeddings, reranking |
| [`ai_sdk_groq`](https://pub.dev/packages/ai_sdk_groq) | `dart pub add ai_sdk_groq` | `groq('openai/gpt-oss-20b')`, ultra-low latency inference |
| [`ai_sdk_mistral`](https://pub.dev/packages/ai_sdk_mistral) | `dart pub add ai_sdk_mistral` | `mistral('mistral-small-latest')`, embeddings |
| [`ai_sdk_ollama`](https://pub.dev/packages/ai_sdk_ollama) | `dart pub add ai_sdk_ollama` | `ollama(modelId)` with a locally installed tag, local inference, embeddings |
| [`ai_sdk_flutter_ui`](https://pub.dev/packages/ai_sdk_flutter_ui) | `dart pub add ai_sdk_flutter_ui` | `ChatController`, `CompletionController`, `ObjectStreamController` + 19 prebuilt chat widgets |
| [`ai_sdk_mcp`](https://pub.dev/packages/ai_sdk_mcp) | `dart pub add ai_sdk_mcp` | `MCPClient`, `StreamableHttpClientTransport`, native-only `StdioMCPTransport` |
| [`ai_sdk_provider`](https://pub.dev/packages/ai_sdk_provider) | *(transitive)* | Provider interfaces for building custom providers |
| `ai_sdk_openai_compatible` | *(transitive)* | Shared OpenAI Chat Completions base — powers the OpenAI/Azure/Groq/Mistral language models |
| [`ai_sdk_json_schema`](https://pub.dev/packages/ai_sdk_json_schema) | `dart pub add ai_sdk_json_schema` | Optional local JSON Schema validation before decoding tool inputs or final structured output |
| [`ai_sdk_conversation`](https://pub.dev/packages/ai_sdk_conversation) | `dart pub add ai_sdk_conversation` | Immutable typed conversation snapshots and a versioned persistence codec; no model or tool execution |
| [`ai_sdk_remote`](https://pub.dev/packages/ai_sdk_remote) | `dart pub add ai_sdk_remote` | Optional transport for a trusted backend's Vercel UI-message stream, with cancellation and conversation reduction |
| [`ai_sdk_telemetry`](https://pub.dev/packages/ai_sdk_telemetry) | `dart pub add ai_sdk_telemetry` | Optional native Dart OTLP/HTTP metrics exporter; no browser transport — in qualification |
| [`ai_sdk_openui`](https://pub.dev/packages/ai_sdk_openui) | `dart pub add ai_sdk_openui` | OpenUI Lang 1.0 in pure Dart: parser, evaluator, state, queries, prompt generator, and the Open Intelligent UI component library spec |
| [`open_intelligent_ui`](https://pub.dev/packages/open_intelligent_ui) | `flutter pub add open_intelligent_ui` | Flutter renderer for Open Intelligent UI answers; bundles the core, chat, maps, math and web packages below |
| [`open_intelligent_ui_core`](https://pub.dev/packages/open_intelligent_ui_core) | `flutter pub add open_intelligent_ui_core` | Renderer core: layout, text, controls, charts and tables, with no map, web view, TeX or chat dependency |
| [`open_intelligent_ui_chat`](https://pub.dev/packages/open_intelligent_ui_chat) | `flutter pub add open_intelligent_ui_chat` | `OpenUiChat` and `OpenUiUserMessage`: Open Intelligent UI answers in an `ai_sdk_flutter_ui` chat |
| [`open_intelligent_ui_maps`](https://pub.dev/packages/open_intelligent_ui_maps) | `flutter pub add open_intelligent_ui_maps` | `Map` and `MapMarker` components, drawn with `flutter_map` |
| [`open_intelligent_ui_math`](https://pub.dev/packages/open_intelligent_ui_math) | `flutter pub add open_intelligent_ui_math` | `Math` component: LaTeX formulas drawn with `flutter_math_fork` |
| [`open_intelligent_ui_web`](https://pub.dev/packages/open_intelligent_ui_web) | `flutter pub add open_intelligent_ui_web` | `HtmlView` and `YouTube` components, drawn in a web view |
| [`ai_sdk_realtime`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/packages/ai_sdk_realtime) | Unpublished preview | Realtime session and event transport; protocol and device qualification remain in progress |

> `ai_sdk_provider` and `ai_sdk_openai_compatible` are transitive dependencies — you **do not** need to add them directly.

### Model IDs

The named language-model IDs in the provider table come from the
[provider capability catalog](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-capability-catalog.md)
([JSON](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-capability-catalog.json), retrieved 2026-12-22). Ollama
uses `ollama(modelId)` because its model ID is a locally installed tag; the
catalog uses `*` because installed tags vary by server. The catalog is
advisory, not an allowlist: factories accept caller-supplied model IDs, subject
to the provider, account, deployment, or local server. Check the provider's own
model list before pinning an ID in production.

The catalog records the GPT-6 models (`gpt-6-luna`, `gpt-6-sol`, `gpt-6-astra`)
on the OpenAI Responses API. Use `openai.responses('gpt-6-luna')` for them.
`openai('...')` and `openai.chat('...')` send Chat Completions requests, and
add a `compatibility` warning to `result.warnings` for GPT-6 and later IDs. This
repository has not qualified the GPT-6 models on that path, and no live provider
canary has run for Responses. The catalog reports upstream model information;
it does not qualify a model for an SDK operation. Claude and Gemini are checked
against the live APIs; see [docs/provider-canaries.md](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md)
for the date and models.

---

## 🚀 Quick Start

### Local development and trusted Dart servers

```sh
dart pub add ai_sdk_dart ai_sdk_openai
```

```dart
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

Future<void> main() async {
  final apiKey = Platform.environment['OPENAI_API_KEY'];
  if (apiKey == null || apiKey.isEmpty) {
    throw StateError('Set OPENAI_API_KEY before running this example.');
  }

  final provider = OpenAIProvider(apiKey: apiKey);
  try {
    final result = await generateText(
      model: provider.responses('gpt-6-luna'),
      prompt: 'Say hello from AI SDK Dart!',
    );
    print(result.text);
  } finally {
    provider.dispose();
  }
}
```

For server and CLI apps, prefer reading credentials from your runtime
environment and passing `apiKey:` yourself, as shown above. The convenience
factories like `openai('...')`, `anthropic('...')`, and `google('...')` read
compile-time defines such as `OPENAI_API_KEY`, so they are best paired with
`dart run --define=...` or Flutter `--dart-define=...`.

### Production Flutter through a trusted backend

The optional v3 remote package sends application messages to your backend.
The backend owns provider credentials, authorization, and tool execution.
Use an application session token to authenticate the client.

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

Stream<Conversation> sendChatTurn({
  required Uri endpoint,
  required Conversation conversation,
  required Future<String> Function() sessionToken,
}) async* {
  final transport = RemoteConversationTransport(
    endpoint: endpoint,
    authHeaders: () async => {
      'Authorization': 'Bearer ${await sessionToken()}',
    },
  );
  try {
    yield* transport.send(conversation);
  } finally {
    transport.dispose();
  }
}
```

A Flutter `StreamBuilder<Conversation>` can render these snapshots. Cancelling
the subscription cancels its active request and runs the cleanup above. Store
snapshots with `ConversationCodec`; decoding a snapshot does not execute tools.

The backend must implement the pinned UI-message stream protocol. The
[reference backend](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/remote_backend) and
[runnable Dart client](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_remote/example/example.dart) demonstrate
the request and response flow without provider credentials. The adapter does
not retry or resume a disconnected turn automatically.

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'Count from 1 to 5.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Structured Output

```dart
final result = await generateText<Map<String, dynamic>>(
  model: openai.responses('gpt-6-luna'),
  prompt: 'Return the capital and currency of Japan as JSON.',
  output: Output.object(
    schema: Schema<Map<String, dynamic>>(
      jsonSchema: const {
        'type': 'object',
        'properties': {
          'capital': {'type': 'string'},
          'currency': {'type': 'string'},
        },
        'required': ['capital', 'currency'],
        'additionalProperties': false,
      },
      fromJson: (json) => json,
    ),
  ),
);
print(result.output); // {capital: Tokyo, currency: JPY}
```

### Type-Safe Tools

```dart
final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'What is the weather in Paris?',
  maxSteps: 5,
  tools: {
    'getWeather': tool<Map<String, dynamic>, String>(
      description: 'Get current weather for a city.',
      strict: true,
      inputSchema: Schema(
        jsonSchema: const {
          'type': 'object',
          'properties': {'city': {'type': 'string'}},
          'required': ['city'],
          'additionalProperties': false,
        },
        fromJson: (json) => json,
      ),
      execute: (input, _) async => 'Sunny, 18°C',
    ),
  },
);
print(result.text);
```

### Error handling

```dart
try {
  final result = await generateText(
    model: openai.responses('gpt-6-luna'),
    prompt: 'Hello',
  );
} on AiApiCallError catch (e) {
  // Typed provider error — message, status, and retryability are all available.
  print('${e.statusCode}: ${e.message} (retryable: ${e.isRetryable})');
}
```

### Flutter Chat UI

```sh
dart pub add ai_sdk_dart ai_sdk_openai ai_sdk_flutter_ui
```

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';

final agent = ToolLoopAgent(
  model: openai.responses('gpt-6-luna'),
  instructions: 'You are a helpful assistant.',
);
final chat = ChatController();

// In your widget — a complete chat surface:
AiChatScaffold(controller: chat, agent: agent);
```

> Do not ship long-lived provider API keys inside distributed browser, mobile,
> or desktop clients. Use a trusted proxy or backend-minted short-lived
> credentials instead. The Flutter examples below use `--dart-define` for local
> development and smoke testing, not as a production secret-distribution
> strategy.

---

## 🤖 Providers

| Capability | OpenAI | Anthropic | Google | Azure | Cohere | Groq | Mistral | Ollama |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| Text generation | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Streaming | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Structured output | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Native JSON schema output | ✅ | ✅ | ✅ | ✅ | — | ✅ | ✅ | — |
| Tool use | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Embeddings | ✅ | — | ✅ | ✅ | ✅ | — | ✅ | ✅ |
| Reranking | — | — | — | — | ✅ | — | — | — |
| Image generation | ✅ | — | — | — | — | — | — | — |
| Speech synthesis | ✅ | — | ✅ | — | — | — | — | — |
| Transcription | ✅ | — | — | — | — | — | — | — |
| Extended thinking | — | ✅ | — | — | — | — | — | — |
| Reasoning options | ✅ | ✅ | ✅ | ✅ | — | — | — | — |
| Multimodal (image input) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## 🛠️ Flutter UI

The `ai_sdk_flutter_ui` package provides three reactive controllers plus a library of **19 prebuilt,
themeable Material widgets** — so you can wire up a full chat UI in a few lines, or drop down to the
controllers and render everything yourself.

### Drop-in chat UI

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

final agent = ToolLoopAgent(model: openai.responses('gpt-6-luna'));
final chat = ChatController();

// A complete message list + composer, wired to the controller + agent:
AiChatScaffold(controller: chat, agent: agent);
```

Other widgets — `ChatMessageList`, `ChatMessageBubble`, `ChatComposer`, `StreamingTextView`,
`TypingIndicator`, `ToolCallCard`, `ToolApprovalCard`, `ReasoningView`, `SourceCitations`,
`UsageView`, `PromptSuggestions`, `ObjectStreamView`, and more — can be composed à la carte. They
read only the controllers' public state, so they work with any state-management approach.

### ChatController — Multi-turn streaming chat

```dart
final agent = ToolLoopAgent(model: openai.responses('gpt-6-luna'));
final chat = ChatController();

// In your widget:
ListenableBuilder(
  listenable: chat,
  builder: (context, _) {
    return Column(
      children: [
        for (final msg in chat.messages)
          Text('${msg.role}: ${msg.content}'),
        if (chat.isLoading) const CircularProgressIndicator(),
      ],
    );
  },
);

// Send a message:
await chat.sendMessage(agent: agent, text: 'What is the capital of France?');
```

### CompletionController — Single-turn completion

```dart
final completion = CompletionController(
  agent: ToolLoopAgent(model: openai.responses('gpt-6-luna')),
);
await completion.complete('Write a haiku about Dart.');
print(completion.completion);
```

### ObjectStreamController — Streaming typed JSON

```dart
final controller = ObjectStreamController<Map<String, dynamic>>(
  model: openai.responses('gpt-6-luna'),
  schema: Schema<Map<String, dynamic>>(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'capital': {'type': 'string'},
        'currency': {'type': 'string'},
      },
      'required': ['capital', 'currency'],
      'additionalProperties': false,
    },
    fromJson: (json) => json,
  ),
);
await controller.submit('Return the capital and currency of Japan as JSON.');
print(controller.value); // Partial updates arrive in real-time
```

---

## 🔌 MCP Support

Connect to any [Model Context Protocol](https://modelcontextprotocol.io) server and use its tools directly in your AI calls:

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_mcp/ai_sdk_mcp.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

final client = MCPClient(
  transport: StreamableHttpClientTransport(
    url: Uri.parse('http://localhost:3000/mcp'),
    headers: {'Authorization': 'Bearer <short-lived-token>'},
  ),
);

await client.initialize();
final tools = await client.tools(); // Returns a ToolSet

final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'What files are in the project?',
  tools: tools,
  maxSteps: 5,
);
```

For stdio-based MCP servers (local processes):

```dart
final client = MCPClient(
  transport: StdioMCPTransport(
    command: 'npx',
    args: ['-y', '@modelcontextprotocol/server-filesystem', '/path/to/dir'],
  ),
);
```

`StreamableHttpClientTransport` speaks the MCP Streamable HTTP transport
(`2025-06-18`) against a single endpoint. It negotiates the protocol version
during `initialize()`, sends `notifications/initialized`, accepts JSON or SSE
responses to each `POST`, starts the optional `GET` SSE listener for
server-pushed notifications, reconnects that listener with `Last-Event-ID`, and
sends `DELETE` on shutdown when the server assigned `Mcp-Session-Id`. Put
required auth or routing headers in `headers`, but avoid embedding long-lived
secrets in shipped browser or mobile clients. The HTTP transport is web-safe —
`dart:io` is only pulled in by `StdioMCPTransport` on native platforms, behind
a conditional import — so the client also runs on Flutter web.

The client also has an explicit `MCPProtocolMode.modern` strategy for
protocol `2026-07-28`, including per-request metadata, MRTR input-required
results, typed progress, and `subscriptions/listen`. MCP Tasks, cache-hint
interpretation, and arbitrary partial tool-output streams are outside the
current package surface; progress notifications do not represent partial
results.

---

## 🗺️ Roadmap

### ✅ Implemented

- ✅ `generateText` — full result envelope (text, steps, usage, reasoning, sources, files)
- ✅ `streamText` — complete event taxonomy (20 typed event types), `onAbort` callback
- ✅ `generateObject` / structured output (object, array, choice, json) with native JSON schema
- ✅ `embed` / `embedMany` + `cosineSimilarity`, `wrapEmbeddingModel`
- ✅ `generateImage` (OpenAI gpt-image-2.6-flare)
- ✅ `generateSpeech` (Gemini, OpenAI-compatible speech servers)
- ✅ `transcribe` (OpenAI gpt-transcribe)
- ✅ `rerank`
- ✅ `timeout` parameter on all core functions
- ✅ `customProvider()` for lightweight on-the-fly provider construction
- ✅ Middleware system — 5 built-in language-model middlewares, plus embedding & image model middleware
- ✅ Provider registry (`createProviderRegistry`) — 6 model categories
- ✅ Multi-step agentic loops with tool approval
- ✅ Flutter UI controllers (Chat, Completion, ObjectStream) + 19 prebuilt Material widgets
- ✅ MCP client (Streamable HTTP + stdio transports, prompts, resources, web-safe)
- ✅ Typed provider API errors (`AiApiCallError` with status / type / code / body) across all providers
- ✅ OpenAI (with reasoning options), Anthropic (with thinking options), Google providers
- ✅ Cohere, Mistral, Groq, Ollama, Azure OpenAI providers — all with tools + multimodal
- ✅ Generative UI: OpenUI Lang in Dart (`ai_sdk_openui`) and a Flutter renderer (`open_intelligent_ui`)
- ✅ Comprehensive tests with a 99% line-coverage gate for published package libraries

### 🔜 Planned

- 🔜 Versioned MCP Tasks/polling adapter and richer extension support
- 🔜 Richer attachment widgets (file/image pickers, audio capture)
- 🔜 Dart Edge / Cloudflare Workers support
- 🔜 WebSocket transport for MCP

---

## 🤝 Contributing

Contributions are welcome! Please open an issue first to discuss changes before submitting a PR.

- 🐛 **Bug reports** — use the [Bug Report template](https://github.com/codenameakshay/ai_sdk_dart/blob/main/.github/ISSUE_TEMPLATE/bug_report.md)
- 💡 **Feature requests** — use the [Feature Request template](https://github.com/codenameakshay/ai_sdk_dart/blob/main/.github/ISSUE_TEMPLATE/feature_request.md)
- 💬 **Questions & discussions** — use [GitHub Discussions](https://github.com/codenameakshay/ai_sdk_dart/discussions)

### Running tests

```sh
fvm flutter pub get
make test
make analyze
```

Run `make benchmark` for the structured-stream throughput benchmark.

Or run a smaller set of pinned toolchain smoke checks directly:

```sh
make analyze
fvm dart test packages/ai_sdk_dart/test/
fvm dart test packages/ai_sdk_openai/test/
fvm dart test packages/ai_sdk_anthropic/test/
fvm dart test packages/ai_sdk_google/test/
fvm flutter test examples/flutter_chat/
fvm flutter test examples/advanced_app/
```

---

## Runnable examples

CLI and server examples can read credentials from the process environment. The
repo `make` targets forward those values to the provider factories as
compile-time defines when needed:

```sh
OPENAI_API_KEY=sk-... make run-basic
OPENAI_API_KEY=sk-... make run-mcp
```

Equivalent direct Dart invocation:

```sh
OPENAI_API_KEY=sk-... \
  fvm dart run --define=OPENAI_API_KEY=sk-... examples/basic/lib/main.dart
```

Flutter example apps are different: they read compile-time defines from
`String.fromEnvironment`, so pass keys with `--dart-define`:

```sh
cd examples/flutter_chat && fvm flutter run \
  --dart-define=OPENAI_API_KEY=sk-...

cd examples/advanced_app && fvm flutter run \
  --dart-define=OPENAI_API_KEY=sk-... \
  --dart-define=ANTHROPIC_API_KEY=sk-ant-... \
  --dart-define=GOOGLE_API_KEY=AIza...
```

> The Flutter commands above compile the keys into the client app. Use them for
> local demos only. Production apps should call a trusted backend or fetch
> short-lived provider credentials instead of embedding long-lived secrets.

| Example | Command | What it shows |
|---------|---------|---------------|
| Dart CLI (`examples/basic`) | `OPENAI_API_KEY=sk-... make run-basic` | `generateText`, streaming, structured output, tools, embeddings, middleware |
| Flutter chat (`examples/flutter_chat`) | `cd examples/flutter_chat && fvm flutter run --dart-define=OPENAI_API_KEY=sk-...` | Chat / Completion / Object stream tabs (`ChatController`, `CompletionController`, `ObjectStreamController`), plus Local and Remote conversation tabs backed by `ConversationController` (`LocalConversationBackend` / `RemoteConversationBackend` against `examples/remote_backend`) |
| Flutter chat (web) | `cd examples/flutter_chat && fvm flutter run -d chrome --dart-define=OPENAI_API_KEY=sk-...` | Same as above on Chrome |
| Advanced app (`examples/advanced_app`) | `cd examples/advanced_app && fvm flutter run --dart-define=OPENAI_API_KEY=sk-... --dart-define=ANTHROPIC_API_KEY=sk-ant-... --dart-define=GOOGLE_API_KEY=AIza...` | All providers, tools, image gen, TTS, STT, multimodal, embeddings, completion, object stream, widget gallery, plus a Conversation page (in-memory snapshot restore, interruption, approval turns) and a Responses page (OpenAI Responses API + hosted tools) |
| Advanced app (web) | `cd examples/advanced_app && fvm flutter run -d chrome --dart-define=OPENAI_API_KEY=sk-... --dart-define=ANTHROPIC_API_KEY=sk-ant-... --dart-define=GOOGLE_API_KEY=AIza...` | Same as above on Chrome |
| MCP demo | `make run-mcp` | MCP tool discovery + direct tool calls (works without an API key) |
| Remote backend (`examples/remote_backend`) | `dart run bin/server.dart` | The smallest trusted-backend shape for `ai_sdk_remote`: a scripted Vercel AI SDK UI-message-stream server with no provider keys, used by the Flutter chat app's Remote tab and `packages/ai_sdk_remote/example/example.dart` |
| MCP reference fixture (`examples/mcp_reference`) | `make test-mcp-reference` | Pins the TypeScript MCP SDK server as a local subprocess and qualifies the Dart legacy transport against a real, independent MCP implementation |

---

## Development

Managed with the Dart pub workspace and the repository Makefile:

```sh
fvm flutter pub get
make analyze
make test
```

See [docs/v6-parity-matrix.md](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/v6-parity-matrix.md) for a feature-by-feature parity matrix against Vercel AI SDK v6.

---

## 📄 License

[MIT](https://github.com/codenameakshay/ai_sdk_dart/blob/main/LICENSE)
