# ai_sdk_azure

Use the models that you deployed on Azure OpenAI with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): text, streaming, tools, structured output and embeddings.

A community package, not made by Microsoft. **It is not tested against the live API.**
Its tests use fakes and recorded wire formats.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^4.0.0
  ai_sdk_azure: ^4.0.0
```

## Usage

Read your key from the environment in server and CLI apps, and keep keys out of
client apps that other people install or open.

### Language model

```dart
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_azure/ai_sdk_azure.dart';

final provider = AzureOpenAIProvider(
  endpoint: 'https://my-resource.openai.azure.com',
  apiKey: Platform.environment['AZURE_OPENAI_API_KEY'],
);

final result = await generateText(
  model: provider('my-deployment'),
  prompt: 'Say hello from Azure OpenAI!',
);
print(result.text);
```

For GPT-5 or later deployments, use `provider.responses('my-deployment')`. It
sends requests to Azure's Responses API. If you must use Chat Completions with
one, set `apiVersion: '2024-12-01-preview'` or later, and set the output limit
with `providerOptions: {'azure': {'max_completion_tokens': 1000}}`, because
these deployments reject `max_tokens`. Settings are never adjusted, because a
deployment name doesn't identify the model.

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: provider('my-deployment'),
  prompt: 'Count from 1 to 5.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Embeddings

```dart
final result = await embed(
  model: provider.embedding('text-embedding-3-small-deployment'),
  value: 'Hello, world!',
);
print(result.embedding); // List<double>
```

### Custom API version

The default API version is `2024-02-15-preview`. Override it with the `apiVersion` parameter:

```dart
final provider = AzureOpenAIProvider(
  endpoint: 'https://my-resource.openai.azure.com',
  apiKey: Platform.environment['AZURE_OPENAI_API_KEY'],
  apiVersion: '2024-05-01-preview',
);
```

### With provider registry

```dart
final registry = createProviderRegistry({
  'azure': RegistrableProvider(
    languageModelFactory: provider.call,
    embeddingModelFactory: provider.embedding,
  ),
});

final model = registry.languageModel('azure:my-deployment');
```

## License

MIT
