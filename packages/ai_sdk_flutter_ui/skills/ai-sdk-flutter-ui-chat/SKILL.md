---
name: ai-sdk-flutter-ui-chat
description: >-
  Rules for an AI chat in a Flutter app with ai_sdk_flutter_ui: where the model
  and the API key live, AiChatScaffold, ConversationController, tools that change
  something in the app, material_ui and widget tests. Use when you add or change
  an AI chat in a Flutter app.
---

# An AI chat in a Flutter app

## Decide first where the model runs

| The app is | The model, the key and the tools are | Use |
|---|---|---|
| For other people: a store, the web, a test group | on a server | `AiChatScaffold.conversation` with a `RemoteConversationBackend` |
| Only for the developer's own machine, a local model or a mock | in the app | `AiChatScaffold.conversation` with a `LocalConversationBackend` and a `ToolLoopAgent` |

For the first kind, the app contains no provider package and no key, also not
through `--dart-define`. When a developer gives you a key for an app that they
will publish, build the first kind and tell them why. Do not build the second
kind and add a warning.

The server is a small Dart program in its own folder. The `README.md` of
`ai_sdk_server` has a complete one, with sign-in, tools for each user and
approval. Follow it, and do not design your own protocol.

## The app

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(MyApp(chat: remoteChat()));

ConversationController remoteChat() => ConversationController(
  RemoteConversationBackend(
    transport: RemoteConversationTransport(
      endpoint: Uri.parse('http://127.0.0.1:8080/chat'),
      authHeaders: () => {'Authorization': 'Bearer demo'}, // the user's session
      body: (chat) => {'id': chat.id}, // from the first message of a chat on
    ),
    initial: Conversation(id: 'chat-1', messages: const []),
  ),
);

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.chat});

  final ConversationController chat;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: AiChatScaffold.conversation(conversationController: chat),
      ),
    ),
  );
}
```

- The chat shows streaming text, tool calls and approval cards by itself.
- To change the card of one tool, pass `toolCallBuilder`, and for the question
  before a tool runs `approvalBuilder`. Do not use `chatMessageBuilder` for this:
  it replaces the whole row, with its text and its other cards.
- To save a chat, listen to `chat.changes` and store
  `ConversationCodec.encode(chat.conversation)`, with the status `streaming` of a
  message changed to `interrupted`. Otherwise a chat that was saved in the middle
  of an answer takes no new message after a restart. "Save and restore chats" in
  the package's `README.md` has a complete app with several chats.
- `AiChatScaffold.conversation` disposes its controller when it leaves the
  tree. With tabs, keep it in an `IndexedStack`, or pass
  `disposeConversationController: false` and dispose it yourself.
- The chat uses the colors and the language of an app that imports
  `material_ui`. Add no wrapper. If the app has a `MaterialUiCompatibilityBridge`
  only for this chat, remove it.
- An app that still imports `package:flutter/material.dart` can keep that import.
  There the chat works with Flutter's default colors and English labels. To use
  the app's own, copy the `MaterialUiWrapper` from
  https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md
  into the app.
- The chat needs Flutter 3.44 or later. If the app has no `material_ui` yet, the
  snippets here need `flutter pub add material_ui`.

## A tool that changes something in the app

Tools run on the server, so they cannot reach the app's state. Let the tool
return the data, with `approvalPolicy: ToolApprovalPolicy.always` if the user
must confirm. The app reads the results out of the conversation:

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/widgets.dart';

/// Shows what the server's `addItem` tool returned in [chat].
class ShoppingList extends StatelessWidget {
  const ShoppingList({super.key, required this.chat});

  final ConversationController chat;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: chat.changes,
    builder: (context, _) => ListView(
      children: [
        for (final item in resultsOf(chat.conversation, 'addItem'))
          Text('$item'),
      ],
    ),
  );
}

/// What the tool [name] returned, without denied and failed calls.
List<Object?> resultsOf(Conversation chat, String name) {
  final parts = chat.messages.expand((message) => message.parts).toList();
  final calls = {
    for (final call in parts.whereType<ToolCallPart>())
      if (call.name == name) call.callId,
  };
  return [
    for (final result in parts.whereType<ToolResultPart>())
      if (calls.contains(result.callId) &&
          !result.isError &&
          !result.preliminary)
        result.output,
  ];
}
```

- Compute the list from `chat.conversation` on every change, as above. If you
  copy the results into your own state instead, start listening in `initState`
  and add each `callId` only once.
- Find the call through `callId`. `ToolResultPart.toolName` is null in a chat
  with a server.
- Let the tool return a string if you can. A map arrives as a map from a server,
  but as JSON text from the `LocalConversationBackend` of a test.

## Widget tests

```dart
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows the answer', (tester) async {
    final chat = ConversationController(
      LocalConversationBackend(
        agent: ToolLoopAgent(
          model: MockLanguageModelV4(response: [mockText('Hello!')]),
        ),
        initial: Conversation(id: 'test', messages: const []),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold.conversation(conversationController: chat),
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'Hi');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Send message'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('Hello!'), findsOneWidget);
  });
}
```

- Send and wait inside `tester.runAsync`. This works for both kinds of chat.
  With a `ChatController`, `pumpAndSettle` times out without it.
- Look for `EditableText`. In a test that imports
  `package:flutter/material.dart`, `find.byType(TextField)` does not find the
  chat's field, because that is another `TextField` class.
