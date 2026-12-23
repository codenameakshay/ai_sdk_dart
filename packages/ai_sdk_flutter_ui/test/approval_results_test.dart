import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// `ask` needs an approval, `free` does not, and `broken` fails after one.
ToolLoopAgent _agent(List<List<LanguageModelV4ContentPart>> responses) {
  Tool<Map<String, dynamic>, String> tested(
    ToolApprovalPolicy policy,
    Future<String> Function(Map<String, dynamic>, ToolExecutionOptions) execute,
  ) => tool(
    inputSchema: jsonSchema({'type': 'object'}),
    approvalPolicy: policy,
    execute: execute,
  );
  return ToolLoopAgent(
    model: MockLanguageModelV4(responses: responses),
    maxSteps: 5,
    tools: {
      'ask': tested(
        ToolApprovalPolicy.always,
        (_, options) async => 'ran ${options.toolCallId}',
      ),
      'free': tested(
        ToolApprovalPolicy.never,
        (_, options) async => 'ran ${options.toolCallId}',
      ),
      'broken': tested(
        ToolApprovalPolicy.always,
        (_, _) async => throw StateError('no table'),
      ),
    },
  );
}

LanguageModelV4ToolCallPart _call(String tool, String id) =>
    mockToolCall(toolName: tool, toolCallId: id, input: const {});

List<String> _results(ChatController chat) => [
  for (final result in chat.lastToolResults)
    '${result.toolCallId}: ${(result.output as ToolResultOutputText).text}'
        '${result.isError ? ' (error)' : ''}',
];

Future<void> _answer(
  ChatController chat,
  Map<String, bool> approved, {
  String? reason,
}) async {
  await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
  final requests = chat.pendingApprovalRequests;
  expect(requests.map((request) => request.toolCall.toolCallId), approved.keys);
  for (final request in requests) {
    chat.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: approved[request.toolCall.toolCallId]!,
      reason: reason,
    );
  }
  await pumpUntil(
    () =>
        chat.status == ChatStatus.ready ||
        chat.status == ChatStatus.awaitingApproval,
  );
}

void main() {
  group('lastToolResults after an approval', () {
    late ChatController chat;
    setUp(() => chat = ChatController());
    tearDown(() => chat.dispose());

    test('holds the result of the approved call', () async {
      final agent = _agent([
        [_call('ask', 'a')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'a': true});
      expect(_results(chat), ['a: ran a']);
    });

    test('holds the refusal of a denied call, with its reason', () async {
      final agent = _agent([
        [_call('ask', 'a')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'a': false}, reason: 'Too late.');
      expect(_results(chat), ['a: Too late. (error)']);
    });

    test('holds the error of an approved call that fails', () async {
      final agent = _agent([
        [_call('broken', 'a')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'a': true});
      expect(chat.lastToolResults.single.isError, isTrue);
    });

    test('keeps the order of the calls', () async {
      final agent = _agent([
        [_call('free', 'before')],
        [_call('ask', 'yes'), _call('free', 'between'), _call('ask', 'no')],
        [_call('free', 'after')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'yes': true, 'no': false});
      expect(_results(chat), [
        'before: ran before',
        'yes: ran yes',
        'between: ran between',
        'no: Tool execution denied. (error)',
        'after: ran after',
      ]);
    });

    test('holds each result once after a second approval', () async {
      final agent = _agent([
        [_call('ask', 'a')],
        [_call('ask', 'b')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'a': true});
      expect(chat.status, ChatStatus.awaitingApproval);
      expect(_results(chat), ['a: ran a']);
      await _answer(chat, {'b': true});
      expect(_results(chat), ['a: ran a', 'b: ran b']);
    });

    test('has nothing from the history or from an earlier turn', () async {
      chat.dispose();
      chat = ChatController(
        initialMessages: [
          const ModelMessage(role: ModelMessageRole.user, content: 'before'),
          ModelMessage.parts(
            role: ModelMessageRole.assistant,
            parts: [_call('free', 'old')],
          ),
          ModelMessage.parts(
            role: ModelMessageRole.tool,
            parts: const [
              LanguageModelV4ToolResultPart(
                toolCallId: 'old',
                toolName: 'free',
                output: ToolResultOutputText('old'),
              ),
            ],
          ),
        ],
      );
      final agent = _agent([
        [_call('ask', 'a')],
        [mockText('done')],
        [_call('ask', 'b')],
        [mockText('done')],
      ]);
      await chat.sendMessage(agent: agent, text: 'go');
      await _answer(chat, {'a': true});
      expect(_results(chat), ['a: ran a']);
      await chat.sendMessage(agent: agent, text: 'again');
      await _answer(chat, {'b': true});
      expect(_results(chat), ['b: ran b']);
    });
  });

  for (final (name, scaffold) in [
    (
      'a chat controller',
      (ToolLoopAgent agent) =>
          AiChatScaffold(controller: ChatController(), agent: agent),
    ),
    (
      'a conversation',
      (ToolLoopAgent agent) => AiChatScaffold.conversation(
        conversationController: ConversationController(
          LocalConversationBackend(
            agent: agent,
            initial: Conversation(id: 'chat', messages: const []),
          ),
        ),
      ),
    ),
  ]) {
    for (final (button, icon, output) in [
      ('approve', Icons.check_circle_outline_rounded, 'ran a'),
      ('deny', Icons.error_outline_rounded, 'Tool execution denied.'),
    ]) {
      testWidgets('the card of $name shows what "$button" did', (tester) async {
        final agent = _agent([
          [_call('ask', 'a')],
          [mockText('done')],
        ]);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: scaffold(agent))),
        );
        Future<void> tap(String key) => tester.tap(find.byKey(ValueKey(key)));
        Future<void> wait(Finder finder) => tester.runAsync(() async {
          for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            await tester.pump(const Duration(milliseconds: 50));
          }
        });
        await tester.enterText(
          find.byKey(const ValueKey('chat-composer-field')),
          'go',
        );
        await tap('chat-composer-send');
        await wait(find.byKey(ValueKey('tool-approval-$button')));
        await tap('tool-approval-$button');
        await wait(find.text(output));

        expect(find.text('done'), findsOneWidget);
        final card = find.byType(ToolCallCard);
        expect(card, findsOneWidget);
        for (final part in [find.byIcon(icon), find.text(output)]) {
          expect(find.descendant(of: card, matching: part), findsOneWidget);
        }
      });
    }
  }
}
