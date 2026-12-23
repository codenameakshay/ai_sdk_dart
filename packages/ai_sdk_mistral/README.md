# ai_sdk_mistral

Use Mistral models with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): text, streaming, tools, structured output and embeddings.

A community package, not made by Mistral AI. **It is not tested against the live API.**
Its tests use fakes and recorded wire formats.

The `reasoning` setting is ignored.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^3.2.0
  ai_sdk_mistral: ^3.2.0
```

## Usage

The top-level `mistral` factory reads
`const String.fromEnvironment('MISTRAL_API_KEY')`. Use it with
`dart run --define=MISTRAL_API_KEY=... bin/app.dart`, or read
`Platform.environment['MISTRAL_API_KEY']` yourself and pass `apiKey:` to
`MistralProvider` in server and CLI apps.

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_mistral/ai_sdk_mistral.dart';

final result = await generateText(
  model: mistral('mistral-small-latest'),
  prompt: 'Explain the difference between supervised and unsupervised learning.',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: mistral('mistral-small-latest'),
  prompt: 'Write a limerick about Dart.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Embeddings

```dart
final result = await embed(
  model: mistral.embedding('mistral-embed'),
  value: 'Hello, world!',
);
print(result.embedding); // List<double>
```

### Structured output

```dart
final result = await generateText<Map<String, dynamic>>(
  model: mistral('mistral-small-latest'),
  prompt: 'Return the capital and population of France as JSON.',
  output: Output.object(
    schema: Schema<Map<String, dynamic>>(
      jsonSchema: const {
        'type': 'object',
        'properties': {
          'capital': {'type': 'string'},
          'population': {'type': 'number'},
        },
        'required': ['capital', 'population'],
        'additionalProperties': false,
      },
      fromJson: (json) => json,
    ),
  ),
);
print(result.output);
```

### Custom API key

```dart
final myMistral = MistralProvider(apiKey: 'my-key');
final result = await generateText(
  model: myMistral('mistral-small-latest'),
  prompt: 'Write a Dart function that reverses a string.',
);
```

### With provider registry

```dart
final registry = createProviderRegistry({
  'mistral': RegistrableProvider(
    languageModelFactory: mistral.call,
    embeddingModelFactory: mistral.embedding,
  ),
});

final model = registry.languageModel('mistral:mistral-small-latest');
```

## License

MIT
