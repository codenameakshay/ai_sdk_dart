# ai_sdk_ollama

Use open models on your own machine, through [Ollama](https://ollama.com), with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart). It needs no API key.

A community package, not made by Ollama. **It is not tested against a real Ollama server.**
Its tests use fakes and recorded wire formats.

The adapter sends no JSON schema: with `generateObject` and `Output.object`, the schema is only part
of the instructions. The `reasoning` setting is ignored.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^3.3.1
  ai_sdk_ollama: ^3.3.1
```

## Prerequisites

Install and start Ollama, then pull a model:

```sh
# Install: https://ollama.com/download
ollama pull llama3.2
ollama pull nomic-embed-text  # for embeddings
```

Ollama runs on `http://localhost:11434` by default.

## Usage

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_ollama/ai_sdk_ollama.dart';

final result = await generateText(
  model: ollama('llama3.2'),
  prompt: 'What is the Dart programming language?',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: ollama('llama3.2'),
  prompt: 'Write a short poem about local AI.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Embeddings

```dart
final result = await embed(
  model: ollama.embedding('nomic-embed-text'),
  value: 'Hello, world!',
);
print(result.embedding); // List<double>
```

### Tool use

Models that support function calling (e.g. `llama3.2`, `mistral`):

```dart
final result = await generateText(
  model: ollama('llama3.2'),
  prompt: 'What is 42 * 17?',
  maxSteps: 3,
  tools: {
    'calculate': tool<Map<String, dynamic>, String>(
      description: 'Evaluate a math expression.',
      inputSchema: Schema(
        jsonSchema: const {
          'type': 'object',
          'properties': {'expression': {'type': 'string'}},
        },
        fromJson: (json) => json,
      ),
      execute: (input, _) async {
        // evaluate input['expression']
        return '714';
      },
    ),
  },
);
print(result.text);
```

### Custom base URL

```dart
final myOllama = OllamaProvider(baseUrl: 'http://192.168.1.100:11434/api');
final result = await generateText(
  model: myOllama('llama3.2'),
  prompt: 'Hello from a remote Ollama instance!',
);
```

### With provider registry

```dart
final registry = createProviderRegistry({
  'ollama': RegistrableProvider(
    languageModelFactory: ollama.call,
    embeddingModelFactory: ollama.embedding,
  ),
});

final model = registry.languageModel('ollama:llama3.2');
```

## License

MIT
