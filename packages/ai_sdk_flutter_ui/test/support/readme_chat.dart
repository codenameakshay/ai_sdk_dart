import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MyApp());

final chat = ConversationController(
  LocalConversationBackend(
    agent: agent,
    initial: Conversation(id: 'chat-1', messages: const []),
  ),
);

final agent = ToolLoopAgent(
  model: model,
  tools: {'bookTable': bookTable},
  maxSteps: 5,
);

final model = MockLanguageModelV4(
  respond: (options) =>
      options.prompt.messages.last.role == LanguageModelV4Role.tool
      ? [
          mockText(
            'I am a mock, so I always say this. Connect a real model next.',
          ),
        ]
      : [
          mockToolCall(toolName: 'bookTable', input: {'guests': 2}),
        ],
);

final bookTable = tool(
  description: 'Book a table at the restaurant.',
  inputSchema: jsonSchema({
    'type': 'object',
    'properties': {
      'guests': {'type': 'integer'},
    },
    'required': ['guests'],
  }),
  approvalPolicy: ToolApprovalPolicy.always, // ask the user first
  execute: (input, _) async => 'Booked for ${input['guests']}.',
);

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Table for two')),
      body: AiChatScaffold.conversation(
        conversationController: chat,
        emptyState: const Center(child: Text('Ask for a table for two.')),
      ),
    ),
  );
}
