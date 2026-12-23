# ai_sdk_google

Use Gemini models with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): text, streaming, tools, structured output, embeddings and text-to-speech.

A community package, not made by Google. It is checked against the live API: the
[results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md)
name each model, each check, and what no check covers.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^3.3.1
  ai_sdk_google: ^3.3.1
```

## Usage

The top-level `google` factory reads
`const String.fromEnvironment('GOOGLE_API_KEY')`. Use it with
`dart run --define=GOOGLE_API_KEY=AIza... bin/app.dart`, or read
`Platform.environment['GOOGLE_API_KEY']` yourself and pass `apiKey:` to
`GoogleGenerativeAIProvider` in server and CLI apps.

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';

final result = await generateText(
  model: google('gemini-3.5-flash-lite'),
  prompt: 'What is the speed of light?',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: google('gemini-3.5-flash-lite'),
  prompt: 'Tell me about the history of the internet.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Reasoning

The core `reasoning:` parameter (`LanguageModelV4Reasoning`, from
`package:ai_sdk_provider`) is mapped internally to Gemini's
`thinkingConfig` (`thinkingLevel` on Gemini 3 and later):

```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

final result = await generateText(
  model: google('gemini-3.5-flash-lite'),
  reasoning: LanguageModelV4Reasoning.high,
  prompt: 'Solve step by step: if 3x + 5 = 20, what is x?',
);
print(result.reasoningText);
```

Gemini's reasoning parts carry an opaque `thoughtSignature` in
`providerOptions['google']`. Don't read or construct it yourself — reuse
`result.responseMessages.map(ModelMessage.fromProvider)` as history in a
follow-up call and it round-trips automatically.

### Embeddings

```dart
final result = await embed(
  model: google.embedding('gemini-embedding-2'),
  value: 'Hello, world!',
);
print(result.embedding); // List<double>
```

### Speech

```dart
import 'dart:io';

final speech = await generateSpeech(
  model: google.speech('gemini-3.8-flash-lite-tts'),
  text: 'Have a wonderful day!',
);
await File('speech.wav').writeAsBytes(speech.audio);
```

The default is a WAV file in the `Kore` voice. Set `voice`, or set `format` to
`mp3`, `pcm`, `mulaw` or `alaw`. Gemini has no `speed` setting.

### Custom API key

```dart
final myGoogle = GoogleGenerativeAIProvider(apiKey: 'AIza...');
final result = await generateText(
  model: myGoogle('gemini-3.5-flash-lite'),
  prompt: 'Hello!',
);
```

## License

MIT
