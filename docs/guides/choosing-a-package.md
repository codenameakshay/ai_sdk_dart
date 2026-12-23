# Choosing a Dart package for AI

This page describes eight packages for AI in Dart and Flutter, and says when each one fits. We make one of them, [`ai_sdk_dart`](https://pub.dev/packages/ai_sdk_dart), so check what matters to you: every entry links to its source. The order is alphabetical everywhere.

Everything here was read on **23 December 2026**, in the released version that the [numbers](#the-numbers) name. Packages change fast. The sections on [what each one is for](#what-each-one-is-for) age more slowly than the tables.

**If you make one of these packages and something is wrong**, please [open an issue](https://github.com/codenameakshay/ai_sdk_dart/issues). We will correct it.

## Start from your situation

| You have or want | Look at |
|---|---|
| A Flutter app with Gemini, and no server of your own | `firebase_ai`, with `flutter_ai_toolkit` for a chat screen |
| A Dart server with flows, tracing and a developer UI | `genkit` |
| Agents in Dart that switch between vendors | `ai_sdk_dart`, `dartantic_ai`, `genkit`, `langchain` |
| Answers from your own documents: loaders, splitters, vector stores | `langchain` |
| OpenAI only, with its images, realtime sessions, files and batches too | `openai_dart` |
| An agent that sends its screens in the A2UI format | `a2ui_flutter` |
| Tools that ask the user first, on a Dart server with a Flutter chat | `ai_sdk_dart`, `genkit` with your own chat screen |
| `google_generative_ai` in your app today | It is deprecated. See [moving from it](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/moving-from-google-generative-ai.md). |

You can combine them. For example, `genkit` can run on the server while `a2ui_flutter` draws its answers in the app.

## What each one is for

### a2ui_flutter

Draws [A2UI](https://a2ui.org/) messages as Flutter widgets. In A2UI, an agent describes a screen as JSON, and the app draws it with its own components. It calls no model. Its companion [`a2ui_agent`](https://pub.dev/packages/a2ui_agent) prompts a model to write A2UI, in an app or on a Dart server. It is published by the Flutter team's [labs.flutter.dev](https://pub.dev/publishers/labs.flutter.dev), and it replaces [`genui`](https://pub.dev/packages/genui), which is discontinued.

**Better choice when** your agent already speaks A2UI, or when clients that are not written in Flutter must draw the same answers.

### ai_sdk_dart

This project: one API for several model vendors, with separate packages for a chat server, Flutter chat widgets and answers as widgets. It follows the design of the [Vercel AI SDK](https://ai-sdk.dev) and is not made by Vercel.

**Better choice when** you want the server, the approval of tool calls and the Flutter chat from one set of packages, or when you know the Vercel AI SDK. Read [where it is weak](#where-ai_sdk_dart-is-weak) first.

### dartantic_ai

An agent framework by [Chris Sells](https://github.com/csells/dartantic). Its `Agent` works with 10 built-in providers, and you can change the provider in the middle of a conversation. [`dartantic_chat`](https://pub.dev/packages/dartantic_chat) adds Flutter chat widgets, with voice input and attachments.

**Better choice when** you want an agent in Dart that can use many vendors, a chat screen with voice input and attachments, or files and images that a model makes. In a Flutter app, [`dartantic_firebase_ai`](https://pub.dev/packages/dartantic_firebase_ai) calls Gemini through Firebase, without your Gemini key in the app.

### firebase_ai

The Firebase SDK for Gemini, made by Google. The app calls Firebase, and Firebase calls Gemini, so [the Gemini key is not in the app](https://firebase.google.com/docs/ai-logic/migrate-from-google-ai-client-sdks). [App Check](https://firebase.google.com/docs/ai-logic/app-check) limits the calls to your real app.

**Better choice when** Gemini is enough and you want no server of your own. It is one of the two packages that [Google recommends](https://ai.google.dev/gemini-api/docs/libraries) for Gemini in Dart. It also has the Live API for speech.

### flutter_ai_toolkit

A chat screen for Flutter from [labs.flutter.dev](https://pub.dev/publishers/labs.flutter.dev), with voice input, attachments and saved chats. It comes with a provider for `firebase_ai`, and an interface for your own.

**Better choice when** you want a chat screen on Firebase, or a chat screen that you connect to your own model code.

### genkit

Google's framework for AI in Dart, which also exists for TypeScript, Go and Python (a preview). You write flows, and the developer UI shows their traces. In a Flutter app, [`genkit_firebase_ai`](https://pub.dev/packages/genkit_firebase_ai) calls Gemini through Firebase. It is the other package that [Google recommends](https://ai.google.dev/gemini-api/docs/libraries) for Gemini in Dart.

**Better choice when** the AI logic runs on your server and you want tracing, or when other parts of your system use Genkit in another language.

### langchain

An unofficial Dart port of [LangChain](https://github.com/langchain-ai/langchain) by David Miguel Lozano. It connects models, prompts, document loaders, text splitters, vector stores and retrievers into chains.

**Better choice when** answers must come from your own documents. It has [integrations](https://pub.dev/packages/langchain/versions/0.9.0#vector-stores) for vector stores such as Chroma, Pinecone and Supabase.

### openai_dart

A client for the OpenAI API, also by David Miguel Lozano. Next to text, it covers images, audio, realtime sessions, files, batches, webhooks and hosted agents. Its author makes similar clients for [other vendors](https://pub.dev/publishers/davidmiguel.com/packages).

**Better choice when** you use one vendor and want most of its API with Dart types, without a layer in between. Its README [lists what is missing](https://pub.dev/packages/openai_dart/versions/14.0.0#api-coverage).

## Features

"Not found" means that we did not find it in the source, README and changelog of that version, or in the docs of the package, on 23 December 2026. It can still exist, or be easy to build. All packages that call a model can stream its answer.

| | a2ui_flutter | ai_sdk_dart | dartantic_ai | firebase_ai | flutter_ai_toolkit | genkit | langchain | openai_dart |
|---|---|---|---|---|---|---|---|---|
| **Models** | None: [it draws messages](https://pub.dev/packages/a2ui_flutter/versions/0.8.0) | [Claude, Gemini, OpenAI, Azure, Mistral, Groq, Cohere, Ollama](https://github.com/codenameakshay/ai_sdk_dart#providers) | [10 providers](https://docs.dartantic.ai/providers), such as OpenAI, Google, Anthropic, Mistral, Cohere, Ollama, xAI | [Gemini](https://firebase.google.com/docs/ai-logic) | [`firebase_ai`](https://pub.dev/packages/flutter_ai_toolkit/versions/1.2.0), or your own | [Gemini, Vertex AI](https://pub.dev/packages/genkit_google_genai/versions/1.2.0), [Claude](https://pub.dev/packages/genkit_anthropic), [OpenAI, xAI, DeepSeek](https://pub.dev/packages/genkit_openai/versions/1.0.3) and hosts with an OpenAI-compatible API | [Claude, Gemini, Vertex AI, Mistral, Ollama, OpenAI](https://pub.dev/packages/langchain/versions/0.9.0#chat-models) | [OpenAI](https://pub.dev/packages/openai_dart/versions/14.0.0), also through Azure and Vertex |
| **Runs your tools for you** | – | [Yes](https://github.com/codenameakshay/ai_sdk_dart#tools-approval-and-agents) | [Yes](https://docs.dartantic.ai/agentic-behavior) | [In a chat](https://pub.dev/documentation/firebase_ai/5.3.0/firebase_ai/AutoFunctionDeclaration-class.html) | [It calls your `onFunctionCall`](https://pub.dev/documentation/flutter_ai_toolkit/1.2.0/flutter_ai_toolkit/FirebaseProvider-class.html) | [Yes](https://pub.dev/packages/genkit/versions/1.0.3#define-tools) | [Yes](https://pub.dev/documentation/langchain/0.9.0/langchain/AgentExecutor-class.html) | [Your code runs them](https://pub.dev/packages/openai_dart/versions/14.0.0#responses-api). For [hosted agents](https://pub.dev/packages/openai_dart/versions/14.0.0#agents-and-vaults), it calls the handlers that you pass. |
| **Asks before a tool runs** | – | [Yes](https://github.com/codenameakshay/ai_sdk_dart#tools-approval-and-agents) | Not found | Not found as a feature. A plain [`FunctionDeclaration`](https://firebase.google.com/docs/ai-logic/function-calling?platform=flutter) leaves the call to your code. | Not found as a feature. `onFunctionCall` is your code. | Yes: [interrupts](https://pub.dev/packages/genkit/versions/1.0.3#interrupts) and [`toolApproval`](https://pub.dev/packages/genkit_middleware/versions/1.0.3#tool-approval-middleware) | Not found | Not found for your functions. For MCP tools that OpenAI runs, it has [approval requests](https://pub.dev/packages/openai_dart/versions/14.0.0#agents-and-vaults). |
| **Output that follows a schema** | – | [Your class](https://github.com/codenameakshay/ai_sdk_dart#structured-output) | [Your class](https://docs.dartantic.ai/typed-output) | [JSON text](https://pub.dev/documentation/firebase_ai/5.3.0/firebase_ai/GenerationConfig-class.html) | Not found | [Your class](https://pub.dev/packages/genkit/versions/1.0.3#simulated-constrained-generation) | [A JSON map](https://pub.dev/documentation/langchain_core/0.5.0/output_parsers/JsonOutputParser-class.html). The schema goes into the [options of the model](https://pub.dev/documentation/langchain_google/0.8.0/langchain_google/ChatGoogleGenerativeAIOptions-class.html). | [JSON text](https://pub.dev/packages/openai_dart/versions/14.0.0#responses-api), or your class with [hosted agents](https://pub.dev/packages/openai_dart/versions/14.0.0#agents-and-vaults) |
| **Agents** | – | [Yes](https://github.com/codenameakshay/ai_sdk_dart#tools-approval-and-agents) | [Yes](https://docs.dartantic.ai/agentic-behavior) | Not found | Not found | [Yes, with sessions; experimental](https://pub.dev/packages/genkit/versions/1.0.3#experimental-apis) | [Yes](https://pub.dev/documentation/langchain/0.9.0/langchain/ToolsAgent-class.html) | [Agents that OpenAI runs](https://pub.dev/packages/openai_dart/versions/14.0.0#agents-and-vaults) |
| **Chat widgets for Flutter** | Not found; its example app has a chat | [Yes](https://github.com/codenameakshay/ai_sdk_dart#build-a-flutter-chat), without voice input or a file picker | [Yes](https://pub.dev/packages/dartantic_chat), in `dartantic_chat` | In `flutter_ai_toolkit` | [Yes](https://pub.dev/documentation/flutter_ai_toolkit/1.2.0/flutter_ai_toolkit/LlmChatView-class.html) | Not found | Not found | Not found |
| **Answers as widgets** | [Yes, A2UI](https://pub.dev/packages/a2ui_flutter/versions/0.8.0) | [Yes, OpenUI Lang](https://github.com/codenameakshay/ai_sdk_dart#answers-as-widgets) | [You build the widget](https://docs.dartantic.ai/dartantic-chat/feature-integration) | Not found | [You build the widget](https://pub.dev/documentation/flutter_ai_toolkit/1.2.0/flutter_ai_toolkit/LlmChatView-class.html) | [Yes, A2UI](https://pub.dev/packages/genkit_a2ui), drawn by `a2ui_flutter`; experimental | Not found | Not found |
| **HTTP handler for a Dart server** | Not found | [Yes](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_server/README.md) | Not found | Not needed: [Firebase is in between](https://firebase.google.com/docs/ai-logic/app-check) | Not found | [Yes](https://pub.dev/packages/genkit/versions/1.0.3#serving-over-http) | Not found | Not found |
| **Tools from MCP servers** | – | [Yes](https://github.com/codenameakshay/ai_sdk_dart#mcp) | [Yes](https://pub.dev/documentation/dartantic_ai/3.4.2/dartantic_ai/McpClient-class.html) | Not found | Not found | [Yes](https://pub.dev/packages/genkit_mcp/versions/1.0.3), and it can be a server | Not found | [Servers that OpenAI connects to](https://pub.dev/packages/openai_dart/versions/14.0.0) |
| **Runs without a vendor account** | [Yes](https://pub.dev/packages/a2ui_flutter/versions/0.8.0) | [Ollama, or a mock model](https://github.com/codenameakshay/ai_sdk_dart#start-without-a-key) | [Ollama](https://docs.dartantic.ai/providers) | No: it needs a Firebase project, which [can be on the no-cost plan](https://firebase.google.com/docs/ai-logic/pricing) | [`EchoProvider`](https://pub.dev/documentation/flutter_ai_toolkit/1.2.0/flutter_ai_toolkit/EchoProvider-class.html), or your own provider | [A model that you define](https://pub.dev/documentation/genkit/1.0.3/genkit/Genkit/defineModel.html). Its docs also allow [your own OpenAI-compatible host](https://pub.dev/packages/genkit_openai/versions/1.0.3#openai-compatible-apis). We did not try it. | [Ollama](https://pub.dev/packages/langchain_ollama), or a [fake model](https://pub.dev/documentation/langchain_core/0.5.0/chat_models/FakeChatModel-class.html) | Its docs allow [your own OpenAI-compatible host](https://pub.dev/packages/openai_dart/versions/14.0.0#other-model-apis). We did not try it. |

The column for `ai_sdk_dart` is about version 3.3.0, which this page came with.

**Whatever you choose, do not put a vendor's key in an app.** Anyone who has the app can read it. Use Firebase, or a server of your own.

## Where ai_sdk_dart is weak

- **It is young.** Its first release was on 17 March 2026.
- **Few people use it.** Compare the [numbers](#the-numbers).
- **It has one maintainer.** `firebase_ai` and `genkit` are made by Google.
- **Only Claude and Gemini are tested against the live APIs.** OpenAI, Azure, Mistral, Groq, Cohere and Ollama are tested with fakes and recorded formats. The [results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md) name each check.
- **A broken stream cannot be resumed.** The user has to ask again.
- **A stopped chat can forget tools that already ran.** This happens when the model called several tools at once, and the user stops while another one still runs or waits for an approval. A tool that must not run twice has to [check that itself](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_flutter_ui/README.md).
- **No parts for search in your own documents**: it has embeddings and reranking, but no document loaders, text splitters or vector stores. `langchain` has them.
- **No voice input and no file picker** in its chat widgets. `flutter_ai_toolkit` and `dartantic_chat` have both.
- **No developer UI, and no ready-made export of traces.** It exports metrics. For traces, you write the recorder yourself. `genkit` has a developer UI that shows them.
- **No released realtime speech.** A package for OpenAI Realtime is a preview that is not on pub.dev. `firebase_ai` and `openai_dart` have realtime sessions.
- **`generateImage` works with OpenAI only.**
- **With Cohere and Ollama, the schema of an answer is only part of the prompt.** The other providers get it as a setting.
- **Also missing:** MCP Tasks, MCP over WebSocket, and Cloudflare Workers.

## The numbers

Read from pub.dev on 23 December 2026. They are old by now: each link in the last column has today's. Downloads count automatic builds too, and an older package has had more time to collect likes.

| Package | Version | Released | First release | Likes | Downloads in 30 days | Publisher | Today |
|---|---|---|---|---|---|---|---|
| `a2ui_flutter` | 0.8.0 | 22 Dec 2026 | Aug 2026 | 25 | 40,504 | labs.flutter.dev | [Score](https://pub.dev/packages/a2ui_flutter/score) |
| `ai_sdk_dart` | 3.1.0 | 11 Nov 2026 | Mar 2026 | 0 | 515 | hashstudios.dev | [Score](https://pub.dev/packages/ai_sdk_dart/score) |
| `dartantic_ai` | 3.4.2 | 2 Jul 2026 | Apr 2025 | 61 | 5,928 | sellsbrothers.com | [Score](https://pub.dev/packages/dartantic_ai/score) |
| `firebase_ai` | 5.3.0 | 14 Dec 2026 | May 2025 | 128 | 117,286 | firebase.google.com | [Score](https://pub.dev/packages/firebase_ai/score) |
| `flutter_ai_toolkit` | 1.2.0 | 19 Nov 2026 | Sep 2024 | 246 | 9,998 | labs.flutter.dev | [Score](https://pub.dev/packages/flutter_ai_toolkit/score) |
| `genkit` | 1.0.3 | 19 Nov 2026 | Apr 2025 | 88 | 82,432 | genkit.dev | [Score](https://pub.dev/packages/genkit/score) |
| `langchain` | 0.9.0 | 27 Aug 2026 | Jun 2023 | 306 | 3,271 | langchaindart.dev | [Score](https://pub.dev/packages/langchain/score) |
| `openai_dart` | 14.0.0 | 13 Dec 2026 | Oct 2023 | 139 | 43,922 | davidmiguel.com | [Score](https://pub.dev/packages/openai_dart/score) |

**Left out:** `genui`, because `a2ui_flutter` replaces it, and `google_generative_ai`, because it is deprecated. Clients for one other vendor, such as [`anthropic_sdk_dart`](https://pub.dev/packages/anthropic_sdk_dart), are close to `openai_dart` in purpose.
