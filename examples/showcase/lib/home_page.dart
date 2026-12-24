import 'dart:math' as math;

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ConversationRole;
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'announcement.dart';
import 'demo.dart';
import 'named_icon.dart';
import 'program_panel.dart';
import 'transcript.dart';
import 'trip_rail.dart';
import 'trips.dart';

/// From this width on, the trips stay on the screen beside the answer.
const _wide = 1000.0;

/// The widest that an answer gets. A model designs its page as one column, and a
/// wider one stretches maps and cards that are mostly empty.
const answerWidth = 760.0;

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.trips, required this.onToggleTheme});

  final Trips trips;
  final ValueChanged<bool> onToggleTheme;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffold = GlobalKey<ScaffoldState>();
  var _showProgram = false;

  Trips get _trips => widget.trips;

  @override
  void initState() {
    super.initState();
    // Not a shortcut in the tree: that one works only while something below it
    // has the focus, and the button that was just pressed may be gone.
    HardwareKeyboard.instance.addHandler(_stopOnEscape);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_stopOnEscape);
    super.dispose();
  }

  bool _stopOnEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_trips.chat.isLoading ||
        // Escape is for the drawer while it is open. One that was open when the
        // window became wide still counts as open.
        (_scaffold.currentState!.hasDrawer &&
            _scaffold.currentState!.isDrawerOpen) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    _trips.chat.stop();
    return true;
  }

  void _toggleProgram({required bool wide}) {
    if (wide) return setState(() => _showProgram = !_showProgram);
    showProgramSheet(
      context,
      (_) => ListenableBuilder(
        listenable: _trips,
        builder: (_, _) => ProgramPanel(chat: _trips.chat),
      ),
    );
  }

  void _delete(Trip trip) {
    _trips.delete(trip);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted “${trip.title}”'),
          // It covers the question field, so it must not stay.
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _trips.undoDelete(trip),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _trips,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= _wide;
      // A phone on its side with the keyboard open.
      final isShort =
          MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom <
          320;
      Widget rail({VoidCallback? onDone}) => TripRail(
        trips: _trips,
        onDelete: _delete,
        onToggleTheme: widget.onToggleTheme,
        onDone: onDone,
      );
      final page = _TripPage(
        // A new trip starts with a fresh scroll position and question field.
        key: ValueKey(_trips.current.id),
        trips: _trips,
        isShort: isShort,
      );
      return Scaffold(
        key: _scaffold,
        drawer: wide
            ? null
            : Drawer(
                child: Builder(
                  builder: (context) =>
                      rail(onDone: Scaffold.of(context).closeDrawer),
                ),
              ),
        appBar: isShort
            ? null
            : AppBar(
                automaticallyImplyLeading: !wide,
                toolbarHeight: math.max(
                  kToolbarHeight,
                  46 * MediaQuery.textScalerOf(context).scale(14) / 14,
                ),
                titleSpacing: wide ? 24 : 0,
                title: Semantics(
                  headingLevel: 1,
                  child: _Header(trips: _trips),
                ),
                actions: [
                  IconButton(
                    tooltip: 'What the model wrote',
                    isSelected: wide ? _showProgram : null,
                    icon: namedIcon(Icons.code_rounded, 'What the model wrote'),
                    onPressed: () => _toggleProgram(wide: wide),
                  ),
                  if (!wide)
                    IconButton(
                      tooltip: 'New trip',
                      icon: namedIcon(Icons.add_rounded, 'New trip'),
                      onPressed: _trips.startNew,
                    ),
                  SizedBox(width: wide ? 16 : 4),
                ],
              ),
        // The sides of a phone on its side can have a camera in them.
        body: SafeArea(
          top: isShort,
          bottom: false,
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: page),
                    if (_showProgram) ...[
                      const VerticalDivider(),
                      SizedBox(
                        width: 380,
                        child: ProgramPanel(chat: _trips.chat),
                      ),
                    ],
                  ],
                )
              : page,
        ),
      ).withRail(wide ? rail() : null);
    },
  );
}

extension on Widget {
  /// Puts [rail] beside the whole page, its app bar included.
  Widget withRail(Widget? rail) => rail == null
      ? this
      : Material(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 272, child: rail),
              const VerticalDivider(),
              Expanded(child: this),
            ],
          ),
        );
}

/// The name of the trip, and where its answers come from.
class _Header extends StatelessWidget {
  const _Header({required this.trips});
  final Trips trips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trip = trips.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          trip.conversation.messages.isEmpty ? 'New trip' : trip.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          trip.isRecorded
              ? '${trip.model.label}, recorded answers'
              : '${trip.model.label}, live answers',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _TripPage extends StatelessWidget {
  const _TripPage({super.key, required this.trips, required this.isShort});
  final Trips trips;

  /// Whether there is room for little more than the question field.
  final bool isShort;

  @override
  Widget build(BuildContext context) {
    final chat = trips.chat;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(child: Transcript(trips: trips)),
          // Where the page ends and the questions begin.
          ListenableBuilder(
            listenable: chat,
            builder: (_, _) => chat.chatMessages.isEmpty
                ? const SizedBox.shrink()
                : const Divider(),
          ),
          // Large text or a keyboard in landscape can leave less room than
          // this needs. Then it scrolls, with the question field in sight.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(0, constraints.maxHeight - 1),
            ),
            child: SingleChildScrollView(
              reverse: true,
              child: ListenableBuilder(
                listenable: chat,
                builder: (context, _) => _ask(chat),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _ask(ConversationChatController chat) {
    final asking = chat.status == ChatStatus.awaitingApproval;
    final last = chat.conversationController.conversation.messages.lastOrNull;
    final isPage =
        chat.status == ChatStatus.ready &&
        last?.role == ConversationRole.assistant &&
        last?.status == ConversationMessageStatus.complete;
    return PageComplete(
      page: isPage ? last?.id : null,
      child: _questions(chat, asking: asking),
    );
  }

  Widget _questions(ConversationChatController chat, {required bool asking}) {
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: answerWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (trips.storageError != null)
              const _Notice(
                'Saving does not work right now. What you change is lost when '
                'you close the app.',
              ),
            if (!trips.canAsk)
              const _Notice(
                'This trip was planned with a server. Start the app with that '
                'server to go on with it.',
              )
            else if (!isShort)
              _NextQuestions(chat: chat),
            ChatComposer(
              isLoading: chat.isLoading,
              enabled: trips.canAsk && !asking,
              hintText: asking
                  ? 'Approve or deny first'
                  : 'Ask about your weekend',
              onStop: chat.stop,
              onSend: chat.sendText,
            ),
          ],
        ),
      ),
    );
  }
}

/// The questions that make sense for the plan on the page.
class _NextQuestions extends StatelessWidget {
  const _NextQuestions({required this.chat});
  final ConversationChatController chat;

  @override
  Widget build(BuildContext context) {
    final questions = chat.status == ChatStatus.ready
        ? nextQuestions(chat.conversationController.conversation)
        : const <String>[];
    if (questions.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Row(
        spacing: 8,
        children: [
          for (final question in questions)
            QuestionButton(question, onPressed: () => chat.sendText(question)),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
