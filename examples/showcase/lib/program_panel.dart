import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart'
    show parseMessage;

import 'trips.dart';

/// The program of the latest answer in [chat], as it streams in.
class ProgramPanel extends StatelessWidget {
  const ProgramPanel({super.key, required this.chat});
  final ConversationChatController chat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) =>
        ProgramView(program: _latestProgram(), isStreaming: chat.isLoading),
  );

  String _latestProgram() {
    final messages = chat.conversationController.conversation.messages;
    for (final message in messages.reversed) {
      if (message.role != ConversationRole.assistant) continue;
      final text = parseMessage(answerText(message)).content.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }
}

/// Opens [builder]'s program from below, on a phone.
Future<void> showProgramSheet(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) =>
          FractionallySizedBox(heightFactor: 0.7, child: builder(context)),
    );

/// A program as text, which keeps its end in sight while it grows.
class ProgramView extends StatefulWidget {
  const ProgramView({
    super.key,
    required this.program,
    required this.isStreaming,
  });
  final String program;
  final bool isStreaming;

  @override
  State<ProgramView> createState() => _ProgramViewState();
}

class _ProgramViewState extends State<ProgramView> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(ProgramView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow the end, but leave a reader who scrolled up alone.
    final atEnd = !_scroll.hasClients || _scroll.position.extentAfter < 40;
    if (widget.isStreaming && atEnd) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final program = widget.program;
    // All of it scrolls: at 200% text the heading alone can fill the sheet.
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            headingLevel: 2,
            child: Text(
              'What the model wrote',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'A small program in OpenUI Lang. The app draws it with Flutter '
            'widgets while it arrives.',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 16),
          SelectableText(
            program.isEmpty ? 'Ask something to see it here.' : program,
            style: TextStyle(
              fontFamily: 'monospace',
              fontFamilyFallback: [
                'Menlo',
                'Courier New',
                // On the web, the app's own fonts for symbols.
                ...?theme.textTheme.bodySmall?.fontFamilyFallback,
              ],
              fontSize: 12,
              height: 1.6,
              color: program.isEmpty ? muted : null,
            ),
          ),
        ],
      ),
    );
  }
}
