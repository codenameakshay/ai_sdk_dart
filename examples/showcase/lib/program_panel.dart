import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart'
    show parseMessage;

import 'trips.dart';

/// The program of the latest answer, as it streams in.
class ProgramPanel extends StatefulWidget {
  const ProgramPanel({super.key, required this.chat});
  final ConversationChatController chat;

  @override
  State<ProgramPanel> createState() => _ProgramPanelState();
}

class _ProgramPanelState extends State<ProgramPanel> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _followEnd(_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ListenableBuilder(
      listenable: widget.chat,
      builder: (context, _) {
        // Follow the end, but leave a reader who scrolled up alone.
        final atEnd = !_scroll.hasClients || _scroll.position.extentAfter < 40;
        if (widget.chat.isLoading && atEnd) {
          WidgetsBinding.instance.addPostFrameCallback(_followEnd);
        }
        final program = _latestProgram();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    'What the model wrote',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'A small program in OpenUI Lang. The app draws it with '
                    'Flutter widgets while it arrives.',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
                child: SelectableText(
                  program.isEmpty ? 'Ask something to see it here.' : program,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontFamilyFallback: const ['Menlo', 'Courier New'],
                    fontSize: 12,
                    height: 1.6,
                    color: program.isEmpty ? muted : null,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _latestProgram() {
    final messages = widget.chat.conversationController.conversation.messages;
    for (final message in messages.reversed) {
      if (message.role != ConversationRole.assistant) continue;
      final text = parseMessage(answerText(message)).content.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }
}
