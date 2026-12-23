# Chat backend

A complete chat backend in Dart, built with
[`ai_sdk_server`](../../packages/ai_sdk_server/README.md). It has two tools:
`list_notes` runs at once, and `delete_note` asks the user first.

```sh
cd examples/remote_backend
dart run bin/server.dart
```

It listens on `http://127.0.0.1:8080/chat`. These environment variables change it:

| Variable | Effect |
| --- | --- |
| `ANTHROPIC_API_KEY` | Answers with `claude-haiku-5-5` |
| `GOOGLE_API_KEY` | Answers with `gemini-3.5-flash-lite` |
| `CHAT_TOKEN` | Asks for `Authorization: Bearer <token>` |
| `CHAT_SECRET` | Keeps chats valid after a restart |
| `PORT` | Another port. `--port=<port>` works too, and `0` picks a free one |

Without a provider key, a scripted model answers. Words in the question choose what
it does: "notes", "delete", "think", "wait" or "fail".

Only web pages from `localhost`, `127.0.0.1` and `[::1]` may call it, on any port.
Any other page in your browser could otherwise use your provider key. A deployed
server names its own site instead.

## Tests

`dart test` runs the server against `RemoteConversationTransport`. The `js/` folder
tests it with the chat client of the `ai` package, in the pinned release 7.0.111 and
in 7.1.18:

```sh
cd examples/remote_backend/js
npm ci
npm test
```

`DART="fvm dart" npm test` picks another Dart.

## The JavaScript reference server

`js/server.mjs` is a scripted backend made with `ai` 7.0.111. It is the reference for
`ai_sdk_remote`: when a message contains "approval", it asks to run its `delete` tool,
and then continues with the answer. It calls no provider.

## Running with the flutter_chat Remote tab

The `js/` reference server pairs with the **Remote** tab (also reachable at
the `/remote` route) in [`examples/flutter_chat`](../flutter_chat/README.md).
Start the server first:

```sh
cd examples/remote_backend/js
npm ci
node server.mjs
```

Then, from the repository root, run the app pointed at it — the app's default
`REMOTE_BACKEND_URL` already matches the server's loopback address, so this
is only required when the server runs elsewhere:

```sh
cd examples/flutter_chat
fvm flutter run --dart-define=REMOTE_BACKEND_URL=http://127.0.0.1:8081/chat
```

Open the Remote tab and send a message. If the server isn't running, the tab
shows an inline error with the endpoint URL and the startup command above
instead of a raw connection error.
