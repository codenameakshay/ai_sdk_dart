# ai_sdk_groq

Groq provider for [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart). Run GPT-OSS, Qwen, and other open models at ultra-low latency via the Groq API.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^3.2.0
  ai_sdk_groq: ^3.2.0
```

## Usage

The top-level `groq` factory reads
`const String.fromEnvironment('GROQ_API_KEY')`. Use it with
`fvm dart run --define=GROQ_API_KEY=gsk_... bin/app.dart`, or read
`Platform.environment['GROQ_API_KEY']` yourself and pass `apiKey:` to
`GroqProvider` in server and CLI apps.

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_groq/ai_sdk_groq.dart';

final result = await generateText(
  model: groq('openai/gpt-oss-20b'),
  prompt: 'Say hello at lightning speed!',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: groq('openai/gpt-oss-20b'),
  prompt: 'Explain recursion briefly.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Tool use

```dart
final result = await generateText(
  model: groq('openai/gpt-oss-20b'),
  prompt: 'What is the weather in Tokyo?',
  maxSteps: 3,
  tools: {
    'getWeather': tool<Map<String, dynamic>, String>(
      description: 'Get current weather for a city.',
      inputSchema: Schema(
        jsonSchema: const {
          'type': 'object',
          'properties': {'city': {'type': 'string'}},
        },
        fromJson: (json) => json,
      ),
      execute: (input, _) async => 'Sunny, 22°C',
    ),
  },
);
print(result.text);
```

### Custom API key / base URL

```dart
final myGroq = GroqProvider(
  apiKey: 'gsk_...',
  baseUrl: 'https://api.groq.com/openai/v1',
);

final result = await generateText(
  model: myGroq('openai/gpt-oss-20b'),
  prompt: 'Hello!',
);
```

### With provider registry

```dart
final registry = createProviderRegistry({
  'groq': RegistrableProvider(
    languageModelFactory: groq.call,
  ),
});

final model = registry.languageModel('groq:openai/gpt-oss-20b');
```

## License

MIT
