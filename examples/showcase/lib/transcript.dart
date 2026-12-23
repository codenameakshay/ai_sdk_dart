import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart' show RemoteProtocolException;
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart'
    show OpenUiScope, OpenUiServices;

import 'calendar_card.dart';
import 'demo.dart';
import 'home_page.dart' show answerWidth;
import 'live_test_page.dart';
import 'replay_client.dart';
import 'trips.dart';

/// The questions of a trip, each with its answer below it.
///
/// `ChatMessageList` follows the end of an answer. An answer here is a page
/// that starts with a map, so this list puts the new question at the top and
/// lets the page grow below it.
class Transcript extends StatefulWidget {
  const Transcript({super.key, required this.trips});
  final Trips trips;

  @override
  State<Transcript> createState() => _TranscriptState();
}

class _TranscriptState extends State<Transcript> {
  final _scroll = ScrollController();

  /// A key for each turn, by its first message, so that a page keeps its state
  /// when the next question arrives.
  final _turns = <String, GlobalKey>{};
  late String? _lastQuestion = _questionId();

  ConversationChatController get _chat => widget.trips.chat;
  List<ConversationMessage> get _messages =>
      _chat.conversationController.conversation.messages;

  String? _questionId() =>
      _messages.where((m) => m.role == ConversationRole.user).lastOrNull?.id;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_showNewQuestion);
    if (_lastQuestion != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToLastTurn(Duration.zero),
      );
    }
  }

  @override
  void dispose() {
    _chat.removeListener(_showNewQuestion);
    _scroll.dispose();
    super.dispose();
  }

  void _showNewQuestion() {
    final question = _questionId();
    if (question == _lastQuestion) return;
    _lastQuestion = question;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToLastTurn(
        mounted && MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
      ),
    );
  }

  void _scrollToLastTurn(Duration duration) {
    final turn = _turns[_lastQuestion]?.currentContext;
    if (turn == null) return;
    Scrollable.ensureVisible(
      turn,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _chat,
    builder: (context, _) {
      final turns = <List<ConversationMessage>>[];
      for (final message in _messages) {
        if (message.role == ConversationRole.user || turns.isEmpty) {
          turns.add([]);
        }
        turns.last.add(message);
      }
      if (turns.isEmpty) return EmptyTrip(trips: widget.trips);
      return LayoutBuilder(
        builder: (context, constraints) =>
            // A trip has a handful of answers, so all of them stay built. Each
            // keeps its map and scroll position.
            SingleChildScrollView(
              controller: _scroll,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: answerWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, turn) in turns.indexed)
                        ConstrainedBox(
                          key: _turns.putIfAbsent(turn.first.id, GlobalKey.new),
                          constraints: BoxConstraints(
                            // Room for the last question to reach the top.
                            minHeight: index == turns.length - 1
                                ? constraints.maxHeight
                                : 0,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                            child: _Turn(
                              trips: widget.trips,
                              messages: turn,
                              isLast: index == turns.length - 1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
      );
    },
  );
}

class _Turn extends StatelessWidget {
  const _Turn({
    required this.trips,
    required this.messages,
    required this.isLast,
  });

  final Trips trips;
  final List<ConversationMessage> messages;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final chat = trips.chat;
    final entries = {for (final entry in chat.chatMessages) entry.id: entry};
    final last = messages.last;
    final unanswered = last.role == ConversationRole.user;
    final stopped = last.status == ConversationMessageStatus.interrupted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final message in messages) ...[
          if (message.role == ConversationRole.assistant) ...[
            const SizedBox(height: 8),
            ..._calendarCards(message),
          ],
          if (answerText(message).isNotEmpty)
            if (entries[message.id] case final entry?)
              KeyedSubtree(
                key: ValueKey(message.id),
                child: _TilesAtRest(
                  isComplete:
                      message.status == ConversationMessageStatus.complete,
                  child: trips.answers.buildMessage(
                    context,
                    entry,
                    message.status == ConversationMessageStatus.streaming,
                  ),
                ),
              ),
          if (message.role == ConversationRole.assistant &&
              message.status == ConversationMessageStatus.complete)
            _Source(trip: trips.current, trips: trips, message: message),
        ],
        if (isLast)
          if (chat.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: TypingIndicator(label: 'Writing the page'),
            )
          else if (chat.error case final error?)
            _Problem(trips: trips, error: error, failed: last)
          else if ((unanswered || stopped) && trips.canAsk)
            _Stopped(
              // A saved question does not say why it has no answer.
              text: unanswered
                  ? 'This question has no answer.'
                  : 'You stopped this answer.',
              onRetry: chat.reload,
            ),
      ],
    );
  }

  /// SDK gap: `OpenUiChat` draws only the text of an answer, so its tool calls
  /// are drawn here.
  Iterable<Widget> _calendarCards(ConversationMessage message) sync* {
    for (final call in message.parts.whereType<ToolCallPart>()) {
      yield CalendarCard(
        key: ValueKey(call.callId),
        chat: trips.chat,
        isRunning: message.status == ConversationMessageStatus.streaming,
        canAnswer: trips.canAsk,
        call: call,
        approval: message.parts
            .whereType<ApprovalPart>()
            .where((part) => part.callId == call.callId)
            .firstOrNull,
        result: message.parts
            .whereType<ToolResultPart>()
            .where((part) => part.callId == call.callId)
            .firstOrNull,
      );
    }
  }
}

