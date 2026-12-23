import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/lucide.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_maps/open_intelligent_ui_maps.dart';

import 'calendar_card.dart';
import 'demo.dart';
import 'replay_client.dart';
import 'trip_store.dart';

/// Where the app gets its answers when it is not playing recorded ones.
typedef TripServer = ({Uri url, String token});

/// Draws the widgets of a page, the map included.
final pageBuilders = composeBuilders([mapBuilders]);

/// What the widgets of a page may use where the app sets nothing.
const pageServices = OpenUiServices(icons: lucideIconResolver);

/// A saved trip: its chat, and what the list shows about it.
class Trip {
  Trip({
    required this.id,
    required this.model,
    required this.isRecorded,
    required this.updatedAt,
    required this.conversation,
  });

  factory Trip.fromJson(Map<String, dynamic> json) => Trip(
    id: json['id'] as String,
    model: TripModel.values.byName(json['model'] as String),
    isRecorded: json['recorded'] as bool,
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    conversation: ConversationCodec.decode(
      (json['conversation'] as Map).cast(),
    ),
  );

  final String id;
  TripModel model;

  /// Whether its answers come from the recording. That cannot change later: the
  /// server refuses tool calls that it has not signed itself.
  final bool isRecorded;
  DateTime updatedAt;
  Conversation conversation;

  Map<String, dynamic> toJson() => {
    'id': id,
    'model': model.name,
    'recorded': isRecorded,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'conversation': ConversationCodec.encode(conversation),
  };

  /// The title of its latest plan, else its first question.
  String get title {
    for (final message in conversation.messages.reversed) {
      if (message.role != ConversationRole.assistant) continue;
      final program = answerText(message);
      if (!program.contains('Map(')) continue;
      if (_firstTitle.firstMatch(program)?[1] case final title?) {
        return title.replaceAll(r'\"', '"');
      }
    }
    final question = conversation.messages.firstOrNull;
    return question == null
        ? 'New trip'
        : parseMessage(answerText(question)).content;
  }

  static final _firstTitle = RegExp(r'Title\("((?:[^"\\]|\\.)+)"');
}

/// All text of a message.
String answerText(ConversationMessage message) => [
  for (final part in message.parts)
    if (part is TextPart) part.text,
].join();

/// The trips of the app, and the one on the screen.
class Trips extends ChangeNotifier {
  Trips({
    required this.storage,
    required this.recordings,
    this.server,
    this.replaySpeed = 1,
    this.httpClient,
  }) {
    _open(_newTrip());
  }

  final TripStorage storage;
  final Map<TripModel, Recording> recordings;

  /// Null plays the recorded answers.
  final TripServer? server;
  final double replaySpeed;

  /// The client for [server]; tests pass their own.
  final http.Client? httpClient;

  /// The saved trips, the latest first.
  List<Trip> get saved =>
      _saved.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  final _saved = <String, Trip>{};

  late Trip _current;
  Trip get current => _current;

  late ConversationChatController _chat;
  ConversationChatController get chat => _chat;

  /// Draws the answers of [chat].
  late OpenUiChat _answers;
  OpenUiChat get answers => _answers;

  /// Whether the user chose dark mode. Null follows the system.
  bool? get isDark => _isDark;
  bool? _isDark;

  /// Set while the storage does not have the latest trips.
  Object? storageError;

  Timer? _saveTimer;
  String? _lastSaved;
  var _model = TripModel.claude;

  /// Whether the recording answers [question] as the next one of the open trip.
  bool hasRecordedAnswer(String question) {
    Map<String, dynamic> message(String role, String text) => {
      'role': role,
      'parts': [
        {'type': 'text', 'text': text},
      ],
    };
    final key = recordingKey([
      for (final old in _chat.conversationController.conversation.messages)
        // A stopped answer can be empty, and then the client never sees it.
        if (old.parts.isNotEmpty) message(old.role.name, answerText(old)),
      message('user', question),
    ]);
    return recordings[_current.model]!.eventsOf(key) != null;
  }

  /// Whether the open trip can get more answers.
  bool get canAsk => _current.isRecorded || server != null;

