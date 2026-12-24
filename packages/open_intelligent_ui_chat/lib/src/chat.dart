import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
// ignore: implementation_imports
import 'package:open_intelligent_ui_core/src/material_host.dart';

import 'answer_view.dart';
import 'tool_call.dart';

/// Renders Open Intelligent UI answers in an `ai_sdk_flutter_ui` chat.
///
/// Pass [buildMessage] as `chatMessageBuilder` to `AiChatScaffold` or
/// `ChatMessageList`. Answers are fed to one [OpenUiAnswers] by message id, so
/// streaming, saving and replay follow one path. A `@ToAssistant` click is sent
/// through [send], or through [agent] when [send] is null; the chat does not add
/// that turn to the transcript itself. Edits are written back into the answer's
/// `]]>openui:context`, so the model sees them on the next turn and a restored
/// transcript starts from them.
base class OpenUiChat {
  OpenUiChat({
    required this.controller,
    this.agent,
    this.send,
    OpenUiLibrary? library,
    OpenUiBuilderLookup? builders,
    this.tools = const [],
    this.onAction,
    this.fallbackServices = const OpenUiServices(),
    this.locale,
    this.records,
    this.policy = const ValidationPolicy(),
    this.toolCallBuilder,
  }) : library = intelligentUiFor(
         builders ?? openUiCoreBuilders,
         library: library,
       ),
       builders = builders ?? openUiCoreBuilders {
    if (agent == null && send == null) {
      throw ArgumentError('OpenUiChat needs an agent or a send function.');
    }
    _answers = OpenUiAnswers(
      library: this.library,
      tools: tools,
      locale: locale,
      records: records,
      policy: policy,
      onSave: _onSave,
    );
    _shown = _conversation;
    controller.addListener(_prune);
  }

  final ChatController controller;

  /// The agent that answers `@ToAssistant` turns when [send] is null.
  final ToolLoopAgent? agent;

  /// Sends the text of a `@ToAssistant` turn over any transport.
  final Future<void> Function(String text)? send;

  final OpenUiLibrary library;
  final OpenUiBuilderLookup builders;

  /// Tools for `Query` and `Mutation` statements.
  final List<OpenUiTool> tools;

  /// Library actions the view does not handle itself.
  final ValueChanged<ActionEvent>? onAction;

  /// Services for answers' views wherever the app's scope leaves them unset.
  final OpenUiServices fallbackServices;

  /// The locale of each answer's session.
  final String? locale;

  /// The records each answer's session binds, by message id.
  final List<BoundRecord> Function(String id)? records;

  /// The policy each answer's session runs under. Give it the one that the
  /// server validates with: a session also refuses an action that is not in
  /// `allowedActions` when it comes from a Query or saved state.
  final ValidationPolicy policy;

  /// Draws the tool calls of an answer above its page, also for an answer that
  /// has no text yet, such as one that waits for approval. Without it, a page
  /// shows without its calls.
  ///
  /// Answer an approval with [ChatController.addToolApprovalResponse]. An
  /// `AiChatScaffold` also shows a waiting approval below the list; hide that
  /// one with its `approvalBuilder`. Which controllers know which calls is
  /// described at [OpenUiToolCall].
  final OpenUiToolCallBuilder? toolCallBuilder;

  late final OpenUiAnswers _answers;
  final Map<String, ChatMessage> _committedEntries = {};
  (String, int)? _shown;
  String? _writing;
  bool _sendingAction = false;
  bool _disposed = false;

  /// A `chatMessageBuilder` for `AiChatScaffold` and `ChatMessageList`.
  Widget buildMessage(
    BuildContext context,
    ChatMessage message,
    bool isStreaming,
  ) {
    final content = message.message.content;
    final text = _answerText(message.message);
    if (toolCallBuilder case final builder?
        when message.message.role == ModelMessageRole.assistant) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Not by the call's id: some providers use one again in a later step.
          for (final (i, call) in toolCallsOf(controller, message).indexed)
            if (builder(context, message, call) case final child?)
              KeyedSubtree(key: ValueKey(('tool', i)), child: child),
          if (text == null)
            _withoutTools(message)
          else
            _buildAnswer(message.id, text, isStreaming),
        ],
      );
    }
    return switch (message.message.role) {
      ModelMessageRole.user when content != null => OpenUiUserMessage(
        text: content,
      ),
      ModelMessageRole.assistant when text != null => _buildAnswer(
        message.id,
        text,
        isStreaming,
      ),
      ModelMessageRole.user => ChatMessageBubble(message: message.message),
      _ => AssistantMessageView(message: message.message),
    };
  }

  Widget _buildAnswer(String id, String text, bool isStreaming) => _Answer(
    key: ValueKey(id),
    chat: this,
    id: id,
    raw: text,
    streaming: isStreaming,
  );

  /// What else [message] has, such as its reasoning.
  static Widget _withoutTools(ChatMessage message) => AssistantMessageView(
    message: ModelMessage.parts(
      role: ModelMessageRole.assistant,
      parts: [
        for (final part
            in message.message.parts ?? const <LanguageModelV4ContentPart>[])
          if (part is! LanguageModelV4ToolCallPart &&
              part is! LanguageModelV4ToolApprovalRequestPart)
            part,
      ],
    ),
  );

  /// The session for the answer with [id]: its state, and its mistakes in
  /// [OpenUiSession.errors].
  ///
  /// The last answer has one as soon as the controller has it. An older answer
  /// of a saved chat gets one when its row shows, and until then this is null.
  ///
  /// Debug builds print the mistakes of a new answer once.
  OpenUiSession? sessionOf(String id) => _answers.sessionOf(id);

  void dispose() {
    _disposed = true;
    controller.removeListener(_prune);
    _answers.dispose();
    _committedEntries.clear();
  }

  /// Feeds the current text of the answer [id] to its session. The committed
  /// entry it was built from is kept, so a later change to it counts as a
  /// replacement.
  OpenUiSession _update(String id, String raw, {required bool streaming}) {
    final entry = controller.chatMessages.where((m) => m.id == id).firstOrNull;
    if (entry != null) _committedEntries.putIfAbsent(id, () => entry);
    return _feed(id, raw, streaming: streaming);
  }

  OpenUiSession _feed(String id, String raw, {required bool streaming}) {
    final before = _answers.textOf(id);
    final wasStreaming = _answers.isStreaming(id);
    final session = _answers.update(id, raw, streaming: streaming);
    assert(() {
      // Once for an answer that has just arrived. Of a saved chat, only the last
      // answer counts: nobody waits for a report on the others.
      final isNew = before == null
          ? controller.chatMessages.lastOrNull?.id == id
          : wasStreaming ||
                parseMessage(before).content != parseMessage(raw).content;
      if (!streaming && isNew) _printMistakes(id, raw, session);
      return true;
    }());
    return session;
  }

  /// Tells a developer what is wrong with the page of the answer [id], which only
  /// lacks the parts that do not work.
  void _printMistakes(String id, String raw, OpenUiSession session) {
    final mistakes = [
      for (final error in session.errors)
        // An answer in prose is no page.
        if (error.code != OpenUiErrorCode.parseFailed) _describe(error),
      for (final name
          in library
              .parse(
                parseMessage(raw).content,
                bound: {
                  for (final record
                      in records?.call(id) ?? const <BoundRecord>[])
                    record.variable,
                },
              )
              .unresolved
              .toSet())
        '"$name" is not defined',
    ];
    if (mistakes.isEmpty) return;
    const shown = 5;
    debugPrint(
      [
        'open_intelligent_ui: the page of the answer "$id" has '
            '${mistakes.length == 1 ? 'a mistake' : '${mistakes.length} mistakes'}:',
        for (final mistake in mistakes.take(shown)) '- $mistake',
        if (mistakes.length > shown) '- ${mistakes.length - shown} more',
        'sessionOf(id)?.errors has them, except names that are not defined.',
      ].join('\n'),
    );
  }

  /// [error] in one line, without a value of the page or an answer of a tool.
  static String _describe(OpenUiError error) {
    final place = [?error.statementId, ?error.component].join(', ');
    final text =
        error.source == OpenUiErrorSource.parser &&
            error.code != OpenUiErrorCode.parseException
        ? error.message.replaceFirst(
            RegExp(r' but got (?:"|-?\d|true\b|false\b).*', dotAll: true),
            '',
          )
        : [error.code.wire, ?error.toolName].join(' ');
    final line = place.isEmpty ? text : '$text ($place)';
    return line.length <= 160 ? line : '${line.substring(0, 159)}…';
  }

  /// Writes an edited answer's text, with its state, into the committed
  /// transcript.
  void _onSave(String id, String text) {
    _writing = id;
    try {
      controller.updateMessage(
        id,
        ModelMessage(role: ModelMessageRole.assistant, content: text),
      );
    } finally {
      _writing = null;
      final saved = controller.chatMessages
          .where((m) => m.id == id)
          .firstOrNull;
      if (saved != null) _committedEntries[id] = saved;
    }
  }

  void _send(ActionEvent event) {
    if (_disposed || controller.isLoading || _sendingAction) return;
    _sendingAction = true;
    final sender = send;
    unawaited(() async {
      try {
        final text = buildActionUserMessage(event);
        if (sender != null) {
          await sender(text);
        } else {
          await controller.sendMessage(agent: agent!, text: text);
        }
      } finally {
        _sendingAction = false;
      }
    }());
  }

  /// The stored chat that [controller] shows: its id, and how often one was
  /// restored. An app can also restore through the backend, which only the id
  /// tells.
  (String, int)? get _conversation => switch (controller) {
    ConversationChatController(:final conversationController) => (
      conversationController.conversation.id,
      conversationController.restoreCount,
    ),
    _ => null,
  };

  /// Drops the sessions of answers that left the transcript (reload, clear),
  /// or were replaced by another text, so their Query timers stop. Feeds a
  /// committed answer its final text.
  void _prune() {
    if (_disposed) return;
    final conversation = _conversation;
    if (_shown != conversation) {
      // Another stored chat, whose messages can have the same ids.
      _shown = conversation;
      _committedEntries.clear();
      _answers.retain(const []);
    }
    final entries = {for (final m in controller.chatMessages) m.id: m};
    _committedEntries.removeWhere((id, _) => !entries.containsKey(id));
    for (final MapEntry(key: id, value: entry) in entries.entries) {
      final previous = _committedEntries[id];
      final replaced =
          previous != null &&
          _writing != id &&
          (controller is ConversationChatController
              ? _startsOver(previous, entry)
              : !identical(previous, entry));
      if (replaced) {
        _answers.remove(id);
        _committedEntries.remove(id);
        continue;
      }
      _committedEntries[id] = entry;
      if (_answers.isStreaming(id) &&
          entry.status != ConversationMessageStatus.streaming) {
        final raw = _answerText(entry.message);
        if (raw != null) _feed(id, raw, streaming: false);
      }
    }
    // An answer that came in one piece has no row yet, but an app that hears of
    // it can ask for its session.
    final last = entries.values.lastOrNull;
    if (last != null &&
        last.message.role == ModelMessageRole.assistant &&
        last.status != ConversationMessageStatus.streaming &&
        _answers.sessionOf(last.id) == null) {
      if (_answerText(last.message) case final raw? when raw.isNotEmpty) {
        _feed(last.id, raw, streaming: false);
      }
    }
    final streamingId = controller.isLoading
        ? controller.streamingMessageId
        : null;
    _answers.retain([
      ...entries.keys,
      if (streamingId != null && _answers.isStreaming(streamingId)) streamingId,
    ]);
  }
}

