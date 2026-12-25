# ai_sdk_cohere

Use Cohere models with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): text, streaming, tools, embeddings and reranking.

A community package, not made by Cohere. **It is not tested against the live API.**
Its tests use fakes and recorded wire formats.

The adapter sends no JSON schema: with `generateObject` and `Output.object`, the schema is only part
of the instructions. The `reasoning` setting is ignored.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^4.0.0
  ai_sdk_cohere: ^4.0.0
```

## Usage

The top-level `cohere` factory reads
`const String.fromEnvironment('COHERE_API_KEY')`. Use it with
`dart run --define=COHERE_API_KEY=... bin/app.dart`, or read
`Platform.environment['COHERE_API_KEY']` yourself and pass `apiKey:` to
`CohereProvider` in server and CLI apps.

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_cohere/ai_sdk_cohere.dart';

final result = await generateText(
  model: cohere('command-a-plus-05-2026'),
  prompt: 'Explain large language models in one paragraph.',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: cohere('command-a-plus-05-2026'),
  prompt: 'Write a haiku about the ocean.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Embeddings

```dart
final result = await embed(
  model: cohere.embedding('embed-v4.0'),
  value: 'Hello, world!',
);
print(result.embedding); // List<double>
```

### Reranking

```dart
final result = await rerank(
  model: cohere.rerank('rerank-v5.0-fast'),
  query: 'What is the capital of France?',
  documents: [
    'Paris is the capital of France.',
    'Berlin is the capital of Germany.',
    'Rome is the capital of Italy.',
  ],
);
for (final item in result.documents) {
  print('${item.relevanceScore}: ${item.document}');
}
```

### Custom API key

```dart
final myCohere = CohereProvider(apiKey: 'my-key');
final result = await generateText(
  model: myCohere('command-a-plus-05-2026'),
  prompt: 'Hello!',
);
```

### With provider registry

```dart
final registry = createProviderRegistry({
  'cohere': RegistrableProvider(
    languageModelFactory: cohere.call,
    embeddingModelFactory: cohere.embedding,
  ),
});

final model = registry.languageModel('cohere:command-a-plus-05-2026');
```

## License

MIT
