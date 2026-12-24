import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

void main() => runApp(const MyApp());

final chat = ConversationController(
  LocalConversationBackend(
    agent: agent,
    initial: Conversation(id: 'chat-1', messages: const []),
  ),
);

final model = MockLanguageModelV4(
  response: [
    mockText(r'''
root = Col([Title("Where to stay"), nights, chart, Button("Book the hotel")])
$nights = 2
nights = Slider($nights, 1, 7, 1, "Nights")
chart = Chart("bar", rows, "place", ["cost"], "currency", "EUR")
rows = [{place: "Hostel", cost: 30 * $nights}, {place: "Hotel", cost: 95 * $nights}]
'''),
  ],
);

final agent = ToolLoopAgent(
  model: model,
  instructions: intelligentUi.systemPrompt(chatPrompt), // teaches the language
  tools: {'bookTable': bookTable},
  maxSteps: 5,
);

final answers = OpenUiChat(
  controller: ConversationChatController(chat),
  send: chat.send,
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
        chatMessageBuilder: answers.buildMessage,
        emptyState: const Center(child: Text('Ask for a table for two.')),
      ),
    ),
  );
}