/// Whether [entry] is a new answer with the id of [previous], as after a retry.
/// An answer that goes on after an approval begins with the page it had. The
/// saved state does not count: an edit changes it, and a failed save takes the
/// edit back.
bool _startsOver(ChatMessage previous, ChatMessage entry) {
  const failed = ConversationMessageStatus.failed;
  if (previous.status == ConversationMessageStatus.streaming) return false;
  if (previous.status == failed && entry.status != failed) return true;
  final before = _answerText(previous.message) ?? '';
  final now = _answerText(entry.message) ?? '';
  return before != now &&
      !parseMessage(
        now,
      ).content.startsWith(parseMessage(before).content.trimRight());
}

/// The text of an answer: its content, or the text of its text parts, which is
/// how `ConversationChatController` stores assistant messages.
String? _answerText(ModelMessage message) {
  final content = message.content;
  if (content != null) return content;
  if (message.parts == null) return null;
  final text = message.text;
  return text.isEmpty ? null : text;
}

class _Answer extends StatefulWidget {
  const _Answer({
    super.key,
    required this.chat,
    required this.id,
    required this.raw,
    required this.streaming,
  });

  final OpenUiChat chat;
  final String id;
  final String raw;
  final bool streaming;

  @override
  State<_Answer> createState() => _AnswerState();
}

