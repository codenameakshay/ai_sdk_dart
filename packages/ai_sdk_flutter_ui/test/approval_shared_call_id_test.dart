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
}
