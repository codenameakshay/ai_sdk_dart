import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A turn that has text before an approval and a tool card, as the user sees it
/// and as the model reads it in the next turn.
void main() {
  late List<String> ran;
  late MockLanguageModelV4 model;
  late ChatController chat;

  setUp(() {
    ran = [];
    chat = ChatController();
  });

  LanguageModelV4ToolCallPart call(String name) =>
      mockToolCall(toolName: name, toolCallId: name, input: const {});

  // Cancelling a stream ends on the real event loop, not on the fake one.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> say(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settle(tester);
  }

  /// Opens a chat whose first turn reads a file and then asks to delete it.
  Future<void> open(WidgetTester tester) async {
    model = MockLanguageModelV4(
      respond: (options) {
        final last = options.prompt.messages.last;
        if (last.role == LanguageModelV4Role.user) {
          final asked = (last.content.single as LanguageModelV4TextPart).text;
          if (asked != 'Clean up') return [mockText('You said: $asked')];
          return [mockText('I look. '), call('read')];
        }
        final result = last.content.last as LanguageModelV4ToolResultPart;
        return switch (result) {
          LanguageModelV4ToolResultPart(toolName: 'read') => [
            mockText('I delete it. '),
            call('delete'),
          ],
          LanguageModelV4ToolResultPart(isError: true) => [
            mockText('I keep it.'),
          ],
          _ => [mockText('It is gone.')],
        };
      },
    );
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold(
            controller: chat,
            agent: ToolLoopAgent(
              model: model,
              maxSteps: 5,
              tools: {
                for (final name in ['read', 'delete'])
                  name: tool(
                    inputSchema: jsonSchema(const {'type': 'object'}),
                    needsApproval: (input, options) => name == 'delete',
                    execute: (input, options) async {
                      ran.add(name);
                      return '$name done';
                    },
                  ),
              },
            ),
          ),
        ),
      ),
    );
    await say(tester, 'Clean up');
    expect(chat.status, ChatStatus.awaitingApproval);
    expect(ran, ['read']);
  }

  /// The texts and cards from top to bottom.
  List<String> transcript(WidgetTester tester) {
    final rows = <(double, String)>[];
    for (final element in find.byType(ToolCallCard).evaluate()) {
      final card = element.widget as ToolCallCard;
      final output = card.result?.output;
      rows.add((
        tester.getTopLeft(find.byElementPredicate((e) => e == element)).dy,
        '[${card.call.toolName}'
            '${switch (output) {
              ToolResultOutputText(:final text) => ': $text',
              ToolResultOutputExecutionDenied() => ' denied',
              _ => '',
            }}]',
      ));
    }
    for (final entry in chat.chatMessages) {
      final text = entry.message.text;
      final found = find.descendant(
        of: find.byType(ChatMessageList),
        matching: find.text(text),
      );
      expect(found, findsOneWidget, reason: 'Shown once: $text');
      rows.add((tester.getTopLeft(found).dy, text));
    }
    rows.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final row in rows) row.$2];
  }

  /// What the latest request sent, one entry for each part.
  List<String> sent() => [
    for (final message in model.streamCalls.last.prompt.messages)
      for (final part in message.content)
        switch (part) {
          LanguageModelV4TextPart(:final text) => '${message.role.name}: $text',
          LanguageModelV4ToolCallPart(:final toolName) => 'call $toolName',
          LanguageModelV4ToolResultPart(:final toolName, :final output) =>
            'result $toolName: ${(output as ToolResultOutputText).text}',
          _ => '${part.runtimeType}',
        },
  ];

  testWidgets('approved', (tester) async {
    await open(tester);
    await tester.tap(find.text('Approve'));
    await settle(tester);
    expect(ran, ['read', 'delete']);
    const answer = 'I look. I delete it. It is gone.';
    expect(transcript(tester), [
      'Clean up',
      '[read: read done]',
      '[delete: delete done]',
      answer,
    ]);
    final entry = chat.chatMessages.last;
    expect([for (final c in entry.toolCalls) c.toolName], ['read', 'delete']);
    expect(entry.toolResults, hasLength(2));

    await say(tester, 'Thanks');
    expect(transcript(tester), [
      'Clean up',
      '[read: read done]',
      '[delete: delete done]',
      answer,
      'Thanks',
      'You said: Thanks',
    ]);
    expect(sent(), ['user: Clean up', 'assistant: $answer', 'user: Thanks']);
    expect(ran, ['read', 'delete']);
  });

  testWidgets('denied', (tester) async {
    await open(tester);
    await tester.tap(find.text('Deny'));
    await settle(tester);
    expect(ran, ['read']);
    const answer = 'I look. I delete it. I keep it.';
    expect(transcript(tester), [
      'Clean up',
      '[read: read done]',
      '[delete denied]',
      answer,
    ]);

    await say(tester, 'Thanks');
    expect(transcript(tester).skip(3), [answer, 'Thanks', 'You said: Thanks']);
    expect(sent(), ['user: Clean up', 'assistant: $answer', 'user: Thanks']);
  });

  testWidgets('stopped at the question', (tester) async {
    await open(tester);
    await tester.runAsync(chat.stop);
    await settle(tester);
    expect(chat.pendingApprovalRequests, isEmpty);
    expect(ran, ['read']);
    final shown = transcript(tester);
    // The call that nobody answered has no card.
    expect(shown, ['Clean up', '[read: read done]', 'I look. I delete it. ']);
    expect(
      chat.chatMessages.last.status,
      ConversationMessageStatus.interrupted,
    );

    await say(tester, 'Go on');
    expect(transcript(tester).skip(shown.length), ['Go on', 'You said: Go on']);
    // The model knows that the file was read, and reads each text once.
    expect(sent(), [
      'user: Clean up',
      'assistant: I look. ',
      'call read',
      'result read: read done',
      'assistant: I delete it. ',
      'user: Go on',
    ]);
    expect(ran, ['read']);
  });

  testWidgets('a new message at the question', (tester) async {
    await open(tester);
    await tester.runAsync(
      () => chat.sendMessage(
        agent: ToolLoopAgent(model: model),
        text: 'Leave it',
      ),
    );
    await settle(tester);
    expect(ran, ['read']);
    expect(transcript(tester), [
      'Clean up',
      '[read: read done]',
      'I look. I delete it. ',
      'Leave it',
      'You said: Leave it',
    ]);
    expect(sent(), [
      'user: Clean up',
      'assistant: I look. ',
      'call read',
      'result read: read done',
      'assistant: I delete it. ',
      'user: Leave it',
    ]);
  });
}