class _AnswerState extends State<_Answer> {
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _Answer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.chat._disposed) return;
    widget.chat._update(widget.id, widget.raw, streaming: widget.streaming);
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: OpenUiAnswerView(
        answers: chat._answers,
        id: widget.id,
        builders: chat.builders,
        onToAssistant: chat._send,
        onAction: chat.onAction,
        fallbackServices: chat.fallbackServices,
      ),
    );
  }
}

/// A user turn. A `@ToAssistant` turn shows its message and, folded, the
/// form values that went with it, like react-ui's `GenUIUserMessage`.
class OpenUiUserMessage extends StatefulWidget {
  const OpenUiUserMessage({super.key, required this.text});

  /// The stored message, with or without `]]>openui:` markers.
  final String text;

  @override
  State<OpenUiUserMessage> createState() => _OpenUiUserMessageState();
}

class _OpenUiUserMessageState extends State<OpenUiUserMessage> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final message = parseMessage(widget.text);
    final fields = formFields(message.context);
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final theme = OpenUiTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (fields.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxWidth: 320),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(theme.radii.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(theme.radii.lg),
                  onTap: () => setState(() => _open = !_open),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            OpenUiLocalizations.of(
                              context,
                            ).formData(fields.length),
                            style: small,
                          ),
                        ),
                        Icon(
                          _open ? Icons.expand_less : Icons.expand_more,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_open)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (label, value) in fields)
                          Text('$label: $value', style: small),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (message.content.isNotEmpty)
          ChatMessageBubble(
            message: ModelMessage(
              role: ModelMessageRole.user,
              content: message.content,
            ),
          ),
      ],
    );
  }
}

