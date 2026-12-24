# ai_sdk_remote

Stream chat answers from your own backend to a Dart or Flutter app, so that no
provider key ships in the app. The backend can be Dart, with
[`ai_sdk_server`](https://pub.dev/packages/ai_sdk_server), or JavaScript, with the
[`ai`](https://www.npmjs.com/package/ai) package from Vercel.

```sh
dart pub add ai_sdk_remote ai_sdk_conversation
```

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

final transport = RemoteConversationTransport(
  endpoint: Uri.parse('https://example.com/chat'),
  authHeaders: () => {'Authorization': 'Bearer $sessionToken'},
  body: (conversation) => {'id': conversation.id},
);
final question = Conversation(
  id: 'chat-1',
  messages: [
    ConversationMessage(
      id: 'message-1',
      role: ConversationRole.user,
      parts: [TextPart(id: 'part-1', text: 'Hello')],
    ),
  ],
);
// Each event is the whole conversation so far, so show the latest one.
await for (final conversation in transport.send(question)) {
  for (final part in conversation.messages.last.parts.whereType<TextPart>()) {
    print(part.text);
  }
}
transport.dispose();
```

`sessionToken` is your user's own sign-in token, never a provider key. For a chat
screen, give the transport to a `RemoteConversationBackend` from
[`ai_sdk_flutter_ui`](https://pub.dev/packages/ai_sdk_flutter_ui).

- **`body`** adds fields to each request. Send the id of the chat from its first message on: the
  [server guide](https://pub.dev/packages/ai_sdk_server#the-flutter-client) says why.
- **One transport for each chat.** `dispose` ends its open requests, and a
  `RemoteConversationBackend` disposes the transport that you gave it.
- **Errors** arrive on the stream: a `RemoteProtocolException` when the server refuses the request, with
  the `statusCode` and the `serverText` for the user, and the error of the HTTP client when it can't be reached. When the run fails on the server, the
  stream ends normally: the last message has the status `failed`, and the text in `metadata['error']`.

## How it works

The package speaks the UI message stream protocol of the Vercel AI SDK, as in
its release 7.0.111. It converts conversation history to the
validated UIMessage request shape, consumes version `v1` SSE responses, and
reduces text, reasoning, tool, approval, source, file, metadata, error, and
unknown events into immutable `ai_sdk_conversation` snapshots.

The package does not execute tools, contain provider keys, retry, replay, or
claim stream resumption. A response must use `text/event-stream`, the
`x-vercel-ai-ui-message-stream: v1` header, include `finish` or `abort`, and
terminate with `data: [DONE]`. Cancellation uses `http.AbortableRequest` and
disposal aborts active requests. Applications own persistence and server-side
authorization; injected HTTP clients remain owned by the caller.

The transport requires `http` 1.6 or newer for abortable requests and the
browser fix for cancelling a response while waiting for its next chunk.

## Try it

The [example backend](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/remote_backend)
needs no key. In a clone of the repository, start it with
`cd examples/remote_backend && dart run bin/server.dart`. Then, in another terminal:

```sh
cd packages/ai_sdk_remote
dart run example/example.dart http://127.0.0.1:8080/chat
```

Part of [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart), a community project.
