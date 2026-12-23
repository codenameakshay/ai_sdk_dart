# ai_sdk_server

Turn a Dart AI SDK run into a chat backend. Your provider key, your tools and
your rules stay on the server. A Flutter app talks to it with
[`ai_sdk_remote`](https://pub.dev/packages/ai_sdk_remote), and a web app with
`useChat` from the JavaScript [`ai`](https://www.npmjs.com/package/ai) package.

- Streams text, reasoning, tool calls, sources and files in the UI message
  stream protocol, version 1.
- Checks the history that the client sends. A client cannot invent a tool
  result, a system message or an approval.
- Asks the user before a tool runs, over two requests, without storage.
- Stops the model when the client leaves.
- Keeps error detail on the server.

Part of [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart), a community project.

```sh
dart pub add ai_sdk_server ai_sdk_dart ai_sdk_anthropic # or another provider
```

## A server

```dart
import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';

Future<void> main() async {
  final env = Platform.environment;
  final model = AnthropicProvider(apiKey: env['ANTHROPIC_API_KEY']);
  final chat = ChatHandler(
    secret: env['CHAT_SECRET']!, // 32 or more random characters
    // Look up your own user session here. Return the user's id, or null.
    authenticate: (request) =>
        request.headers['authorization'] == 'Bearer demo' ? 'user-1' : null,
    // More than one instance, or a restart, needs a real store here:
    // claimApproval: (id) => database.insertIfNew('approvals', id),
    run: (turn) => streamText(
      model: model('claude-haiku-5-5'),
      messages: turn.messages,
      tools: turn.tools,
      maxSteps: 5,
      abortSignal: turn.abortSignal,
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  server.listen(chat.serve);
}
```

This listens on your own machine only. Before you bind it to `InternetAddress.anyIPv4`,
replace the demo token: anyone who knows it can spend your key.
Make a secret with `openssl rand -base64 32`. `ToolLoopAgent.stream` works in `run` too.

## The Flutter client

```dart
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

final transport = RemoteConversationTransport(
  endpoint: Uri.parse('https://example.com/chat'),
  authHeaders: () => {'Authorization': 'Bearer $sessionToken'},
);
await for (final conversation in transport.send(history)) {
  show(conversation);
}
```

`ai_sdk_flutter_ui` builds a chat screen on this transport.

## Choose a model for each request

The app can add fields to a request, and `run` reads them in `turn.body`. The
request's headers are in `turn.headers`. **Both are untrusted:** anyone can send
any value. Use a value only to pick from your own list, and never as a model id,
a user id or a permission.

In the app:

```dart
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

final transport = RemoteConversationTransport(
  endpoint: Uri.parse('https://example.com/chat'),
  body: (conversation) => {'quality': 'best'},
);
```

On the server:

```dart
const models = {'fast': 'claude-haiku-5-5', 'best': 'claude-opus-5-6'};
final claude = AnthropicProvider(
  apiKey: Platform.environment['ANTHROPIC_API_KEY'],
);

Future<StreamTextResult<Object?>> run(ChatTurn turn) => streamText(
  model: claude(models[turn.body['quality']] ?? models['fast']!),
  messages: turn.messages,
  tools: turn.tools,
  maxSteps: 5,
  abortSignal: turn.abortSignal,
);
```

## Tools and approval

Write a function that returns the tools of one user, and pass it as
`tools: toolsFor`. `run` gets them as `turn.tools`:

```dart
ToolSet toolsFor(String userId) => {
  'delete_file': tool<String, Object?>(
    description: 'Deletes a file.',
    inputSchema: Schema(
      jsonSchema: {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
        },
        'required': ['path'],
      },
      fromJson: (json) => json['path'] as String,
    ),
    approvalPolicy: ToolApprovalPolicy.always,
    execute: (path, _) => files.delete(userId, path),
  ),
};
```

The run stops at a call that needs approval, and the client shows the question.
Its next request carries the answer. The handler then runs the tool, or tells the
model that the user said no, and starts `run` again.

- An approved call runs **at most once**. The handler marks the approval as used
  before the tool starts, so a crash in the middle does not repeat it.
- An approval is good for 24 hours (`approvalLifetime`).
- Before the call runs, `tools(userId)` must still have the tool, and the input
  must fit its schema.
- Without `claimApproval`, the handler remembers used approvals in memory. It
  then accepts only approvals that it asked for itself since it started. Any
  other one counts as expired, and the handler tells `onError` why.
- An approved call runs before `run`. It does not see the `runtimeContext` or the
  tool timeouts that you give `streamText`. Bind what a tool needs in `tools`.

## What is safe, and what is not

The client keeps the conversation and sends it with every request, so the server
cannot trust it. The handler signs what only the server may say, and a request
that changes or invents such a part gets a 400.

| Part | Protection |
| --- | --- |
| System message | Refused |
| Tool call, tool result | Signed for the user, the chat id, the tool, the input and the output |
| Approval | The approval id is a signature. It names the call, the input and the time |
| Reasoning | Signed. Without a valid signature it is refused or left out |
| Provider data, such as thinking signatures | Signed |
| File from the user | `data:` and `https:` URLs only. The server never fetches one. `allowFileUrl` changes the rule |

**Not protected:**

- **The assistant's text.** An answer that the user stopped has no signature, so
  unsigned text is accepted. Treat it like user input.
- **Missing messages.** A client can leave messages out or start over.
- **Order.** A signature covers what a part says, not where it stands. A client
  can move a signed tool call and its result to another place in the same chat,
  or repeat them. Do not let a tool result alone prove that something happened
  just now: check it on the server.

The chat id is the `id` that `useChat` sends. `ai_sdk_remote` sends
one only when its `body` callback returns it. Without
one, a user can move their own signed parts from one of their chats to another.
With one, keep it stable: a chat that comes back under a new id is refused.

To change the secret, move the old one to `previousSecrets`. Chats with tool calls
that no known secret signed are refused.

## Your part

- **Sign-in.** `authenticate` runs before the body is read. Return null for a
  401, or throw `ChatException('Slow down.', statusCode: 429)` for another
  answer.
- **Cookies.** An app that signs in with cookies needs its own protection against
  forged cross-site requests. The handler only refuses bodies that are not
  `application/json`.
- **Rate limits and spending.** Limit them in `authenticate`, and set
  `maxOutputTokens` and `maxSteps`.
- **CORS**, for Flutter web and other browser clients on another site. The
  handler sets no CORS headers. With `dart:io`:

  ```dart
  server.listen((request) async {
    request.response.headers
      ..set('access-control-allow-origin', 'https://app.example.com')
      ..set('access-control-allow-methods', 'POST')
      ..set('access-control-allow-headers',
          'authorization, content-type, x-vercel-ai-ui-message-stream')
      ..set('access-control-expose-headers', 'x-vercel-ai-ui-message-stream');
    if (request.method == 'OPTIONS') {
      request.response.statusCode = 204;
      return request.response.close();
    }
    await chat.serve(request);
  });
  ```

## Errors

The client sees "An error occurred." The full error goes to `onError`. Choose
other words with `errorText`, or throw a `ChatException`, whose message is shown.

A tool error is replaced **before the model reads it**, so the model cannot repeat
it either. This is also why you should pass `turn.tools` to the run and not your
own map. Newer Claude models refuse a conversation in which an earlier tool result
has changed, so the text that the client stores has to be the text that the model
read.

## Limits

| Option | Default | Beyond it |
| --- | --- | --- |
| `maxBodyBytes` | 4 MiB | 413, while reading |
| `bodyTimeout` | 30 seconds | 408 |
| `maxMessages` | 200 | 413 |
| `maxBufferedBytes` | 4 MiB | The run is cancelled, because the client reads too slowly |
| `keepAlive` | 15 seconds | A comment is sent on a silent stream |

A client that stops reading but stays connected holds its buffer until the
connection ends, so let a proxy or your app limit how long that may take.

`dart:io` notices a lost client only when it writes. While the model is silent,
that can take up to two `keepAlive` periods.

`dart:io` also decides when a refusal reaches the client. It sends a 401, 405,
415 or a 413 for a declared length only after the client has sent its whole
body, which it reads and throws away. `serve` waits `bodyTimeout` for that and
then closes the connection. When the handler stops in the middle of a body, for
a 408 or a 413, `dart:io` closes the connection and the client gets no status.

## Other servers

`ChatHandler.handle` knows no framework. Pass `tools`, `run` and the rest as above.

With `shelf`:

```dart
import 'package:shelf/shelf.dart' as shelf;

Future<shelf.Response> chatEndpoint(shelf.Request request) async {
  final answer = await chat.handle(ChatRequest(
    method: request.method,
    headers: request.headers,
    body: request.read(),
  ));
  return shelf.Response(answer.statusCode,
      headers: answer.headers,
      body: answer.body,
      context: {'shelf.io.buffer_output': false});
}
```

With `dart_frog`:

```dart
import 'package:dart_frog/dart_frog.dart';

Future<Response> onRequest(RequestContext context) async {
  final request = context.request;
  final answer = await chat.handle(ChatRequest(
    method: request.method.value,
    headers: request.headers,
    body: request.bytes(),
  ));
  return Response.stream(
      statusCode: answer.statusCode,
      headers: answer.headers,
      body: answer.body,
      bufferOutput: false);
}
```

## Not included

- Tools that run in the client.
- Resuming a stream after the connection broke.
- `data-*` parts from your code.
- Approval of tools that the provider runs, such as OpenAI's hosted MCP.
- Citations and steering messages, which `ai` 7.1 has added to the protocol.

A tool that returns a map or a list arrives at the client as JSON. A tool that
returns a string arrives as a string, unless the string is itself compact JSON.
Very large or deeply nested results arrive as text.