/// The filled form fields in a user turn's context, as react-ui's
/// `GenUIUserMessage` lists them: the first object in the context, flat
/// `{name: {value}}` or nested by form name. Controls that are bound to state,
/// as `Input($city)` is, send `{$city: "Rome"}` instead.
@visibleForTesting
List<(String, String)> formFields(Object? context) {
  final state = switch (context) {
    final List<Object?> list =>
      list.whereType<Map<String, Object?>>().firstOrNull ?? const {},
    final Map<String, Object?> map => map,
    _ => const <String, Object?>{},
  };
  bool isField(Object? v) => v is Map && v.containsKey('value');
  final bound = [
    for (final MapEntry(:key, :value) in state.entries)
      if (key.startsWith(r'$') && _isPlain(value))
        if (jsString(value) case final text when text.isNotEmpty)
          (key.substring(1), text),
  ];
  final nested = state.values.any(
    (v) => v is Map && !isField(v) && v.values.any(isField),
  );
  final groups = nested
      ? state.values.whereType<Map<Object?, Object?>>()
      : [state];
  final fields = [
    for (final group in groups)
      for (final MapEntry(:key, :value) in group.entries)
        if (isField(value) && _shown((value as Map)['value']))
          ('$key', jsString(value['value'])),
  ];
  return fields.isEmpty ? bound : fields;
}

/// Whether [value] is what a control stores, and not data of the page.
bool _isPlain(Object? value) =>
    value is String ||
    value is num ||
    value is bool ||
    value is List && value.every((item) => item is! List && _isPlain(item));

bool _shown(Object? v) => v != null && v != '';