/// Keeps map tiles away from an answer until its map has come to rest.
///
/// SDK gap: the map starts with the whole world, moves for every new pin, and
/// flies to its place for almost a second once the answer is complete. It would
/// load tiles that nobody looks at, and the tile policy forbids that.
class _TilesAtRest extends StatefulWidget {
  const _TilesAtRest({required this.isComplete, required this.child});
  final bool isComplete;
  final Widget child;

  @override
  State<_TilesAtRest> createState() => _TilesAtRestState();
}

class _TilesAtRestState extends State<_TilesAtRest> {
  Timer? _landing;
  var _atRest = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_TilesAtRest oldWidget) {
    super.didUpdateWidget(oldWidget);
    _wait();
  }

  void _wait() {
    if (!widget.isComplete) return;
    _landing ??= Timer(const Duration(milliseconds: 1200), () {
      setState(() => _atRest = true);
    });
  }

  @override
  void dispose() {
    _landing?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OpenUiScope(
    services: _atRest
        ? OpenUiScope.servicesOf(context)
        : const OpenUiServices(),
    child: widget.child,
  );
}

/// Which model wrote an answer, and when.
class _Source extends StatelessWidget {
  const _Source({
    required this.trip,
    required this.trips,
    required this.message,
  });
  final Trip trip;
  final Trips trips;
  final ConversationMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = message.metadata['model'];
    final recording = trips.recordings.values
        .where((recording) => recording.modelId == model)
        .firstOrNull;
    final text = trip.isRecorded && recording != null
        ? 'Recorded from $model on '
              '${MaterialLocalizations.of(context).formatShortDate(recording.recordedOn)}, '
              '${_ordinal(message.metadata['attempts'])} try'
        : model == null
        ? null
        : 'Written by $model';
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _ordinal(Object? attempts) => switch (attempts) {
  2 => 'second',
  3 => 'third',
  final int n when n > 20 && n % 10 == 1 => '${n}st',
  final int n when n > 20 && n % 10 == 2 => '${n}nd',
  final int n when n > 20 && n % 10 == 3 => '${n}rd',
  final int n when n > 3 => '${n}th',
  _ => 'first',
};

class _Stopped extends StatelessWidget {
  const _Stopped({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Ask again')),
      ],
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({
    required this.trips,
    required this.error,
    required this.failed,
  });
  final Trips trips;
  final Object error;
  final ConversationMessage failed;

  @override
  Widget build(BuildContext context) {
    if (error case NoRecordedAnswer(:final failedAttempts)) {
      return _NotRecorded(trips: trips, failedAttempts: failedAttempts);
    }
    final reason = failed.metadata['error'];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ChatErrorView(
        error: error,
        message: reason is String
            ? reason
            : error is RemoteProtocolException &&
                  failed.role == ConversationRole.user
            ? 'The server refused the question. Check that it has a key for '
                  'this model, and that the app has its token.'
            : 'The answer did not arrive. Check that the server is running, '
                  'then try again.',
        onRetry: trips.canAsk ? trips.chat.reload : null,
      ),
    );
  }
}

/// Says that a question has no recorded answer, and offers those that have.
class _NotRecorded extends StatelessWidget {
  const _NotRecorded({required this.trips, required this.failedAttempts});
  final Trips trips;
  final int failedAttempts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chat = trips.chat;
    final questions = {
      ...nextQuestions(
        chat.conversationController.conversation,
      ).where(trips.hasRecordedAnswer),
      planPrompt,
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(
              failedAttempts > 0
                  ? 'There is no good answer to that. While recording, the '
                        'model was asked $failedAttempts times, and no answer '
                        'passed the checks. These questions have one:'
                  : 'There is no recorded answer to that. This demo has no '
                        'model behind it, only answers recorded earlier. These '
                        'questions have one:',
              style: theme.textTheme.bodyLarge,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final question in questions)
                  QuestionButton(
                    question,
                    onPressed: () => chat.sendText(question),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A question to tap. Not an [ActionChip]: a screen reader in the browser calls
/// that a checkbox.
class QuestionButton extends StatelessWidget {
  const QuestionButton(this.question, {super.key, required this.onPressed});
  final String question;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 40),
      ),
      onPressed: onPressed,
      child: Text(question),
    );
  }
}

/// What a new trip shows before the first question.
class EmptyTrip extends StatelessWidget {
  const EmptyTrip({super.key, required this.trips});
  final Trips trips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chat = trips.chat;
    final recorded = trips.current.isRecorded;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Ask for a weekend.\nGet a page you can use.',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.8,
                    height: 1.15,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'The answer is a map, a day plan and a form. They are Flutter '
                'widgets, and all of them work.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () => chat.sendText(planPrompt),
                    child: const Text(planPrompt),
                  ),
                  if (!recorded)
                    OutlinedButton(
                      onPressed: () => chat.sendText('Plan a weekend in Kyoto'),
                      child: const Text('Plan a weekend in Kyoto'),
                    ),
                ],
              ),
              if (recorded) ...[
                const SizedBox(height: 24),
                Text(
                  'The answers in this demo are recorded. Claude and Gemini gave '
                  'them earlier, and they arrive at the same speed as then. You '
                  'need no key and no server.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('More questions'),
                  subtitle: const Text(
                    '50 other questions, asked once each. Nothing was picked.',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LiveTestPage(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
