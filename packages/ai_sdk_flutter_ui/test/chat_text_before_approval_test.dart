import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  late MockLanguageModelV4 model;
  late ChatController chat;

  LanguageModelV4ToolCallPart ask(String id) =>
      mockToolCall(toolName: 'ask', input: const {}, toolCallId: id);

  Future<void> send(
    List<List<LanguageModelV4ContentPart>> responses, {
    Object? streamError,
  }) async {
    model = MockLanguageModelV4(responses: responses);
    chat = ChatController();
    await chat.sendMessage(
      agent: ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {
          'ask': tool(
            inputSchema: jsonSchema(const {'type': 'object'}),
            needsApproval: (input, options) => true,
            execute: (input, options) async => 'ran',
          ),
        },
      ),
      text: 'go',
    );
    await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
  }

  Future<void> answer({bool approved = true}) async {
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: approved,
    );
    await pumpUntil(
      () =>
          chat.status == ChatStatus.ready ||
          chat.status == ChatStatus.awaitingApproval,
    );
  }

  List<String> sent() => [
    for (final message in model.streamCalls.last.prompt.messages)
      for (final part in message.content.whereType<LanguageModelV4TextPart>())
        '${message.role.name}: ${part.text}',
  ];

  List<String?> texts() => [for (final m in chat.messages) m.content];

  tearDown(() => chat.dispose());

  test('an approved turn keeps the text from before the question', () async {
    await send([
      [mockText('I look it up. '), ask('1')],
      [mockText('It is there.')],
      [mockText('Bye.')],
    ]);
    expect(texts(), ['go']);
    expect(chat.streamingContent, isEmpty);
    await answer();
    expect(texts(), ['go', 'I look it up. It is there.']);
    expect(chat.chatMessages.last.status, ConversationMessageStatus.complete);

    await chat.sendMessage(
      agent: ToolLoopAgent(model: model),
      text: 'thanks',
    );
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(sent(), [
      'user: go',
      'assistant: I look it up. It is there.',
      'user: thanks',
    ]);
  });

  test('a denied turn and two questions keep all text', () async {
    await send([
      [mockText('One. '), ask('1')],
      [mockText('Two. '), ask('2')],
      [mockText('Three.')],
    ]);
    await answer();
    expect(chat.status, ChatStatus.awaitingApproval);
    await answer(approved: false);
    expect(texts(), ['go', 'One. Two. Three.']);
  });

  test('stop at the question keeps the text as interrupted', () async {
    await send([
      [mockText('I look it up. '), ask('1')],
      [mockText('Bye.')],
    ]);
    await chat.stop();
    expect(texts(), ['go', 'I look it up. ']);
    final entry = chat.chatMessages.last;
    expect(entry.status, ConversationMessageStatus.interrupted);
    expect(entry.modelId, model.modelId);

    await chat.sendMessage(
      agent: ToolLoopAgent(model: model),
      text: 'next',
    );
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(sent(), ['user: go', 'assistant: I look it up. ', 'user: next']);
  });

  test('a new message at the question keeps the text', () async {
    await send([
      [mockText('I look it up. '), ask('1')],
      [mockText('Fine.')],
    ]);
    await chat.sendMessage(
      agent: ToolLoopAgent(model: model),
      text: 'no',
    );
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(texts(), ['go', 'I look it up. ', 'no', 'Fine.']);
    expect(sent(), ['user: go', 'assistant: I look it up. ', 'user: no']);
  });

  test('stop after a resumed turn failed adds no message', () async {
    await send([
      [mockText('I look it up. '), ask('1')],
    ]);
    // The answer calls a tool that the agent does not have, so the run fails.
    final request = chat.pendingApprovalRequests.single;
    model.responses![0] = [mockToolCall(toolName: 'gone', input: const {})];
    chat.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: true,
    );
    await pumpUntil(() => chat.status == ChatStatus.error);
    await chat.stop();
    expect(texts(), ['go']);
  });

  test('streamingContent never shows the text from before', () async {
    for (final end in [
      () => answer(),
      () => chat.stop(),
      () => chat.sendMessage(
        agent: ToolLoopAgent(model: model),
        text: 'no',
      ),
    ]) {
      await send([
        [mockText('Before. '), ask('1')],
        [mockText('After.')],
      ]);
      final shown = <String>{};
      chat.addListener(() => shown.add(chat.streamingContent));
      await end();
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(chat.messages[1].text, startsWith('Before. '));
      expect(shown, isNotEmpty);
      expect(shown, everyElement(isNot(contains('Before'))));
    }
  });

  test('a question without text adds no message', () async {
    await send([
      [ask('1')],
      [mockText('Fine.')],
    ]);
    await chat.stop();
    expect(texts(), ['go']);
  });

  test('reload and clear drop the text of the question', () async {
    await send([
      [mockText('Old. '), ask('1')],
      [mockText('New.')],
    ]);
    await chat.reload();
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(texts(), ['go', 'New.']);
    chat.clear();
    expect(chat.messages, isEmpty);
  });

  test('stop after a tool ran sends the text once', () async {
    model = MockLanguageModelV4(
      responses: [
        [mockText('First. '), mockToolCall(toolName: 'free', input: const {})],
        [mockText('Second. '), ask('1')],
        [mockText('Bye.')],
      ],
    );
    chat = ChatController();
    await chat.sendMessage(
      agent: ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {
          'free': dynamicTool(execute: (input, options) async => 'x'),
          'ask': dynamicTool(
            execute: (input, options) async => 'x',
            needsApproval: (input, options) => true,
          ),
        },
      ),
      text: 'go',
    );
    await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
    await chat.stop();
    expect(texts(), ['go', 'First. Second. ']);
    await chat.sendMessage(
      agent: ToolLoopAgent(model: model),
      text: 'next',
    );
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(
      sent().join('|'),
      'user: go|assistant: First. |'
      'assistant: Second. |user: next',
    );
  });
}
