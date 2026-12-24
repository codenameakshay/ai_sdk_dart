import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MaterialApp(home: ChatsPage()));

/// The chats as JSON, by id. Keep them in a file, a database or on your server:
/// this map is empty again after a restart.
final saved = <String, String>{};

final agent = ToolLoopAgent(
  model: MockLanguageModelV4(response: [mockText('Hello from a mock.')]),
);

ConversationController open(String id) {
  final json = saved[id];
  final chat = ConversationController(
    LocalConversationBackend(
      agent: agent,
      initial: json == null
          ? Conversation(id: id, messages: const [])
          : ConversationCodec.decode(jsonDecode(json) as Map<String, dynamic>),
    ),
  );
  chat.changes.listen((_) {
    final json = ConversationCodec.encode(chat.conversation);
    for (final message in json['messages'] as List) {
      // The app can be closed before the rest arrives. So save it as stopped.
      if (message['status'] == 'streaming') message['status'] = 'interrupted';
    }
    saved[id] = jsonEncode(json);
  });
  return chat;
}

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  late var _chat = open(saved.keys.lastOrNull ?? 'chat-1');

  Future<void> _show(String id) async {
    Navigator.pop(context);
    await _chat.interrupt(); // an answer that still arrives is saved as stopped
    if (mounted) setState(() => _chat = open(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_chat.conversation.id)),
    drawer: Drawer(
      child: ListView(
        children: [
          for (final id in saved.keys)
            ListTile(title: Text(id), onTap: () => _show(id)),
          ListTile(
            title: const Text('New chat'),
            onTap: () => _show('chat-${saved.length + 1}'),
          ),
        ],
      ),
    ),
    body: AiChatScaffold.conversation(
      key: ObjectKey(_chat), // a new chat gets a new screen
      conversationController: _chat,
    ),
  );
}
