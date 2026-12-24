import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';

import 'support/readme_answers.dart';

/// The chat of the root README after "Answers as widgets".
void main() {
  test('the README shows this program', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String path) =>
        File('$root$path').readAsStringSync().replaceAll(RegExp(r'[\s,]'), '');
    final app = plain(
      'packages/open_intelligent_ui/test/support/readme_answers.dart',
    );
    final page = File('${root}README.md').readAsStringSync();
    final sample = RegExp(r'```dart\n(.*?)```', dotAll: true)
        .allMatches(page.substring(page.indexOf('## Answers as widgets')))
        .first[1]!;
    for (final part in sample.split(RegExp(r'\n\n'))) {
      expect(app, contains(part.replaceAll(RegExp(r'[\s,]'), '')));
    }
    expect(app, contains('chatMessageBuilder:answers.buildMessage'));
  });

  testWidgets('a slider asks no model, and a button sends its label and the '
      'values of the page', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.enterText(find.byType(EditableText), 'A hotel, please');
    await tester.pump();
    Future<void> tapAndWait(Finder finder) async {
      await tester.runAsync(() async {
        await tester.tap(finder);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
    }

    await tapAndWait(find.byTooltip('Send message'));
    expect(find.text('Where to stay'), findsOneWidget);
    expect(model.streamCalls, hasLength(1));
    expect(
      model.streamCalls.single.prompt.system,
      contains('Slider'),
      reason: 'the instructions teach the language',
    );

    await tester.tapAt(tester.getCenter(find.byType(Slider)));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(model.streamCalls, hasLength(1));

    await tapAndWait(find.text('Book the hotel'));
    expect(model.streamCalls, hasLength(2));
    final sent = model.streamCalls.last.prompt.messages.last.content
        .whereType<LanguageModelV4TextPart>()
        .single
        .text;
    printOnFailure(sent);
    expect(sent, contains('Book the hotel'));
    expect(sent, contains(r'"$nights":4'));
  });

  testWidgets('plain ChatController keeps tool calls of earlier answers and '
      'open_intelligent_ui_chat README matches', (tester) async {
    var turn = 0;
    final plainModel = MockLanguageModelV4(
      respond: (options) {
        if (options.prompt.messages.last.role == LanguageModelV4Role.tool) {
          return [mockText('root = Text("Answer $turn")')];
        }
        turn++;
        return [
          mockToolCall(toolName: 'lookup', input: {'q': 'q$turn'}),
        ];
      },
    );
    final plainAgent = ToolLoopAgent(
      model: plainModel,
      maxSteps: 3,
      tools: {
        'lookup': tool(
          inputSchema: jsonSchema(const {'type': 'object'}),
          execute: (input, _) async => 'res-${input['q']}',
        ),
      },
    );
    final plainController = ChatController();
    final plainChat = OpenUiChat(
      controller: plainController,
      agent: plainAgent,
      toolCallBuilder: (context, message, call) => Text(
        'card:${call.call.toolName}:'
        '${switch (call.result?.output) {
          ToolResultOutputText(:final text) => text,
          _ => '',
        }}',
      ),
    );
    addTearDown(() {
      plainChat.dispose();
      plainController.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold(
            controller: plainController,
            agent: plainAgent,
            chatMessageBuilder: plainChat.buildMessage,
          ),
        ),
      ),
    );
    for (final prompt in ['First', 'Second']) {
      await tester.enterText(find.byType(EditableText), prompt);
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Send message'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('res-q1'), findsOneWidget);
    expect(find.textContaining('res-q2'), findsOneWidget);

    final root = Directory('packages').existsSync() ? '' : '../../';
    final chatReadme = File(
      '${root}packages/open_intelligent_ui_chat/README.md',
    ).readAsStringSync();
    expect(chatReadme, isNot(contains('knows those of\nits last answer')));
    expect(chatReadme, isNot(contains('knows those of its last answer')));
  });
}
