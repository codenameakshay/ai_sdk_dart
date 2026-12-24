---
name: ai-sdk-dart-basics
description: >-
  Rules for calling AI models with ai_sdk_dart: API keys, model ids, tools,
  maxSteps, approval, ToolLoopAgent and tests with a mock model. Use when you
  write or change code that imports ai_sdk_dart or an ai_sdk provider package,
  also when another package draws the answers.
---

# Calling models with ai_sdk_dart

The API looks like the JavaScript AI SDK, but names and defaults differ. Check
signatures in the package source, not from memory.

## Rules

- **Set `maxSteps` whenever you pass `tools`.** The default is 1, in
  `generateText`, `streamText` and `ToolLoopAgent`. With 1, the tool runs, but
  the model never sees its result and the answer is empty. There is no error.
- **Never put an API key in an app that other people install or open.** Anyone
  can read it out of the build, also when it comes from `--dart-define`. The
  model call belongs on a server. Do not build it with the key inside and
  mention the risk afterwards.
- **Providers do not read `Platform.environment`.** `anthropic(...)`,
  `openai(...)`, `google(...)` and the other keyed defaults only read a key
  compiled in with `--define` (`ollama` needs no key, and `AzureOpenAIProvider`
  needs `endpoint:` and `apiKey:`). In a script or on a server, construct the
  provider and pass `apiKey:`, as below.
- **Ask before a tool writes, deletes, sends or pays.** There are two ways:
  - In an app or on a server, set `approvalPolicy: ToolApprovalPolicy.always` on
    the tool. The run then ends at the call, and a chat from `ai_sdk_flutter_ui`
    (or a client talking to `ai_sdk_server`) asks the user and goes on. The
    answer can come later, or from another device.
  - In a program where the user sits in front of it, such as a command line
    tool, omit `approvalPolicy` and ask inside `execute`, before changing
    anything. Wait for the answer with `await`, never with
    `stdin.readLineSync`: it holds up time limits and a Ctrl-C handler. Return a
    refusal as the result. `example/ask_in_tool.dart` in the package does this.
    With `approvalPolicy`, nothing would ask: the run ends without a text.
- **Do not write a model id from memory.** Take it from the Providers table in
  `ai_sdk_dart`'s `README.md`, or from the provider's own list of models. If you
  can open neither, ask the developer.

## A tool in a script

```dart
import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';

Future<void> main() async {
  final claude = AnthropicProvider(
    apiKey: Platform.environment['ANTHROPIC_API_KEY'],
  );
  final result = await generateText(
    model: claude('claude-haiku-5-5'),
    prompt: 'What should I wear in Paris today?',
    tools: {'getWeather': getWeather},
    maxSteps: 5,
  );
  print(result.text);
  claude.dispose();
}

final getWeather = tool<String, String>(
  description: 'Get the weather in a city.',
  inputSchema: Schema(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'city': {'type': 'string'},
      },
      'required': ['city'],
    },
    fromJson: (json) => json['city'] as String,
  ),
  execute: (city, _) async => 'Sunny, 18°C in $city',
);
```

## Tests without a key

Do not write your own fake model. `package:ai_sdk_dart/test.dart` has one that
plays fixed answers, one list per model call, and records what it received.

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

void main() {
  test('the model answers after the tool ran', () async {
    final model = MockLanguageModelV4(
      responses: [
        [mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'})],
        [mockText('Take a jacket.')],
      ],
    );
    final result = await generateText(
      model: model,
      prompt: 'What should I wear?',
      tools: {
        'getWeather': tool(
          inputSchema: jsonSchema({'type': 'object'}),
          execute: (input, _) async => 'Rain in ${input['city']}',
        ),
      },
      maxSteps: 5,
    );
    expect(result.text, 'Take a jacket.');
    // The second call carries the tool's result.
    expect(model.generateCalls, hasLength(2));
  });
}
```

`streamCalls` has the calls of `streamText`. `doGenerateError` and
`doStreamError` play a provider that refuses every request. `respond` chooses the
answer for each call, and can throw. This provider is busy once, and the SDK
tries again:

```dart
var calls = 0;
final model = MockLanguageModelV4(
  respond: (options) => calls++ == 0
      ? throw const AiApiCallError('Busy', statusCode: 529, isRetryable: true)
      : [mockText('Here I am.')],
);
```

## More

`ai_sdk_dart`'s `README.md` covers structured output, streaming, errors and
deadlines. Each `ai_sdk_*` package has its own.
