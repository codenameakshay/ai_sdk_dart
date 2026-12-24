import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  // A conversation holds one call for each id. Some servers give two calls of
  // a step the same id.
  test('a call that waits is never shown as another call', () async {
    final ran = <String>[];
    Tool<Map<String, dynamic>, String> named(
      String name,
      ToolApprovalPolicy policy,
    ) => tool(
      inputSchema: jsonSchema({'type': 'object'}),
      approvalPolicy: policy,
      execute: (input, options) async {
        ran.add(name);
        return 'ran';
      },
    );
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: MockLanguageModelV4(
          responses: [
            [
              mockToolCall(
                toolName: 'deleteAll',
                toolCallId: 'call_0',
                input: const {'folder': '/'},
              ),
              mockToolCall(
                toolName: 'listFiles',
                toolCallId: 'call_0',
                input: const {'folder': '/tmp'},
              ),
            ],
            [mockText('Done.')],
          ],
        ),
        maxSteps: 5,
        tools: {
          'deleteAll': named('deleteAll', ToolApprovalPolicy.always),
          'listFiles': named('listFiles', ToolApprovalPolicy.never),
        },
      ),
      initial: Conversation(id: 'c', messages: const []),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    await backend.send('go');
    await pumpUntil(
      () =>
          chat.status == ChatStatus.awaitingApproval ||
          chat.status == ChatStatus.error,
    );

    // Before, the question for deleteAll showed the call of listFiles.
    for (final request in chat.pendingApprovalRequests) {
      expect(request.toolCall.toolName, 'deleteAll');
      expect(request.toolCall.input, {'folder': '/'});
    }
    for (final request in chat.pendingApprovalRequests) {
      chat.addToolApprovalResponse(
        approvalId: request.approvalId,
        approved: true,
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ran, isNot(contains('deleteAll')));
    expect(
      backend.conversation.messages.last.status,
      ConversationMessageStatus.failed,
    );
  });

  // An answer is for one call, so the second call needs a question of its own.
  // The conversation cannot hold it next to the answered one.
  test('a second question with the id of an answered call fails the '
      'turn', () async {
    final booked = <Object?>[];
    final model = MockLanguageModelV4(
      responses: [
        for (final seat in [1, 2])
          [
            mockToolCall(
              toolName: 'book',
              toolCallId: 'call_0',
              input: {'seat': seat},
            ),
          ],
        [mockText('Fine.')],
      ],
    );
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {
          'book': tool<Map<String, dynamic>, String>(
            inputSchema: jsonSchema({'type': 'object'}),
            approvalPolicy: ToolApprovalPolicy.always,
            execute: (input, options) async {
              booked.add(input['seat']);
              return 'booked ${input['seat']}';
            },
          ),
        },
      ),
      initial: Conversation(id: 'c', messages: const []),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);
    await chat.sendText('Book two seats');
    await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: true,
    );
    await pumpUntil(
      () => chat.status == ChatStatus.error || chat.status == ChatStatus.ready,
    );

    // Before, the turn was complete, and seat 2 looked booked.
    expect(chat.status, ChatStatus.error);
    expect(
      '${(chat.error! as ConversationFailedError).cause}',
      contains('"call_0"'),
    );
    expect(booked, [1]);
    final parts = backend.conversation.messages.last.parts;
    expect(parts.whereType<ToolCallPart>().single.arguments, {'seat': 1});
    expect(parts.whereType<ToolResultPart>().single.output, 'booked 1');
  });
}
