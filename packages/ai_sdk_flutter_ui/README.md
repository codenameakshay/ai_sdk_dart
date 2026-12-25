# ai_sdk_flutter_ui

A one-stop Flutter UI hub for [AI SDK Dart](https://pub.dev/packages/ai_sdk_dart): reactive
**controllers** (the Dart/Flutter equivalent of the Vercel AI SDK React hooks `useChat`,
`useCompletion`, `useObject`) plus a small library of prebuilt, themeable **Material widgets** to
render their state.

Each controller is a `ChangeNotifier`, so wrap it in a `ListenableBuilder` (or
`AnimatedBuilder`) and it rebuilds as tokens stream in. The widgets do this wiring for you.

No heavy platform dependencies: attachments and link-opening are exposed as callbacks rather than
pulling in `image_picker`/`file_selector`/`url_launcher`. Everything themes via
`Theme.of(context)`.

<img src="https://raw.githubusercontent.com/codenameakshay/ai_sdk_dart/main/packages/ai_sdk_flutter_ui/screenshots/approval.webp" width="400" alt="A chat that asks the user to approve or deny a tool call.">

## Installation

```yaml
dependencies:
  ai_sdk_dart: ^4.0.0
  ai_sdk_flutter_ui: ^4.0.0
  ai_sdk_openai: ^4.0.0   # or another provider
```

New here? [Build a Flutter chat](https://pub.dev/packages/ai_sdk_dart#build-a-flutter-chat) is a
complete app that needs no key. It uses a `ConversationController`, which can also
[save chats](#save-and-restore-chats) and [talk to a server](#conversation-backends).

> **Needs Flutter 3.44 or later.** The widgets use the [`material_ui`](https://pub.dev/packages/material_ui)
> package. An app that still uses `package:flutter/material.dart` works too, and needs a wrapper to pass on its
> colors: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

> **Keep provider keys out of your app.** `openai(...)` below reads a key that `--dart-define`
> compiles into the app, where anyone can read it. That is for your own machine only. For users, run
> the model on a server and use a [conversation backend](#conversation-backends).

## How it works

Controllers drive a [`ToolLoopAgent`](https://pub.dev/packages/ai_sdk_dart) — you build the
agent (which owns the model, tools, and step settings) and hand it to the controller. This keeps
the model/tool configuration in one place and lets a single agent back multiple controllers.

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

final agent = ToolLoopAgent(
  model: openai.responses('gpt-6-luna'),
  instructions: 'You are a helpful assistant.',
  // tools: {...}, maxSteps: 5,  // optional
);
```

## Controllers

### ChatController — multi-turn streaming chat

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:material_ui/material_ui.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final ToolLoopAgent _agent;
  late final ChatController _chat;

  @override
  void initState() {
    super.initState();
    _agent = ToolLoopAgent(model: openai.responses('gpt-6-luna'));
    _chat = ChatController(
      onFinish: (message) => debugPrint('Done: ${message.content}'),
      onError: (error) => debugPrint('Error: $error'),
    );
  }

  @override
  void dispose() {
    _chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _chat,
      builder: (context, _) {
        return Column(
          children: [
            Expanded(
              child: ListView.builder(
                itemCount: _chat.messages.length,
                itemBuilder: (context, i) {
                  final msg = _chat.messages[i];
                  return ListTile(
                    title: Text(msg.role.name),
                    subtitle: Text(msg.text),
                  );
                },
              ),
            ),
            // Optimistic assistant bubble while the response streams in.
            if (_chat.streamingContent.isNotEmpty) Text(_chat.streamingContent),
            if (_chat.status == ChatStatus.streaming)
              const LinearProgressIndicator(),
            ElevatedButton(
              onPressed: () =>
                  _chat.sendMessage(agent: _agent, text: 'Tell me a joke'),
              child: const Text('Ask'),
            ),
          ],
        );
      },
    );
  }
}
```

**State:** `messages` (`List<ModelMessage>`), `status` (`ChatStatus.ready|submitted|streaming|awaitingApproval|error`),
`isLoading`, `error`, `streamingContent` (live buffer of the in-flight reply), `errorPartialContent`
(text that streamed before a failure).

**Per-message state:** `chatMessages` (`List<ChatMessage>`) is `messages` with a stable `id`
per message. A generated turn also records the agent's `provider` and `modelId` and its
`finishReason`. When `stop()`, or a new message while the turn waits for an approval, cuts a turn short,
its text so far is a message with `status == ConversationMessageStatus.interrupted`.
Key per-message UI state (an "answered by" label, a "stopped" marker) by `id`, not by list index.
Pass `generateId` to the constructor to choose the id format.

`initialMessages` remains the caller's live list. `clear()` restores the list's current contents.
Messages that retain the same identity and occurrence keep their ids; new entries get fresh ids.

**Methods:** `sendMessage({agent, text})`, `append(ModelMessage)` (add without generating),
`reload({agent})` / `regenerate({agent})`, `stop()`, `clear()`, `clearError()`,
`addToolApprovalResponse({approvalId, approved, reason})` (for tools with `needsApproval`).

A tool that ran before a stop or an error is not forgotten: the next request, also from `reload()`,
has the call and its result, so the model does not need to ask for it again. A tool that was still
running gets a result that says it is not known whether it ran. The model can still ask for it again,
so make a tool that must not run twice check that itself. The controller keeps these results in
memory. They are not in `messages`, so they are lost if you save and restore that list. Use a
[conversation backend](#conversation-backends) to keep them.

Each `ChatMessage` in `chatMessages` has the `toolCalls` and `toolResults` of its turn, and
`AiChatScaffold` shows their cards above the answer. These live in memory too.

**When an answer fails**, such as for a wrong key, `error` has the reason. A `ConversationController`
chat shows its user a general sentence. The reason is in the debug console, and in the `cause` of the
`ConversationFailedError` that `error` then is.

If a stream fails mid-answer, the text that came through moves to `errorPartialContent`. It is not
added to `messages`, so `reload()` retries the same user turn. The next request, `clearError()`,
`stop()`, and `clear()` discard it.

When a turn goes on after an approval, `streamingContent` and `errorPartialContent` have only the
text that came since then. The finished message has all of it.

> All three controllers expose an `isStreaming` bool. `ChatController` additionally exposes the
> richer `status`/`isLoading` (`isStreaming` there is just `status == ChatStatus.streaming`).

### CompletionController — single-turn completion

```dart
final completion = CompletionController(
  agent: ToolLoopAgent(model: openai.responses('gpt-6-luna')),
);

await completion.complete('Explain async/await in Dart.');
print(completion.completion); // accumulates as it streams

completion.dispose();
```

After an error, `completion` keeps the text that streamed before the failure until the next
`complete()` or `clear()`.

**State:** `completion` (`String`), `isLoading`, `isStreaming`, `error`.
**Methods:** `complete(prompt)`, `stop()`, `clear()`.

### ObjectStreamController — live structured output

Two ways to drive it.

**Ergonomic (`submit`)** — pass a `model` and `schema` up front, then call `submit(prompt)`. It
runs `streamText(... output: Output.object(schema:))` and binds the partial-output stream for you,
giving true `useObject`-style ergonomics:

```dart
final schema = Schema<Map<String, dynamic>>(
  jsonSchema: const {
    'type': 'object',
    'properties': {'title': {'type': 'string'}},
    'required': ['title'],
    'additionalProperties': false,
  },
  fromJson: (json) => json,
);

final controller = ObjectStreamController<Map<String, dynamic>>(
  model: openai.responses('gpt-6-luna'),
  schema: schema,
);

controller.addListener(() => print(controller.value)); // grows as it streams
await controller.submit('Give me a book title as JSON.');

// When the screen goes away:
controller.dispose();
```

The future of `submit` completes when the answer starts, not when it is complete. Show `value` with a
`ListenableBuilder` or an `ObjectStreamView`, or pass `onFinish` to get the last value.

The type can also be a class of your own. Then `fromJson` of the schema makes it, and a part of the
answer that it cannot convert yet is left out.

`submit` throws a `StateError` if `model`/`schema` were not provided.

**Flexible (`bind`)** — adapt any `Stream<T>` of partial values yourself. Build the stream with
`streamText(... output: Output.object(...))` (or anything else) and `bind` its
`partialOutputStream`:

```dart
final streamResult = await streamText<Map<String, dynamic>>(
  model: openai.responses('gpt-6-luna'),
  prompt: 'Give me a book title as JSON.',
  output: Output.object(schema: schema),
);

await controller.bind(
  streamResult.partialOutputStream.map((v) => v as Map<String, dynamic>),
);
```

**State:** `value` (`T?`), `isLoading`, `isStreaming`, `error`.
**Methods:** `submit(prompt)` (requires `model`+`schema`), `bind(Stream<T>)`, `stop()`,
`clear()` / `reset()`.

## Prebuilt widgets

The package ships a small library of composable Material widgets that read only the controllers'
public state. Use them piecemeal, or drop in `AiChatScaffold` for a full chat screen.

| Widget | Purpose |
| --- | --- |
| `AiChatScaffold` | Drop-in chat body: `ChatMessageList` + `ChatComposer` wired to a `ChatController` + `ToolLoopAgent`. |
| `ChatMessageList` | Renders a controller's history + an optimistic streaming bubble; follows the answer until the user scrolls up; optional `messageBuilder`. |
| `ChatMessageBubble` | A single message styled by role (user/assistant/tool), with selectable text. |
| `ChatComposer` | Text field + send button; disabled while loading; optional `onStop` and `onAttach` callbacks. |
| `StreamingTextView` | Text that grows as it streams, with a subtle blinking cursor. |
| `ToolCallCard` | A tool call (name + pretty-printed JSON args) and its result/error. |
| `ReasoningView` | A collapsible panel for reasoning / "thinking" text. |
| `SourceCitations` | A wrap of citation chips for source parts (title + link), with an `onTap` callback. |

### Drop-in chat screen with `AiChatScaffold`

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:material_ui/material_ui.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _agent = ToolLoopAgent(
    model: openai.responses('gpt-6-luna'),
    instructions: 'You are a helpful assistant.',
  );
  final _chat = ChatController();

  @override
  void dispose() {
    _chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chat')),
      body: AiChatScaffold(
        controller: _chat,
        agent: _agent,
        emptyState: const Center(child: Text('Ask me anything')),
        // onAttach: () => pickAndAttachFile(), // wire your own picker
      ),
    );
  }
}
```

Need more control? Compose the pieces yourself: `ChatMessageList` over your own scroll view plus a
`ChatComposer`. A `messageBuilder` or `chatMessageBuilder` draws each whole row, so the default look
and its tool cards are gone there. To change only the cards, use the builders of the next section.

### Your own cards for tools

`toolCallBuilder` draws the card of a call and its result, and `approvalBuilder` draws the question
before a tool runs:

```dart
final screen = AiChatScaffold.conversation(
  conversationController: chat,
  toolCallBuilder: (context, call, result) {
    if (call.toolName != 'bookTable') return null; // the default card
    if (result == null) return const Text('Booking …');
    if (result.isError) return const Text('Not booked');
    return Text(switch (result.output) {
      ToolResultOutputText(:final text) => text, // "Booked for 2."
      ToolResultOutputJson(:final value) => '$value', // a map or a list
      _ => 'Booked',
    });
  },
  approvalBuilder: (context, controller, request) => ToolApprovalCard(
    request: request,
    title: 'Book this table?',
    inputBuilder: (context, input) =>
        Text('For ${(input as Map)['guests']} guests'),
    onApprove: (reason) => controller.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: true,
      reason: reason,
    ),
    onDeny: (reason) => controller.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: false,
      reason: reason,
    ),
  ),
);
```

- **`toolCallBuilder`:** `result` is null while the tool runs, and when it was cut off. A call that the
  user denied has `isError` too, and a `ToolResultOutputExecutionDenied` as its `output`. The types of
  its `output` come from `package:ai_sdk_dart/ai_sdk_dart.dart`. A map that a tool returns is JSON when it
  comes from a server, and text that holds JSON in a local chat. The builder is not
  called when you draw the rows yourself with `messageBuilder` or `chatMessageBuilder`.
- **`approvalBuilder`:** the user decides by what the card shows, so show everything that matters.
  You can return any widget that calls `addToolApprovalResponse`.
- **Colors and shapes** of the default cards follow the `ThemeData` of your app.
- **Answers as widgets** have a `toolCallBuilder` of their own, on
  [`OpenUiChat`](https://pub.dev/packages/open_intelligent_ui_chat#tool-calls-beside-a-page).

### Other languages

Our own texts are English until you translate them with `AiSdkUiStrings`. The texts of Flutter, such as
"Copy" in the text menu, come from the delegates of `material_ui`:

```dart
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

final app = MaterialApp(
  locale: const Locale('de'),
  supportedLocales: const [Locale('de')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  builder: (context, child) => AiSdkUiStringsScope(
    strings: const AiSdkUiStrings(
      messageHint: 'Nachricht …',
      sendMessage: 'Nachricht senden',
      approve: 'Erlauben',
      deny: 'Ablehnen',
      denied: 'Abgelehnt',
    ),
    child: child!,
  ),
  home: Scaffold(
    body: AiChatScaffold.conversation(conversationController: chat),
  ),
);
```

What you leave out stays English. Don't import `flutter_localizations` in the same file: it has a
`GlobalMaterialLocalizations` too, for the old library.

## Riverpod and Bloc lifecycle recipes

The package stays framework-neutral at runtime. Concrete recipes live under
`example/recipes` and use `flutter_riverpod` and `flutter_bloc` as development
dependencies. Riverpod owns an injected backend through `autoDispose`; Bloc
owns its stream subscription and can either dispose an injected backend or
leave it to the caller. Both recipes support replacing a session by cancelling
the old subscription before attaching the new backend.

Persist the conversation as in [Save and restore chats](#save-and-restore-chats) and restore with
`backend.restore(encoded)` before attaching the screen. Restore only decodes
the snapshot and never executes tools. Call `interrupt()` before replacing or
disposing a backend.

## Save and restore chats

A `ConversationController` holds a `Conversation`, which `ConversationCodec` turns into JSON and back.
This app has several chats, saves each one after every change, and opens the newest one first:

```dart
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MaterialApp(home: ChatsPage()));

/// The chats as JSON, by id. Keep them in a file, a database or on your server:
/// this map is empty again after a restart.
final saved = <String, String>{};

final agent = ToolLoopAgent(
  model: MockLanguageModelV4(response: [mockText('Hello from a mock.')]),
);

ConversationController open(String id) {
  final json = saved[id];
  final chat = ConversationController(
    LocalConversationBackend(
      agent: agent,
      initial: json == null
          ? Conversation(id: id, messages: const [])
          : ConversationCodec.decode(jsonDecode(json) as Map<String, dynamic>),
    ),
  );
  chat.changes.listen((_) {
    saved[id] = jsonEncode(ConversationCodec.encode(chat.conversation));
  });
  return chat;
}

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  late var _chat = open(saved.keys.lastOrNull ?? 'chat-1');

  Future<void> _show(String id) async {
    Navigator.pop(context);
    await _chat.interrupt(); // an answer that still arrives is saved as stopped
    if (mounted) setState(() => _chat = open(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_chat.conversation.id)),
    drawer: Drawer(
      child: ListView(
        children: [
          for (final id in saved.keys)
            ListTile(title: Text(id), onTap: () => _show(id)),
          ListTile(
            title: const Text('New chat'),
            onTap: () => _show('chat-${saved.length + 1}'),
          ),
        ],
      ),
    ),
    body: AiChatScaffold.conversation(
      key: ObjectKey(_chat), // a new chat gets a new screen
      conversationController: _chat,
    ),
  );
}
```

- **Saved:** texts, reasoning, files, sources, tool calls with their results, and open questions. A
  question that waited when the app was closed can still be answered.
- **An answer that still ran** when the app was closed comes back as stopped.
- **Restoring runs nothing.** It calls no model and no tool.
- **With a server**, use a `RemoteConversationBackend` with a transport of its own for each chat. Keep
  the id of a chat, and send it as the
  [server guide](https://pub.dev/packages/ai_sdk_server#the-flutter-client) says. The server refuses
  a chat that you saved without it when an answer has a tool call: start a new one, or take the calls out.
- **A `ChatController` can't be saved this way.** Its messages are `ModelMessage`s, which have no JSON
  form. Start with a `ConversationController` if you want to keep chats.
- **Files are part of the JSON**, so a chat with images can get large.

The [showcase](https://github.com/codenameakshay/ai_sdk_dart/tree/main/examples/showcase) does the same with a file on each platform, and with
answers as widgets.

## Conversation backends

Conversation-aware applications can use `ConversationController` with either
`LocalConversationBackend` (a `ToolLoopAgent`) or
`RemoteConversationBackend` (`RemoteConversationTransport`). Both expose the
same typed `Conversation` snapshots and change stream, so widgets can render
either backend through the same bridge. `ConversationCodec.decode` is used for
restore and does not execute tools. Unknown parts are retained as
`UnknownPart`; provider-specific file payloads should remain opaque unless the
backend supplies a verified URI.

`AiChatScaffold.conversation(conversationController: controller)` renders the
same scaffold from a `ConversationController` instead of a bare
`ChatController` — inline `ToolApprovalCard`s and its `errorBuilder` work
either way. When the backend also implements `ConversationRetryBackend`
(`LocalConversationBackend` and `RemoteConversationBackend` both do),
`controller.retryInfo`/`retryLastTurn()` report whether the last turn is
safely retryable — a turn that already executed a tool or provider action is
reported `unsafe` rather than silently replayed. With `RemoteConversationBackend`,
the server may have started a tool that the app never saw, so give a tool that
must not run twice an approval, or a check of its own.

## License

MIT