  Future<void> loadSaved() async {
    var texts = const <String>[];
    try {
      texts = await storage.readAll();
      _isDark = switch (await storage.readTheme()) {
        'dark' => true,
        'light' => false,
        _ => null,
      };
    } catch (error) {
      // The browser can block storage. The app has to start all the same.
      storageError = error;
    }
    for (final text in texts) {
      try {
        final trip = Trip.fromJson(jsonDecode(text) as Map<String, dynamic>);
        _saved.putIfAbsent(trip.id, () => trip);
      } catch (_) {
        // A damaged file must not take the other trips with it.
      }
    }
    // Go on where the user left off, also after a reload in the browser.
    if (saved.firstOrNull case final latest?) _open(latest);
    notifyListeners();
  }

  void startNew() {
    if (_chat.chatMessages.isEmpty) return;
    _open(_newTrip());
    notifyListeners();
  }

  void open(Trip trip) {
    if (trip.id == _current.id) return;
    _open(_saved[trip.id] ?? trip);
    notifyListeners();
  }

  /// Uses [model] from the next question on.
  ///
  /// A server can change models in the middle of a trip. A recorded plan
  /// belongs to one model, so there the change starts a new trip.
  void useModel(TripModel model) {
    if (model == _current.model) return;
    _model = model;
    if (_current.isRecorded && _chat.chatMessages.isNotEmpty) {
      _open(_newTrip());
    } else {
      _current.model = model;
    }
    notifyListeners();
  }

  Future<void> delete(Trip trip) async {
    _saved.remove(trip.id);
    if (trip.id == _current.id) {
      // What Undo brings back has to include the latest answer.
      unawaited(_chat.conversationController.interrupt());
      trip.conversation = _chat.conversationController.backend.conversation;
      _open(_newTrip(), saveOld: false);
    }
    notifyListeners();
    await _store(trip.id);
  }

  /// Puts a deleted trip back.
  Future<void> undoDelete(Trip trip) async {
    _saved[trip.id] = trip;
    notifyListeners();
    await _store(trip.id);
  }

  Future<void> useDarkMode(bool isDark) {
    _isDark = isDark;
    return _store(_theme);
  }

  /// Saves the open trip if it has changed, and what is not saved yet.
  ///
  /// It ends when the storage has everything, or has refused it.
  Future<void> save() async {
    _saveTimer?.cancel();
    final conversation = _withAnswerStopped(
      _chat.conversationController.backend.conversation,
    );
    final encoded = _encoded(conversation);
    if (conversation.messages.isNotEmpty && encoded != _lastSaved) {
      _lastSaved = encoded;
      final trip = _current
        ..conversation = conversation
        ..updatedAt = DateTime.now();
      _saved[trip.id] = trip;
      _unsaved.add(trip.id);
      notifyListeners();
    }
    await _storeUnsaved();
  }

  /// An answer that is still arriving counts as stopped in a saved trip: the app
  /// may be closed before the rest is there, and then it can be asked for again.
  static Conversation _withAnswerStopped(Conversation conversation) =>
      Conversation(
        id: conversation.id,
        metadata: conversation.metadata,
        extra: conversation.extra,
        messages: [
          for (final message in conversation.messages)
            if (message.status != ConversationMessageStatus.streaming)
              message
            else
              ConversationMessage(
                id: message.id,
                role: message.role,
                status: ConversationMessageStatus.interrupted,
                parts: message.parts,
                metadata: message.metadata,
                extra: message.extra,
              ),
        ],
      );

  /// What the storage does not have yet: ids of trips, and [_theme].
  final _unsaved = <String>{};
  static const _theme = 'theme';

  Future<void> _store(String id) {
    _unsaved.add(id);
    return _storeUnsaved();
  }

  /// Brings the storage up to date, also with what failed before.
  ///
  /// It makes one change after the other and writes the latest state, so a slow
  /// write cannot bring back an older trip or a deleted one.
  Future<void> _storeUnsaved() {
    return _lastChange = _lastChange.then((_) async {
      if (_unsaved.isEmpty) return;
      Object? failure;
      for (final id in [..._unsaved]) {
        _unsaved.remove(id);
        try {
          await switch (_saved[id]) {
            _ when id == _theme => storage.writeTheme(
              _isDark! ? 'dark' : 'light',
            ),
            null => storage.delete(id),
            final trip => storage.write(id, jsonEncode(trip.toJson())),
          };
        } catch (error) {
          // The disk or the browser's storage can be full.
          failure = error;
          _unsaved.add(id);
        }
      }
      if (failure == storageError || _isDisposed) return;
      storageError = failure;
      notifyListeners();
    });
  }

