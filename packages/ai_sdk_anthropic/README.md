# ai_sdk_anthropic

Use Claude models with [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): text, streaming, tools, structured output and thinking.

A community package, not made by Anthropic. It is checked against the live API: the
[results](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/provider-canaries.md)
name each model, each check, and what no check covers.

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^3.3.1
  ai_sdk_anthropic: ^3.3.1
```

## Usage

The top-level `anthropic` factory reads
`const String.fromEnvironment('ANTHROPIC_API_KEY')`. Use it with
`dart run --define=ANTHROPIC_API_KEY=sk-ant-... bin/app.dart`, or read
`Platform.environment['ANTHROPIC_API_KEY']` yourself and pass `apiKey:` to
`AnthropicProvider` in server and CLI apps.

### Language model

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Explain quantum entanglement simply.',
);
print(result.text);
```

### Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Write a haiku about Dart.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

### Thinking (reasoning)

Claude's native thinking blocks become `LanguageModelV4ReasoningPart`s without
middleware. Current models use adaptive thinking: Claude decides how much to
think, and `effort` steers it. They have no token budget and no sampling
settings. If you set `budgetTokens`, the package sends adaptive thinking
instead. If you set `temperature`, `topP` or `topK`, it leaves them out. Each
change adds an entry to `result.warnings`. API fields that you write directly
into `providerOptions['anthropic']` are sent unchanged, so the API can reject
them.

Thinking counts against `maxOutputTokens`. When you don't set it, the package
sends 16000 for these models.

The core `reasoning:` parameter works across providers and picks the right
request format for the model:

```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  reasoning: LanguageModelV4Reasoning.high,
  prompt: 'Solve: if 3x + 5 = 20, what is x?',
);
print(result.text);
```

### Thinking options

Pass Anthropic's own `thinking` settings through `providerOptions`. The thinking
text is empty by default. Ask for a summary to read it:

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Prove that √2 is irrational.',
  providerOptions: {
    'anthropic': {
      'thinking': {'type': 'adaptive', 'display': 'summarized'},
      'effort': 'high',
    },
  },
);
print('Answer   : ${result.text}');
print('Reasoning: ${result.reasoningText}');

// Turn thinking off for a fast response. Models that always think, such as
// Claude Opus 5.6, get low effort and a warning instead.
final fast = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'What is 2 + 2?',
  providerOptions: {
    'anthropic': AnthropicThinkingOptions(speed: 'fast').toMap(),
  },
);
print(fast.text);
```

Thinking blocks carry a `signature` on `LanguageModelV4ReasoningPart`
so Claude can verify its own prior reasoning in a follow-up turn. Don't read
or reconstruct it yourself — reuse `result.responseMessages.map(ModelMessage.fromProvider)`
as history in the next call and it round-trips automatically.

### Custom API key

```dart
final myAnthropic = AnthropicProvider(apiKey: 'sk-ant-...');
final result = await generateText(
  model: myAnthropic('claude-haiku-5-5'),
  prompt: 'Hello!',
);
```

## License

MIT
