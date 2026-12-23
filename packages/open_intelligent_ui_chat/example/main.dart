import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';

void main() => runApp(const ExampleApp());

/// A chat whose answers are widgets. The replies are written here, so it needs
/// no model or key. With a model, pass `agent:` to [OpenUiChat] instead of
/// `send:` and use `AiChatScaffold`.
class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final _controller = ChatController();
  late final _chat = OpenUiChat(controller: _controller, send: _send);

  /// Gets what the user types, and what the buttons in an answer send.
  Future<void> _send(String text) async {
    final picked = text.contains('tea') ? 'tea' : 'coffee';
    final reply = _controller.messages.isEmpty
        ? 'root = Card([Title("What would you like?"), Row([Button("Coffee", '
              '@ToAssistant("One coffee, please")), Button("Tea", '
              '@ToAssistant("One tea, please"), "outline")])])'
        : 'root = Card([Badge("Ordered", "success"), '
              'Text("Your $picked is on its way.")])';
    _controller
      ..append(ModelMessage(role: ModelMessageRole.user, content: text))
      ..append(ModelMessage(role: ModelMessageRole.assistant, content: reply));
  }

  @override
  void dispose() {
    _chat.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Open Intelligent UI chat')),
      body: Column(
        children: [
          Expanded(
            child: ChatMessageList(
              controller: _controller,
              chatMessageBuilder: _chat.buildMessage,
              emptyState: const Center(child: Text('Say hello to order.')),
            ),
          ),
          ChatComposer(onSend: _send, hintText: 'Message'),
        ],
      ),
    ),
  );
}