  Future<void> _lastChange = Future.value();
  var _isDisposed = false;

  static String _encoded(Conversation conversation) =>
      jsonEncode(ConversationCodec.encode(conversation));

  Trip _newTrip() {
    final now = DateTime.now();
    final id = 'trip-${now.microsecondsSinceEpoch.toRadixString(36)}';
    return Trip(
      id: id,
      model: _model,
      isRecorded: server == null,
      updatedAt: now,
      conversation: Conversation(id: id, messages: const []),
    );
  }

  var _hasOpenTrip = false;

  void _open(Trip trip, {bool saveOld = true}) {
    if (_hasOpenTrip) {
      // Leaving a trip stops its answer. The stop takes effect at once.
      unawaited(_chat.conversationController.interrupt());
      if (saveOld) unawaited(save());
      _close();
    }
    _hasOpenTrip = true;
    _current = trip;
    _model = trip.model;
    _lastSaved = _encoded(trip.conversation);
    _chat = ConversationChatController(
      ConversationController(
        RemoteConversationBackend(
          initial: trip.conversation,
          transport: _transportFor(trip),
        ),
      ),
    )..addListener(_onChatChange);
    _answers = OpenUiChat(
      controller: _chat,
      send: _sendFromPage,
      builders: pageBuilders,
      fallbackServices: pageServices,
      toolCallBuilder: _calendarCard,
    );
  }

  Widget _calendarCard(
    BuildContext context,
    ChatMessage message,
    OpenUiToolCall call,
  ) => CalendarCard(
    call: call,
    isRunning: _chat.conversationController.conversation.messages.any(
      (other) =>
          other.id == message.id &&
          other.status == ConversationMessageStatus.streaming,
    ),
    onAnswer: canAsk
        ? (approved) => _chat.addToolApprovalResponse(
            approvalId: call.approvalId!,
            approved: approved,
          )
        : null,
  );

  /// Sends what a form or button on a page asks for. An older page is still there
  /// while a calendar question waits, or without the server of the trip.
  Future<void> _sendFromPage(String text) async {
    if (canAsk && _chat.status != ChatStatus.awaitingApproval) {
      await _chat.sendText(text);
    }
  }

  /// Asks the last question again.
  Future<void> askAgain() async {
    // A second tap must not ask twice.
    if (_chat.isLoading) return;
    final controller = _chat.conversationController;
    if (controller.retryInfo.isAvailable) return _chat.reload();
    // After a stopped calendar question a retry is not allowed, because its tool
    // may have run. Here it runs only after a new approval.
    final question = controller.conversation.messages.lastWhere(
      (message) => message.role == ConversationRole.user,
    );
    await _chat.sendText(answerText(question));
  }

  RemoteConversationTransport _transportFor(Trip trip) {
    final server = this.server;
    // The model travels in a header: the server has a handler for each model,
    // and picks it before it reads the body.
    Map<String, String> headers() => {
      modelHeader: trip.model.name,
      if (!trip.isRecorded && server != null)
        'authorization': 'Bearer ${server.token}',
    };
    return RemoteConversationTransport(
      endpoint: trip.isRecorded || server == null
          ? Uri.parse('recorded:/chat')
          : server.url,
      client: trip.isRecorded
          ? ReplayClient(recordings, speed: replaySpeed)
          : httpClient,
      authHeaders: headers,
    );
  }

  void _onChatChange() {
    // Also while an answer arrives: an earlier timer would save half of it.
    _saveTimer?.cancel();
    if (_chat.isLoading) return;
    // Dragging a slider changes the chat many times a second.
    _saveTimer = Timer(const Duration(milliseconds: 300), save);
  }

  void _close() {
    _saveTimer?.cancel();
    _answers.dispose();
    _chat
      ..removeListener(_onChatChange)
      ..dispose();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _close();
    super.dispose();
  }
}
