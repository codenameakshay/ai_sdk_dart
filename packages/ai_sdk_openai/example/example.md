# ai_sdk_openai examples

## Installation

```sh
dart pub add ai_sdk_dart ai_sdk_openai
```

The top-level `openai` factory reads
`const String.fromEnvironment('OPENAI_API_KEY')`. Use it with
`fvm dart run --define=OPENAI_API_KEY=sk-... bin/app.dart`, or read
`Platform.environment['OPENAI_API_KEY']` yourself and pass `apiKey:` to
`OpenAIProvider` in server and CLI apps.

---

## Text generation

`openai.responses(modelId)` returns a `LanguageModelV4` backed by the OpenAI
Responses API. Use it for the GPT-6 models:

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'Say hello from AI SDK Dart!',
);
print(result.text);
print('tokens used: ${result.usage}');
```

---

## Chat Completions

`openai(modelId)` and `openai.chat(modelId)` send Chat Completions requests.
They work with `generateText` and `streamText` in the same way. A GPT-6 or later ID
adds a `compatibility` warning here, so use a model such as `gpt-5.4-mini`:

```dart
final result = await generateText(
  model: openai.chat('gpt-5.4-mini'),
  prompt: 'Say hello from AI SDK Dart!',
);
print(result.text);
```

---

## Hosted tools (Responses API)

The Responses API exposes server-side tools as
`LanguageModelV4ProviderDefinedTool` subclasses, passed via
`providerDefinedTools:` (a `List`, separate from the `tools:` map) — they
require `openai.responses(...)`, not `openai(...)`:

```dart
final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'What happened in the news today?',
  providerDefinedTools: [OpenAIWebSearchTool()],
);
print(result.text);
```

| Tool | Purpose |
|------|---------|
| `OpenAIWebSearchTool({userLocation, searchContextSize})` | Web search grounding |
| `OpenAIFileSearchTool({required vectorStoreIds, maxNumResults})` | Search over uploaded vector stores |
| `OpenAICodeInterpreterTool({container})` | Runs model-written code in an OpenAI container |
| `OpenAIMcpTool({required serverLabel, required serverUrl, allowedTools, requireApproval, headers})` | Connects to a remote MCP server |

```dart
final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'Search our docs and summarize the onboarding steps.',
  providerDefinedTools: [
    OpenAIFileSearchTool(vectorStoreIds: ['vs_123']),
    OpenAICodeInterpreterTool(),
    OpenAIMcpTool(serverLabel: 'docs', serverUrl: 'https://mcp.example.com'),
  ],
);
```

---

## Streaming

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

---

## Structured output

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
        // OpenAI's strict mode needs both of these lines.
        'required': ['capital', 'currency'],
        'additionalProperties': false,
      },
      fromJson: (json) => json,
    ),
  ),
);
print(result.output); // {capital: Tokyo, currency: JPY}
```

---

## Tools (multi-step agent)

```dart
final result = await generateText(
  model: openai.responses('gpt-6-luna'),
  prompt: 'What is the weather in Paris?',
  maxSteps: 5,
  tools: {
    'getWeather': tool<Map<String, dynamic>, String>(
      description: 'Get current weather for a city.',
      inputSchema: Schema<Map<String, dynamic>>(
        jsonSchema: const {
          'type': 'object',
          'properties': {'city': {'type': 'string'}},
          'required': ['city'],
        },
        fromJson: (json) => json,
      ),
      execute: (input, _) async => 'Sunny, 18°C in ${input['city']}',
    ),
  },
);
print(result.text);
```

---

## Embeddings

```dart
final a = await embed(
  model: openai.embedding('text-embedding-3-small'),
  value: 'Hello, world!',
);
final b = await embed(
  model: openai.embedding('text-embedding-3-small'),
  value: 'Hi there!',
);
print('similarity: ${cosineSimilarity(a.embedding, b.embedding)}');
```

---

## Image generation

```dart
final result = await generateImage(
  model: openai.image('gpt-image-2.6-flare'),
  prompt: 'A futuristic city skyline at sunset, digital art.',
);
print('${result.image.bytes.length} bytes of ${result.image.mediaType}');
```

---

## Speech synthesis (TTS)

`openai.speech(modelId)` sends requests to `/v1/audio/speech`. OpenAI
[shuts down](https://developers.openai.com/api/docs/deprecations#2026-10-01-text-to-speech-models)
every model on that endpoint on January 6, 2027. Its replacement,
`gpt-realtime-2.1-mini`, needs the Realtime API and does not work here.

Other servers use the same endpoint format. Set `baseUrl` and use a model and a
voice from that server, for example
[Groq](https://console.groq.com/docs/text-to-speech):

```dart
import 'dart:io';

final speechServer = OpenAIProvider(
  apiKey: Platform.environment['GROQ_API_KEY'],
  baseUrl: 'https://api.groq.com/openai/v1',
);

final result = await generateSpeech(
  model: speechServer.speech('canopylabs/orpheus-v1-english'),
  text: 'Hello from AI SDK Dart!',
  voice: 'troy',
  format: 'wav',
);
// result.audio is a Uint8List of WAV audio bytes
await File('output.wav').writeAsBytes(result.audio);
```

---

## Transcription

```dart
import 'dart:io';
import 'dart:typed_data';

final audioBytes = await File('recording.mp3').readAsBytes();
final result = await transcribe(
  model: openai.transcription('gpt-transcribe'),
  audio: audioBytes,
  audioMediaType: 'audio/mpeg',
);
print(result.text);
```

---

## Custom base URL (Azure / compatible endpoint)

```dart
final azureModel = OpenAIProvider(
  apiKey: 'your-azure-key',
  baseUrl: 'https://my-resource.openai.azure.com/openai/deployments/my-deployment/v1',
).call('my-deployment');

final result = await generateText(
  model: azureModel,
  prompt: 'Hello from Azure OpenAI!',
);
```

---

## File and batch lifecycle

- **[files_lifecycle.dart](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_openai/example/files_lifecycle.dart)** — uploads a file through `provider.files()`, downloads its content, and explicitly deletes it.
- **[batch_lifecycle.dart](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_openai/example/batch_lifecycle.dart)** — creates a Responses batch through `provider.batches()`, checks its status, and reads the result file once it reaches a terminal state.

---

## Runnable example apps

- **[`examples/basic`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/basic)** — Dart CLI covering all core APIs
- **[`examples/advanced_app`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/advanced_app)** — Flutter app with OpenAI image generation, transcription and embeddings
