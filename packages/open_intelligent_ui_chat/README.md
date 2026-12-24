# open_intelligent_ui_chat

OpenUiChat and OpenUiUserMessage: Open Intelligent UI answers in an `ai_sdk_flutter_ui` chat. It brings
ai_sdk_dart and ai_sdk_flutter_ui.

Install:

```sh
flutter pub add open_intelligent_ui_chat
```

## Use

```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_maps/open_intelligent_ui_maps.dart';

final builders = composeBuilders([mapBuilders]);
final library = intelligentUiFor(builders);
final agent = ToolLoopAgent(
  model: model,
  instructions: library.systemPrompt(chatPromptFor(library)),
);
final chat = OpenUiChat(
  controller: controller,
  agent: agent,
  library: library,
  builders: builders,
);

AiChatScaffold(
  controller: controller,
  agent: agent,
  chatMessageBuilder: chat.buildMessage,
);
```

> **Needs Flutter 3.44 or later.** The widgets use the [`material_ui`](https://pub.dev/packages/material_ui)
> package. An app that still uses `package:flutter/material.dart` works too, and needs a wrapper to pass on its
> colors: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

`OpenUiChat` advertises only the components its builders draw. Pass the builders of the plugins you
add, as above.

## Tool calls beside a page

A page shows without the tool calls of its message. `toolCallBuilder` draws them above the page, also
for a message that has no text yet because it waits for the user's approval:

```dart
final chat = OpenUiChat(
  controller: controller,
  agent: ToolLoopAgent(model: model),
  toolCallBuilder: (context, message, call) =>
      ToolCallCard(call: call.call, result: call.result),
);
```

`call.approvalStatus` is pending, approved or rejected, and null for a call that needed no approval.
Answer with `controller.addToolApprovalResponse(approvalId: call.approvalId!, approved: true)`. A
`ConversationChatController` knows the calls of every message. A plain `ChatController` knows those of
every answer that it wrote itself, but none while an answer runs or waits for approval: it adds the
answer when the turn is complete. Of messages that your app gave it, it knows only the calls in their
parts.

## Custom transport

`send` carries `@ToAssistant` turns over any transport instead of an agent. The chat does not add
the turn to the transcript; the transport does, as `ConversationChatController.sendText` does.

```dart
final chat = OpenUiChat(
  controller: controller,
  send: (text) async {
    controller.append(ModelMessage(role: ModelMessageRole.user, content: text));
    final reply = await myServer.answer(text); // OpenUI text
    controller.append(
      ModelMessage(role: ModelMessageRole.assistant, content: reply),
    );
  },
  locale: 'en-US',
  records: (id) => [BoundRecord('orders', orders)],
);
```

## Render one answer

`OpenUiAnswerView` renders one message of an `OpenUiAnswers` (ai_sdk_openui) by its id, for a
transport that keeps answers outside a chat transcript:

```dart
final answers = OpenUiAnswers(library: library, onSave: (id, text) => store(id, text));
answers.append(id, delta); // or update, patch, listen, finish
OpenUiAnswerView(answers: answers, id: id, onToAssistant: sendTurn);
```

Part of [open_intelligent_ui](https://pub.dev/packages/open_intelligent_ui); see its README.
