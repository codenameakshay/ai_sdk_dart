import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ApprovalStatus;
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';

import 'announcement.dart';

/// The `add_to_calendar` call of an answer: the question, then what came of it.
///
/// The SDK's `ToolApprovalCard` names the tool and asks one question. This card
/// stays after the answer and tells what happened.
class CalendarCard extends StatelessWidget {
  const CalendarCard({
    super.key,
    required this.call,
    required this.isRunning,
    required this.onAnswer,
  });

  final OpenUiToolCall call;

  /// Whether the answer that the call belongs to still arrives.
  final bool isRunning;

  /// Receives whether the user approves. Null when that cannot reach the server
  /// of the trip.
  final ValueChanged<bool>? onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final events = [
      if (call.call.input case {'events': final List<Object?> list})
        for (final event in list)
          if (event case {
            'day': final String day,
            'time': final String time,
            'title': final String title,
          })
            (day: day, time: time, title: title),
    ];
    final status = call.approvalStatus;
    final (icon, title, note) = switch ((call.result?.output, status)) {
      (_, ApprovalStatus.rejected) => (
        Icons.event_busy_outlined,
        'Nothing was added',
        'You said no, so the sample calendar is unchanged.',
      ),
      (ToolResultOutputErrorText(text: final error), _) => (
        Icons.error_outline_rounded,
        'The events were not added',
        error,
      ),
      // The number is the tool's own answer, not the model's sentence.
      (ToolResultOutputJson(value: {'added': final int added}), _) => (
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
      _ when !isRunning => (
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
    final isQuestion = status == ApprovalStatus.pending;
    final answered = status != null && !isQuestion;
    final onAnswer = this.onAnswer;
    return Announcement(
      about: title,
      isNew: isRunning || isQuestion,
      builder: (isNews) => Semantics(
        container: true,
        explicitChildNodes: true,
        liveRegion: isNews,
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
                      onPressed: onAnswer == null
                          ? null
                          : () => onAnswer(false),
                      child: const Text('Deny'),
                    ),
                    FilledButton(
                      onPressed: onAnswer == null ? null : () => onAnswer(true),
                      child: const Text('Approve'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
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
