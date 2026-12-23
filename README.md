# AI SDK Dart

Call AI models from Dart and Flutter through one API, and show their answers, tool calls and approvals as Flutter widgets.

[![pub.dev](https://img.shields.io/pub/v/ai_sdk_dart.svg)](https://pub.dev/packages/ai_sdk_dart)
[![CI](https://github.com/codenameakshay/ai_sdk_dart/actions/workflows/ci.yml/badge.svg)](https://github.com/codenameakshay/ai_sdk_dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/codenameakshay/ai_sdk_dart/blob/main/LICENSE)

This is a community project inspired by the [Vercel AI SDK](https://ai-sdk.dev). It is not made by Vercel.

<p><img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/docs/screenshots/readme_chat.webp" width="400" alt="A Flutter chat. The user asks how the shop did this spring, and the answer is a card with a bar chart and two buttons."></p>

```dart
import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'), // or Gemini, OpenAI, Ollama and more
  prompt: 'What should I wear in Paris today?',
  tools: {'getWeather': getWeather}, // your own Dart function
  maxSteps: 5,
);
print(result.text); // It is sunny and 18°C. A light jacket is enough.
```

**Start here:** [without a key](#start-without-a-key) · [with a real model](#use-a-real-model) · [a Flutter chat](#build-a-flutter-chat) · [ship it](#ship-it-without-a-key-in-the-app)

## Start without a key

This needs only Dart 3.11.1 or later. **No model answers here:** a mock plays one, with fixed answers. Everything else is real: the SDK decodes the tool call, runs your function and sends the result back.

```sh
dart create -t console hello_ai
cd hello_ai
dart pub add ai_sdk_dart
```

Replace `bin/hello_ai.dart` with this:

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';

Future<void> main() async {
  final result = await generateText(
    model: MockLanguageModelV4(
      responses: [
        [mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'})],
        [mockText('It is sunny and 18°C. A light jacket is enough.')],
      ],
    ),
    prompt: 'What should I wear in Paris today?',
    tools: {'getWeather': getWeather},
    maxSteps: 5,
  );
  print(result.text);
}

final getWeather = tool(
  description: 'Get the weather in a city.',
  inputSchema: jsonSchema({
    'type': 'object',
    'properties': {'city': {'type': 'string'}},
    'required': ['city'],
  }),
  execute: (input, _) async {
    print('Your function ran for ${input['city']}.');
    return 'Sunny, 18°C';
  },
);
```

Run it with `dart run`:

```text
Your function ran for Paris.
It is sunny and 18°C. A light jacket is enough.
```

## Use a real model

Make a key in the [Claude Console](https://platform.claude.com/settings/keys). The Claude API has no free tier, but one run of this script costs less than one US cent.

```sh
dart create -t console hello_claude
cd hello_claude
dart pub add ai_sdk_dart ai_sdk_anthropic
```

Replace `bin/hello_claude.dart` with this:

```dart
import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';

Future<void> main() async {
  final claude = AnthropicProvider(
    apiKey: Platform.environment['ANTHROPIC_API_KEY'],
  );
  final result = await streamText(
    model: claude('claude-haiku-5-5'),
    prompt: 'Explain Dart isolates in three sentences.',
  );
  await for (final text in result.textStream) {
    stdout.write(text);
  }
  stdout.writeln();
  claude.dispose();
}
```

```sh
export ANTHROPIC_API_KEY=your-key
dart run
```

The answer appears piece by piece. For another provider, change the package, the provider and the model id: see [Providers](#providers). To use Claude in the first script too, create `claude` there as above, and pass `model: claude('claude-haiku-5-5')` instead of the mock.

## Build a Flutter chat

A chat that asks the user before a tool runs. It needs no key, because a mock plays the model here too, with fixed answers.

```sh
flutter create hello_chat
cd hello_chat
flutter pub add ai_sdk_dart ai_sdk_flutter_ui
```

Delete `test/widget_test.dart`, which tests the counter of the template. Then replace `lib/main.dart` with this:

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MyApp());

final chat = ChatController();

final agent = ToolLoopAgent(
  model: MockLanguageModelV4(
    responses: [
      [mockToolCall(toolName: 'bookTable', input: {'guests': 2})],
      [mockText('I am a mock, so I always say this. Connect a real model next.')],
    ],
  ),
  tools: {'bookTable': bookTable},
  maxSteps: 5,
);

final bookTable = tool(
  description: 'Book a table at the restaurant.',
  inputSchema: jsonSchema({
    'type': 'object',
    'properties': {'guests': {'type': 'integer'}},
    'required': ['guests'],
  }),
  approvalPolicy: ToolApprovalPolicy.always, // ask the user first
  execute: (input, _) async => 'Booked for ${input['guests']}.',
);

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Table for two')),
      body: AiChatScaffold(
        controller: chat,
        agent: agent,
        emptyState: const Center(child: Text('Ask for a table for two.')),
      ),
    ),
  );
}
```

Run it with `flutter run -d chrome`, or on any device. Send any message, and the app asks you to approve or deny `bookTable`. Approve it, and your function runs: the card shows "Booked for 2." Deny it, and the card shows that the call was refused. The mock says the same either way.

This needs Flutter 3.44 or later. Before Flutter 3.50, `flutter create` does not add [`material_ui`](https://pub.dev/packages/material_ui), so run `flutter pub add material_ui` too. Our widgets also work in an app that still uses `package:flutter/material.dart`: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

## Ship it without a key in the app

Anyone can read a key out of an app or a web page, so keep it on a server. [`ai_sdk_server`](https://pub.dev/packages/ai_sdk_server) turns a run into a chat backend, and [`ai_sdk_remote`](https://pub.dev/packages/ai_sdk_remote) connects the app to it.

**The server**, in a new `dart create -t console chat_server` with `dart pub add ai_sdk_dart ai_sdk_anthropic ai_sdk_server`:

```dart
import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';

Future<void> main() async {
  final env = Platform.environment;
  final claude = AnthropicProvider(apiKey: env['ANTHROPIC_API_KEY']);
  final chat = ChatHandler(
    secret: env['CHAT_SECRET']!, // from: openssl rand -base64 32
    // Check your own user session here, and return the user's id.
    authenticate: (request) =>
        request.headers['authorization'] == 'Bearer demo' ? 'user-1' : null,
    run: (turn) => streamText(
      model: claude('claude-haiku-5-5'),
      messages: turn.messages,
      tools: turn.tools,
      maxSteps: 5,
      maxOutputTokens: 1000,
      abortSignal: turn.abortSignal,
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  server.listen(chat.serve);
  print('Listening on http://127.0.0.1:8080/chat');
}
```

```sh
export ANTHROPIC_API_KEY=your-key
export CHAT_SECRET=$(openssl rand -base64 32)
dart run
```

**The app:** in the [Flutter chat](#build-a-flutter-chat) above, run `flutter pub add ai_sdk_conversation ai_sdk_remote`. Then delete `agent`, `bookTable` and the two `ai_sdk_dart` imports, and replace `chat` and the `body:` of the `Scaffold`:

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

final chat = ConversationController(
  RemoteConversationBackend(
    transport: RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:8080/chat'),
      authHeaders: () => {'Authorization': 'Bearer demo'}, // your user's token
    ),
    initial: Conversation(id: 'chat-1', messages: const []),
  ),
);

final body = AiChatScaffold.conversation(conversationController: chat);
```

- **In a browser**, the server must also send CORS headers. **On macOS**, the app needs the `com.apple.security.network.client` entitlement. In the Android emulator, your computer is `10.0.2.2`.
- **Before you deploy**, replace the `demo` token with your own sign-in. The [server guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_server/README.md) covers this, CORS, tools with approval, limits, and what the server does not protect.
- The [example backend](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/remote_backend) has all of it, and runs without a key.

## Tools, approval and agents

A tool is a Dart function with a JSON schema. The SDK decodes the input, runs the function and gives the result to the model, for up to `maxSteps` model calls. The default is 1, so set it when you use tools.

- **Approval:** `approvalPolicy: ToolApprovalPolicy.always` stops the run and asks. `conditional` asks the tool's `needsApproval` for each call.
- **Your data:** `toolWithContext` gives a tool a value, such as the user's id, that the model never sees.
- **More than one call in a step:** they run one after another. `maxToolConcurrency: 4` runs up to 4 at a time.
- **Agents:** a `ToolLoopAgent` keeps a model, its `instructions` and its tools together. Call `generate` or `stream` on it, or give it to a `ChatController` as in the chat above.

## Structured output

```dart
final result = await generateObject(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'What is the capital of Japan?',
  schema: Schema(
    jsonSchema: const {
      'type': 'object',
      'properties': {'capital': {'type': 'string'}},
      'required': ['capital'],
      'additionalProperties': false,
    },
    fromJson: (json) => json['capital'] as String, // or your own class
  ),
);
print(result.object); // Tokyo
```

`streamObject` gives you the parts that have arrived so far. `Output.object`, `Output.array` and `Output.choice` do the same inside `generateText` and `streamText`, together with tools. The schema goes to the model; [`ai_sdk_json_schema`](https://pub.dev/packages/ai_sdk_json_schema) also checks the answer against it on your side.

## Answers as widgets

The model can answer in OpenUI Lang instead of prose. [`open_intelligent_ui`](https://pub.dev/packages/open_intelligent_ui) draws it as Flutter widgets while it arrives: cards, forms, charts, tables, maps. The picture at the top shows such a chat, with answers that we wrote by hand. For a local test in [Build a Flutter chat](#build-a-flutter-chat), run `flutter pub add open_intelligent_ui` and change three places (`model` is a real model):

```dart
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

final agent = ToolLoopAgent(
  model: model,
  instructions: intelligentUi.systemPrompt(chatPrompt), // 1. teach the language
);
final answers = OpenUiChat(controller: chat, agent: agent); // 2. read it

final body = AiChatScaffold(
  controller: chat,
  agent: agent,
  chatMessageBuilder: answers.buildMessage, // 3. draw it
);
```

In production, keep the model on your server and build the instructions with [`ai_sdk_openui`](https://pub.dev/packages/ai_sdk_openui). Images and map tiles load nothing from the network until you allow it. Models like to add photos: they show once you set a photo search and an image loader, and take no space until then. See the [guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/open_intelligent_ui/README.md), including the web view you can leave out, and the [gallery app](https://github.com/codenameakshay/ai_sdk_dart/tree/main/packages/open_intelligent_ui/example).

## MCP

[`ai_sdk_mcp`](https://pub.dev/packages/ai_sdk_mcp) gives the tools of a [Model Context Protocol](https://modelcontextprotocol.io) server to any model: `await client.tools()` returns a map that you pass as `tools:`. It connects over HTTP, or over stdio on desktop and servers.

## Providers

| Package | Example model | Structured output | Embeddings | `reasoning` setting | Also |
|---|---|---|---|---|---|
| [`ai_sdk_anthropic`](https://pub.dev/packages/ai_sdk_anthropic) | `anthropic('claude-haiku-5-5')` | Native | No | Yes | |
| [`ai_sdk_google`](https://pub.dev/packages/ai_sdk_google) | `google('gemini-3.5-flash-lite')` | Native | Yes | Yes | Speech |
| [`ai_sdk_openai`](https://pub.dev/packages/ai_sdk_openai) | `openai.responses('gpt-6-luna')` | Native | Yes | Yes | Images, transcription, files, batches, hosted tools |
| [`ai_sdk_azure`](https://pub.dev/packages/ai_sdk_azure) | your deployment | Native | Yes | With `responses` only | |
| [`ai_sdk_mistral`](https://pub.dev/packages/ai_sdk_mistral) | `mistral('mistral-small-latest')` | Native | Yes | No | |
| [`ai_sdk_groq`](https://pub.dev/packages/ai_sdk_groq) | `groq('openai/gpt-oss-20b')` | Native | No | No | |
| [`ai_sdk_cohere`](https://pub.dev/packages/ai_sdk_cohere) | `cohere('command-a-plus-05-2026')` | By prompt | Yes | No | Reranking |
| [`ai_sdk_ollama`](https://pub.dev/packages/ai_sdk_ollama) | a model on your machine, no key | By prompt | Yes | No | |

All of them do text, streaming, tools and image input, as far as the model you pick can. "Native" means that the provider gets your schema; "by prompt" means that the schema is only part of the instructions.

**What is tested:** Claude and Gemini are checked against the live APIs, last on 22 December 2026. The [results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md) name each model and each check, and what no check covers. **OpenAI, Azure, Mistral, Groq, Cohere and Ollama are not tested live.** Their tests use fakes and recorded wire formats.

For your own provider, start from [`ai_sdk_openai_compatible`](https://pub.dev/packages/ai_sdk_openai_compatible) or [`ai_sdk_provider`](https://pub.dev/packages/ai_sdk_provider).

**Two ways to pass a key:** create the provider yourself and pass `apiKey:`, as the starts above do. Or use the ready-made `anthropic(...)`, `google(...)` and so on. They do not read the environment. They need the key when the program is compiled: `dart run --define=ANTHROPIC_API_KEY=your-key bin/main.dart`. Name the file: without it, Dart ignores the key.

## Errors, deadlines and testing

- **Errors:** a request that the provider refuses throws an `AiApiCallError` with its `message` and `statusCode`. A request that still fails after the retries throws an `AiRetryError`.
- **Deadlines:** `timeout: const TimeoutConfiguration(total: Duration(seconds: 30))`. You can also limit a `step`, the wait for the `firstChunk`, the wait between two pieces (`chunk`), and each `tool`.
- **Cancellation:** pass a `CancellationToken` as `abortSignal:` and call its `cancel()`. This stops the request too.
- **Testing:** the mock from the starts above is in `package:ai_sdk_dart/test.dart`, so your tests need no key and no network. It records what it received in `generateCalls` and `streamCalls`. In a widget test of a `ChatController` chat, tap the send button and wait for the answer inside one `tester.runAsync`.

## Packages

Besides the providers above:

| For | Package |
|---|---|
| Models, tools, agents, embeddings, middleware, registry | [`ai_sdk_dart`](https://pub.dev/packages/ai_sdk_dart) |
| Chat widgets and controllers | [`ai_sdk_flutter_ui`](https://pub.dev/packages/ai_sdk_flutter_ui) |
| A chat backend in Dart | [`ai_sdk_server`](https://pub.dev/packages/ai_sdk_server) |
| An app that talks to that backend, or to one made with the JavaScript `ai` package | [`ai_sdk_remote`](https://pub.dev/packages/ai_sdk_remote) |
| Saving and restoring chats | [`ai_sdk_conversation`](https://pub.dev/packages/ai_sdk_conversation) |
| Answers as widgets, everything included | [`open_intelligent_ui`](https://pub.dev/packages/open_intelligent_ui) |
| The same in parts, for a smaller app | [`_core`](https://pub.dev/packages/open_intelligent_ui_core), [`_chat`](https://pub.dev/packages/open_intelligent_ui_chat), [`_maps`](https://pub.dev/packages/open_intelligent_ui_maps), [`_math`](https://pub.dev/packages/open_intelligent_ui_math), [`_web`](https://pub.dev/packages/open_intelligent_ui_web) |
| OpenUI Lang without Flutter | [`ai_sdk_openui`](https://pub.dev/packages/ai_sdk_openui) |
| MCP servers | [`ai_sdk_mcp`](https://pub.dev/packages/ai_sdk_mcp) |
| Checking JSON against a schema | [`ai_sdk_json_schema`](https://pub.dev/packages/ai_sdk_json_schema) |
| Metrics for OpenTelemetry | [`ai_sdk_telemetry`](https://pub.dev/packages/ai_sdk_telemetry) |
| OpenAI Realtime sessions | [`ai_sdk_realtime`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/packages/ai_sdk_realtime), a preview that is not on pub.dev |

All packages are released together. Keep the ones you use on the same version.

**Not there yet:** resuming a stream after the connection broke, MCP Tasks, MCP over WebSocket, Cloudflare Workers, and widgets that pick files or record audio.

## More

- **With a coding assistant:** run `dart run skills@ get --all --agent claude` in your project, or name another assistant, such as `cursor`, `codex` or `copilot`. It installs the rules that `ai_sdk_dart`, `ai_sdk_flutter_ui` and your other packages ship for it.
- **Coming from another package?** [Moving from google_generative_ai](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/moving-from-google-generative-ai.md) shows each call before and after. [Choosing a package](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/choosing-a-package.md) compares eight Dart AI packages and says when another one fits better.
- **Upgrade:** [from 3.x to 4.0.0](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md) (about the Flutter packages), [from 2.x to 3.x](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/migration/v2-to-v3.md), [from 1.x to 2.0](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/migration-2.0.md) (from 1.x, do this one first), and the [releases](https://github.com/codenameakshay/ai_sdk_dart/releases). Each package has its own changelog.
- **If you know the Vercel AI SDK:** a [feature comparison with v6](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/v6-parity-matrix.md) and a [contract comparison with v7](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/v3-contract-matrix.md).
- **Examples that need no key:** the [showcase](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/showcase), a trip planner whose answers are maps, sliders and forms, with recorded answers from Claude and Gemini; the [chat backend](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/remote_backend); and the [widget gallery](https://github.com/codenameakshay/ai_sdk_dart/tree/main/packages/open_intelligent_ui/example), which draws 45 sample answers as widgets.
- **Examples that need an OpenAI key:** the [command line tour](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/basic) with 15 short demos, a [Flutter chat](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/flutter_chat), and an [advanced app](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/advanced_app) with images, transcription and web search. Anyone who gets a build of the two Flutter apps can read your key out of it, so keep those builds to yourself.

## Contributing

Ask in [Discussions](https://github.com/codenameakshay/ai_sdk_dart/discussions), or [open an issue](https://github.com/codenameakshay/ai_sdk_dart/issues) before a larger change. With [FVM](https://fvm.app), run `fvm flutter pub get`, then `make test`, `make analyze` and `make format-check`. CI also needs a test coverage of at least 99%.

License: [MIT](https://github.com/codenameakshay/ai_sdk_dart/blob/main/LICENSE).
