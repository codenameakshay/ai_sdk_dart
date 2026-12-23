import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

/// The `add_to_calendar` call of an answer: the question, then what came of it.
///
/// The SDK's `ToolApprovalCard` shows the input of a call as JSON. A person who
/// has to say yes or no should read the events instead.
class CalendarCard extends StatelessWidget {
  const CalendarCard({
    super.key,
    required this.call,
    required this.chat,
    required this.isRunning,
    this.canAnswer = true,
    this.approval,
    this.result,
  });

  final ToolCallPart call;
  final ApprovalPart? approval;
  final ToolResultPart? result;
  final ConversationChatController chat;

  /// Whether the answer that the call belongs to still arrives.
  final bool isRunning;

  /// Whether an approval can reach the server of the trip.
  final bool canAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final events = [
      for (final event in (call.arguments['events'] as List?) ?? const [])
        if (event case {
          'day': final String day,
          'time': final String time,
          'title': final String title,
        })
          (day: day, time: time, title: title),
    ];
    final (icon, title, note) = switch ((result, approval?.status)) {
      (_, ApprovalStatus.rejected) => (
        Icons.event_busy_outlined,
        'Nothing was added',
        'You said no, so the sample calendar is unchanged.',
      ),
      (ToolResultPart(isError: true), _) => (
        Icons.error_outline_rounded,
        'The events were not added',
        '${result!.output}',
      ),
      // The number is the tool's own answer, not the model's sentence.
      (ToolResultPart(output: {'added': final int added}), _) => (
        Icons.event_available_outlined,
        added == 1 ? '1 event added' : '$added events added',
        'This is a sample calendar. Your own is not touched.',
      ),
      (_, ApprovalStatus.pending) => (
        Icons.event_outlined,
        events.length == 1
            ? 'Add 1 event to the sample calendar?'
            : 'Add ${events.length} events to the sample calendar?',
        'Nothing happens until you approve.',
      ),
      (_, final status) when !isRunning => (
        Icons.error_outline_rounded,
        'The answer did not finish',
        status == null
            ? 'Nothing was added.'
            : 'It is not known whether the events were added.',
      ),
      (_, ApprovalStatus.approved) => (
        Icons.event_outlined,
        'Adding the events',
        null,
      ),
      _ => (Icons.event_outlined, 'Preparing the events', null),
    };
    final isQuestion = approval?.status == ApprovalStatus.pending;
    final answered = approval != null && !isQuestion;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: true,
      label: title,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(
            color: isQuestion ? scheme.primary : scheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Icon(icon, color: scheme.primary),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      ExcludeSemantics(
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (note != null)
                        Text(
                          note,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (events.isNotEmpty && !answered) ...[
              const SizedBox(height: 12),
              for (final (index, event) in events.indexed) ...[
                if (index == 0 || events[index - 1].day != event.day)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 2),
                    child: Text(
                      event.day,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                _EventRow(time: event.time, title: event.title),
              ],
            ],
            if (isQuestion) ...[
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: canAnswer
                        ? () => _answer(approved: false)
                        : null,
                    child: const Text('Deny'),
                  ),
                  FilledButton(
                    onPressed: canAnswer ? () => _answer(approved: true) : null,
                    child: const Text('Approve'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _answer({required bool approved}) => chat.addToolApprovalResponse(
    approvalId: approval!.approvalId ?? approval!.id,
    approved: approved,
  );
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.time, required this.title});
  final String time;
  final String title;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final muted = style?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // Wide enough for the text at its own size: Android enlarges big sizes less
    // than small ones.
    final timeWidth = 52 * MediaQuery.textScalerOf(context).scale(14) / 14;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: timeWidth,
              child: Text(time, style: muted),
            ),
            Expanded(child: Text(title, style: style)),
          ],
        ),
      ),
    );
  }
}
