# ai_sdk_anthropic examples

## Installation

```sh
dart pub add ai_sdk_dart ai_sdk_anthropic
```

The top-level `anthropic` factory reads
`const String.fromEnvironment('ANTHROPIC_API_KEY')`. Use it with
`fvm dart run --define=ANTHROPIC_API_KEY=sk-ant-... bin/app.dart`, or read
`Platform.environment['ANTHROPIC_API_KEY']` yourself and pass `apiKey:` to
`AnthropicProvider` in server and CLI apps.

---

## Text generation

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Explain quantum entanglement in one sentence.',
);
print(result.text);
print('tokens used: ${result.usage}');
```

---

## Streaming

```dart
import 'dart:io';

final result = await streamText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Write a short poem about Dart.',
);
await for (final chunk in result.textStream) {
  stdout.write(chunk);
}
```

---

## System prompt

```dart
final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  system: 'You are a concise assistant. Reply in at most two sentences.',
  prompt: 'What is the Dart programming language?',
);
print(result.text);
```

`instructions` is the current canonical top-level instruction parameter;
`system` remains a supported fallback and is used above for continuity with
older code. Prefer `instructions` in new code:

```dart
final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  instructions: 'You are a concise assistant. Reply in at most two sentences.',
  prompt: 'What is the Dart programming language?',
);
print(result.text);
```

---

## Reasoning controls

The core `reasoning:` parameter (`LanguageModelV4Reasoning`, from
`package:ai_sdk_provider`) works across providers:

```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  reasoning: LanguageModelV4Reasoning.high,
  prompt: 'Solve step by step: if 3x + 5 = 20, what is x?',
);
print(result.text);
```

Current Claude models use adaptive thinking. A token budget (`budgetTokens`) is
replaced by adaptive thinking, with a warning. `AnthropicLanguageModelOptions`
sets adaptive thinking, effort and prompt caching together:

```dart
final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Solve step by step: if 3x + 5 = 20, what is x?',
  providerOptions: {
    'anthropic': AnthropicLanguageModelOptions(
      thinking: AnthropicThinkingOptions(adaptive: true),
      effort: 'high',
      cacheControl: AnthropicCacheControlOptions(ttl: '5m'),
    ).toMap(),
  },
);
print(result.text);
```

The thinking text is empty by default. To read a summary, pass the raw
`thinking` map:

```dart
final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Solve step by step: if 3x + 5 = 20, what is x?',
  providerOptions: {
    'anthropic': {
      'thinking': {'type': 'adaptive', 'display': 'summarized'},
    },
  },
);
print(result.reasoningText);
```

---

## Signed reasoning replay

Anthropic's thinking blocks carry a `signature` on
`LanguageModelV4ReasoningPart` so the model can verify its own prior reasoning
in a follow-up turn. Don't read or reconstruct the signature yourself — carry
`result.responseMessages` through unchanged as history and Anthropic verifies
it:

```dart
const question = ModelMessage(
  role: ModelMessageRole.user,
  content: 'Solve step by step: if 3x + 5 = 20, what is x?',
);
final first = await generateText(
  model: anthropic('claude-haiku-5-5'),
  reasoning: LanguageModelV4Reasoning.high,
  messages: [question],
);

final second = await generateText(
  model: anthropic('claude-haiku-5-5'),
  reasoning: LanguageModelV4Reasoning.high,
  messages: [
    question,
    ...first.responseMessages.map(ModelMessage.fromProvider),
    const ModelMessage(role: ModelMessageRole.user, content: 'Now check your work.'),
  ],
);
print(second.text);
```

---

## Tools (multi-step agent)

```dart
final result = await generateText(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'What is the weather in London?',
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
      execute: (input, _) async => 'Cloudy, 14°C in ${input['city']}',
    ),
  },
);
print(result.text);
```

---

## Structured output

```dart
final result = await generateText<Map<String, dynamic>>(
  model: anthropic('claude-haiku-5-5'),
  prompt: 'Give me the capital and population of France as JSON.',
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
print(result.output); // {capital: Paris, population: 68000000}
```

---

## Middleware — default settings

```dart
final model = wrapLanguageModel(
  model: anthropic('claude-haiku-5-5'),
  // Current Claude models have no temperature or topP. Setting them adds a warning.
  middleware: defaultSettingsMiddleware(maxOutputTokens: 4096),
);

final result = await generateText(
  model: model,
  prompt: 'Summarise the Dart language in three bullet points.',
);
print(result.text);
```

---

## Runnable example apps

- **[`examples/basic`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/basic)** — Dart CLI
- **[`examples/advanced_app`](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/advanced_app)** — Flutter app with Anthropic provider switcher
