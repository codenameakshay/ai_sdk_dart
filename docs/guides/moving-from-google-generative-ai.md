# Moving from google_generative_ai

[`google_generative_ai`](https://pub.dev/packages/google_generative_ai) is deprecated. Its last release, 0.4.7, is from 17 April 2025, and its README says that Google plans no more changes.

**Google recommends two other packages.** Its [list of Gemini libraries](https://ai.google.dev/gemini-api/docs/libraries) says: "Use Genkit Dart or Firebase AI Logic". Read this first, because one of them may suit you better than AI SDK Dart:

| You want | Look at |
|---|---|
| Gemini in a Flutter app, without a server of your own | [`firebase_ai`](https://pub.dev/packages/firebase_ai), made by Google. Its classes are close to the ones you use now, and Firebase has a [migration guide](https://firebase.google.com/docs/ai-logic/migrate-from-google-ai-client-sdks) with Dart code. Your Gemini key is not in the app. It needs a Firebase project, and it has no embeddings. |
| A framework from Google for a Dart server, with flows and tracing | [`genkit`](https://pub.dev/packages/genkit), made by Google. It works with Gemini and with other models. In a Flutter app, [`genkit_firebase_ai`](https://pub.dev/packages/genkit_firebase_ai) calls Gemini through Firebase. |
| One API for Gemini, Claude, OpenAI and others, with a Dart chat server and Flutter chat widgets | AI SDK Dart, this project. It is a community project, not made by Google. |

[Choosing a package](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/guides/choosing-a-package.md) compares more of them. The rest of this page is for the third row.

Google's pages were read on 23 December 2026. The "before" code is for `google_generative_ai` 0.4.7, and the "after" code is for AI SDK Dart 4.0.0.

**On this page:** [the key](#first-the-key) · [the model](#the-model) · [text](#text) · [streaming](#streaming) · [chat](#chat-with-history) · [images](#images-and-files) · [functions](#function-calling) · [safety](#safety-settings) · [JSON](#json-output) · [tokens](#token-counts) · [embeddings](#embeddings) · [errors](#errors) · [no counterpart](#what-has-no-counterpart-here)

## First: the key

`GenerativeModel` takes an `apiKey`, and many apps pass it from Flutter code. Anyone who has the app can read that key and spend your money. A key from `--dart-define` or from a downloaded configuration is no safer. The [README of 0.4.6](https://pub.dev/packages/google_generative_ai/versions/0.4.6) already said that this is for prototypes only, and Google's [rules for keys](https://ai.google.dev/gemini-api/docs/api-key) say: "Never expose keys client-side in production".

A different package does not change this. **If your key is in a released app, move the calls to a server, and then delete that key.** An old copy of the app still contains it.

With AI SDK Dart, the server is a Dart program with [`ai_sdk_server`](https://pub.dev/packages/ai_sdk_server):

```sh
dart create -t console chat_server
cd chat_server
dart pub add ai_sdk_dart ai_sdk_google ai_sdk_server
```

```dart
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';

Future<void> main() async {
  final env = Platform.environment;
  final gemini = GoogleGenerativeAIProvider(apiKey: env['GEMINI_API_KEY']);
  final chat = ChatHandler(
    secret: env['CHAT_SECRET']!, // 32 or more random characters, always the same
    // Check your own user session here, and return the user's id.
    authenticate: (request) =>
        request.headers['authorization'] == 'Bearer demo' ? 'user-1' : null,
    run: (turn) => streamText(
      model: gemini('gemini-3.5-flash-lite'),
      messages: turn.messages,
      maxOutputTokens: 1000,
      abortSignal: turn.abortSignal,
    ),
    onError: (error, stackTrace) => stderr.writeln(error),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  server.listen(chat.serve);
}
```

The app has no key. It talks to your server with [`ai_sdk_remote`](https://pub.dev/packages/ai_sdk_remote), and [`ai_sdk_flutter_ui`](https://pub.dev/packages/ai_sdk_flutter_ui) draws the chat:

```sh
flutter pub add ai_sdk_conversation ai_sdk_remote ai_sdk_flutter_ui
```

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

final chat = ConversationController(
  RemoteConversationBackend(
    transport: RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:8080/chat'),
      authHeaders: () => {'Authorization': 'Bearer demo'}, // your user's token
      body: (chat) => {'id': chat.id}, // one id per chat, always the same
    ),
    initial: Conversation(id: 'chat-1', messages: const []),
  ),
);

final body = AiChatScaffold.conversation(conversationController: chat);
```

This runs on your own machine only. **Before you deploy it, replace the `demo` token with your own sign-in:** anyone who knows the token can spend your key. The [server guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/packages/ai_sdk_server/README.md) covers sign-in, CORS for web apps, limits, and what the server does not protect.

**All code below belongs on a server or in a command line program**, where the key comes from the environment.

## The model

Change the packages:

```sh
dart pub remove google_generative_ai
dart pub add ai_sdk_dart ai_sdk_google ai_sdk_provider
```

Before:

```dart before
import 'dart:io';

import 'package:google_generative_ai/google_generative_ai.dart';

final model = GenerativeModel(
  model: 'gemini-3.5-flash-lite',
  apiKey: Platform.environment['GEMINI_API_KEY']!,
  systemInstruction: Content.system('Answer in one sentence.'),
  generationConfig: GenerationConfig(maxOutputTokens: 500),
);
```

After, the model is only a name and a key. The settings go into each call:

```dart
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';

final gemini = GoogleGenerativeAIProvider(
  apiKey: Platform.environment['GEMINI_API_KEY'],
);
final model = gemini('gemini-3.5-flash-lite');

final result = await generateText(
  model: model,
  instructions: 'Answer in one sentence.',
  prompt: 'Why is the sky blue?',
  maxOutputTokens: 500,
);
```

Call `gemini.dispose()` when a program is done with it.

To keep a model, its instructions and its tools together, as `GenerativeModel` did, use a [`ToolLoopAgent`](https://pub.dev/documentation/ai_sdk_dart/latest/ai_sdk_dart/ToolLoopAgent-class.html).

<!-- retired-model-ok: gemini-1.5-flash, gemini-1.5-pro, gemini-2.0-flash -->
**Check your model id too.** Google has shut down many ids from old tutorials, such as `gemini-1.5-flash` and `gemini-1.5-pro` [in 2025](https://ai.google.dev/gemini-api/docs/changelog), and `gemini-2.0-flash` in 2026. They fail with every package. Google lists newer [shutdown dates and replacements](https://ai.google.dev/gemini-api/docs/deprecations).

`temperature`, `topP` and `topK` are parameters of `generateText`. Gemini 3.5 and later ignore them, so the SDK does not send them to those models and adds a note to `result.warnings`.

## Text

Before:

```dart before
final response = await model.generateContent([
  Content.text('Write a haiku about Dart.'),
]);
print(response.text);
```

After:

```dart
final result = await generateText(
  model: model,
  prompt: 'Write a haiku about Dart.',
);
print(result.text);
```

## Streaming

Before:

```dart before
final responses = model.generateContentStream([
  Content.text('Tell me a story.'),
]);
await for (final response in responses) {
  stdout.write(response.text ?? '');
}
```

After:

```dart
final result = await streamText(model: model, prompt: 'Tell me a story.');
await for (final text in result.textStream) {
  stdout.write(text);
}
```

## Chat with history

Before, a `ChatSession` kept the history:

```dart before
final chat = model.startChat();
await chat.sendMessage(Content.text('My name is Ada.'));
final response = await chat.sendMessage(Content.text('What is my name?'));
print(response.text);
```

After, you keep the list. Add `responseMessages`, not only the text, because Gemini needs its own reasoning and tool parts back:

```dart
final history = <ModelMessage>[];

Future<String> send(String text) async {
  final question = ModelMessage(role: ModelMessageRole.user, content: text);
  final result = await generateText(
    model: model,
    messages: [...history, question],
  );
  history
    ..add(question)
    ..addAll(result.responseMessages.map(ModelMessage.fromProvider));
  return result.text;
}

await send('My name is Ada.');
print(await send('What is my name?'));
```

A `ChatSession` made a second message wait for the first one. This function does not, so wait for each answer yourself. In a Flutter app, the chat from [the first section](#first-the-key) keeps the history for you.

## Images and files

Before:

```dart before
final response = await model.generateContent([
  Content.multi([
    TextPart('What is in this picture?'),
    DataPart('image/jpeg', photo),
  ]),
]);
```

After, with the part classes from `ai_sdk_provider`:

```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

final result = await generateText(
  model: model,
  messages: [
    ModelMessage.parts(
      role: ModelMessageRole.user,
      parts: [
        const LanguageModelV4TextPart(text: 'What is in this picture?'),
        LanguageModelV4ImagePart(
          image: DataContentBytes(photo),
          mediaType: 'image/jpeg',
        ),
      ],
    ),
  ],
);
```

For a PDF or another file, use `LanguageModelV4FilePart`. For a file that you uploaded to Google, as with the old `FilePart`, pass `DataContentUrl(uri)` instead of the bytes. Neither package uploads the file. Images and files are tested against a fake server here, not against the live API.

## Function calling

Before, your code read the call, ran the function and sent the result back:

```dart before
final model = GenerativeModel(
  model: 'gemini-2.5-flash-lite',
  apiKey: apiKey,
  tools: [
    Tool(
      functionDeclarations: [
        FunctionDeclaration(
          'getWeather',
          'Get the weather in a city.',
          Schema.object(
            properties: {'city': Schema.string()},
            requiredProperties: ['city'],
          ),
        ),
      ],
    ),
  ],
);

final chat = model.startChat();
var response = await chat.sendMessage(
  Content.text('What should I wear in Paris?'),
);
while (response.functionCalls.isNotEmpty) {
  response = await chat.sendMessage(
    Content.functionResponses([
      for (final call in response.functionCalls)
        FunctionResponse(call.name, {'weather': 'Sunny, 18°C'}),
    ]),
  );
}
print(response.text);
```

**This fails from Gemini 3 on.** Google [answers with status 400](https://ai.google.dev/gemini-api/docs/thought-signatures) if a function call comes back without its thought signature, and 0.4.7 does not keep the signature. AI SDK Dart keeps it.

After, the SDK runs the function and sends the result. `maxSteps` is the highest number of model calls. Its default is 1, which stops after the tool has run and before the model reads the result:

```dart
final getWeather = tool(
  description: 'Get the weather in a city.',
  inputSchema: jsonSchema({
    'type': 'object',
    'properties': {
      'city': {'type': 'string'},
    },
    'required': ['city'],
  }),
  execute: (input, _) async => 'Sunny, 18°C in ${input['city']}',
);

final result = await generateText(
  model: model,
  prompt: 'What should I wear in Paris?',
  tools: {'getWeather': getWeather},
  maxSteps: 5,
);
print(result.text);
```

- **To ask the user first**, add `approvalPolicy: ToolApprovalPolicy.always` to the tool. The run then stops, and `result.toolApprovalRequests` has the question.
- **To run the function yourself**, as before, leave out both `execute` and `maxSteps`, and read `result.toolCalls`. To send your own result back, also pass `stopOnToolWithoutExecute: true`. Then the run stops at the call, and `result.responseMessages` has no result for it. Without it, the model gets the error "Tool has no executor." instead of your result.
- **`FunctionCallingConfig`** is now `toolChoice:`, with `ToolChoiceAuto()`, `ToolChoiceRequired()`, `ToolChoiceNone()` or `ToolChoiceSpecific(toolName: 'getWeather')` from `ai_sdk_provider`. It can name one function, not a list.

## Safety settings

Before:

```dart before
final response = await model.generateContent(
  [Content.text('How do fireworks work?')],
  safetySettings: [
    SafetySetting(HarmCategory.dangerousContent, HarmBlockThreshold.high),
  ],
);
```

After, there are no classes for this. Options under `google` go into the request as they are, so use the names from Google's [safety settings](https://ai.google.dev/gemini-api/docs/safety-settings):

```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

final result = await generateText(
  model: model,
  prompt: 'How do fireworks work?',
  providerOptions: {
    'google': {
      'safetySettings': [
        {
          'category': 'HARM_CATEGORY_DANGEROUS_CONTENT',
          'threshold': 'BLOCK_ONLY_HIGH',
        },
      ],
    },
  },
);
if (result.finishReason == LanguageModelV4FinishReason.contentFilter) {
  print('Blocked: ${result.rawFinishReason}');
}
```

**A blocked answer behaves differently.** `response.text` threw a `GenerativeAIException`. `result.text` does not throw: it is empty, or has the text from before the block. So check `finishReason`. The reasons that mean blocked content, such as `SAFETY` or `PROHIBITED_CONTENT`, arrive as `contentFilter`. `rawFinishReason` always has Google's own word.

## JSON output

Before, you decoded the text:

```dart before
final response = await model.generateContent(
  [Content.text('What is the capital of Japan?')],
  generationConfig: GenerationConfig(
    responseMimeType: 'application/json',
    responseSchema: Schema.object(
      properties: {'capital': Schema.string()},
      requiredProperties: ['capital'],
    ),
  ),
);
final json = jsonDecode(response.text!) as Map<String, Object?>;
print(json['capital']);
```

After, you give a JSON Schema and a function that makes your object:

```dart
final result = await generateObject(
  model: model,
  prompt: 'What is the capital of Japan?',
  schema: Schema(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'capital': {'type': 'string'},
      },
      'required': ['capital'],
    },
    fromJson: (json) => json['capital'] as String, // or your own class
  ),
);
print(result.object);
```

The schema is plain JSON Schema, so write `'type': 'string'` where you had `Schema.string()`. To use a schema together with tools, pass `output: Output.object(schema: ...)` to `generateText`.

## Token counts

`countTokens` has no counterpart here. To count before you send, call Google's [`countTokens` method](https://ai.google.dev/api/tokens) over HTTP from your server. `firebase_ai` still has it.

After a call, the counts are in the result. Before:

```dart before
print(response.usageMetadata?.promptTokenCount);
print(response.usageMetadata?.candidatesTokenCount);
```

After:

```dart
final result = await generateText(model: model, prompt: 'Hello!');
print(result.usage?.inputTokens.total);
print(result.usage?.outputTokens.total); // includes the thinking tokens
```

`usage` adds up all steps of a run with tools.

## Embeddings

Before:

```dart before
final model = GenerativeModel(model: 'gemini-embedding-2', apiKey: apiKey);
final one = await model.embedContent(
  Content.text('Hello'),
  outputDimensionality: 768,
);
print(one.embedding.values);

final many = await model.batchEmbedContents([
  EmbedContentRequest(Content.text('Hello')),
  EmbedContentRequest(Content.text('Goodbye')),
]);
```

After:

```dart
final embedder = gemini.embedding('gemini-embedding-2');
final one = await embed(
  model: embedder,
  value: 'Hello',
  providerOptions: {
    'google': {'outputDimensionality': 768},
  },
);
print(one.embedding);

final many = await embedMany(model: embedder, values: ['Hello', 'Goodbye']);
```

<!-- retired-model-ok: text-embedding-004, embedding-001 -->
- **Stored vectors:** you can keep them only if you keep the model. The older `embedding-001` and `text-embedding-004` are shut down, and vectors from two models cannot be compared. Embed your stored texts again with the new model.
- **`taskType`:** `gemini-embedding-2` does not support it, so the SDK does not send it. Put the task into the text instead. For `gemini-embedding-001`, pass `'taskType': 'RETRIEVAL_QUERY'` next to `outputDimensionality`.

## Errors

| Before | After |
|---|---|
| `GenerativeAIException` and its kinds, such as `InvalidApiKey` and `ServerException` | `AiApiCallError`, with `message` and `statusCode` |
| No retries | `generateText`, `streamText`, `generateObject` and `streamObject` try again up to 2 times after an error that can pass, such as status 503, and then fail with an `AiRetryError`. Set `maxRetries: 0` to turn this off. `embed` and `embedMany` do not retry. |
| No timeout | `timeout: const TimeoutConfiguration(total: Duration(seconds: 30))` for `generateText` and `streamText`, and a plain `Duration` for `generateObject` and `embed`. None is set by default. |

## What has no counterpart here

- **`countTokens`**, as [above](#token-counts).
- **More than one candidate.** The SDK reads the first one.
- **Safety ratings and citations.** They are not in the result. With `bodyInclusion: const BodyInclusionPolicy(responseBody: true)`, `result.responseInfo.body` has Google's whole answer.
- **Code execution parts.** The SDK does not return `ExecutableCode` and `CodeExecutionResult`.
- **Tuned models.** Names that start with `tunedModels/` do not work.
- **`httpClient` from `package:http`.** `GoogleGenerativeAIProvider` takes a `Dio` client instead. For another API version, pass `baseUrl`.

If one of these stops you, [open an issue](https://github.com/codenameakshay/ai_sdk_dart/issues).
