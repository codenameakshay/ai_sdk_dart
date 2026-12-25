import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';

import 'chat_types.dart';
import 'guarded_tools.dart';
import 'part_signer.dart';
import 'ui_message_decoder.dart';
import 'ui_message_encoder.dart';

/// Answers chat requests from `ai_sdk_remote` and from the JavaScript `ai`
/// package with a streamed model run.
///
/// ```dart
/// final chat = ChatHandler(
///   secret: Platform.environment['CHAT_SECRET']!,
///   authenticate: (request) => userIdFor(request.headers['authorization']),
///   tools: (userId) => fileTools(userId),
///   run: (turn) => streamText(
///     model: model,
///     messages: turn.messages,
///     tools: turn.tools,
///     maxSteps: 5,
///     abortSignal: turn.abortSignal,
///   ),
/// );
/// ```
///
/// The client holds the conversation, so its history is untrusted. The handler
/// signs each tool call, tool result and approval request, and refuses a
/// request that changes or invents one. It needs no storage for that. Assistant
/// *text* is not protected: treat it like user input.
class ChatHandler {
  /// Creates a handler.
  ///
  /// Throws an [ArgumentError] when [secret] has fewer than 32 characters.
  ChatHandler({
    required this.secret,
    required this.authenticate,
    required this.run,
    this.tools,
    this.claimApproval,
    this.errorText,
    this.onError,
    this.messageMetadata,
    this.allowFileUrl,
    this.previousSecrets = const [],
    this.approvalLifetime = const Duration(hours: 24),
    this.maxBodyBytes = 4 * 1024 * 1024,
    this.maxMessages = 200,
    this.maxBufferedBytes = 4 * 1024 * 1024,
    this.bodyTimeout = const Duration(seconds: 30),
    this.keepAlive = const Duration(seconds: 15),
  }) {
    if ([secret, ...previousSecrets].any((value) => value.length < 32)) {
      throw ArgumentError('A secret needs at least 32 random characters.');
    }
  }

  /// Signs what the server sends. Use at least 32 random characters, keep it on
  /// the server, and give every instance the same one.
  final String secret;

  /// Older secrets that still verify. Without the old secret, a chat with tool
  /// calls that it signed is refused.
  final List<String> previousSecrets;

  /// Returns the id of the user who sent the request, or null to answer 401.
  ///
  /// It runs before the body is read and before any other callback. Signed
  /// parts belong to this id, so it has to stay the same for a user. Throw a
  /// [ChatException] for another status, such as 403 or 429.
  final FutureOr<String?> Function(ChatRequest request) authenticate;

  /// Starts the model run. Return the result right away: the run is live, and
  /// events that nobody hears are lost.
  ///
  /// Pass on `turn.messages`, `turn.tools` and `turn.abortSignal`. A run that
  /// ignores the signal fails, because nothing could stop it once the client
  /// has left.
  final FutureOr<StreamTextResult<Object?>> Function(ChatTurn turn) run;

  /// Returns the tools of one user. They arrive in [run] as `turn.tools`.
  ///
  /// An approved call runs before [run], so it does not see the
  /// `runtimeContext` or the timeouts that you give `streamText`. Bind what a
  /// tool needs here instead.
  final FutureOr<ToolSet> Function(String userId)? tools;

  /// Marks an approval id as used, and returns false when it already was.
  ///
  /// Do both in one atomic step, such as an insert into a table with a unique
  /// key. You can delete an id after [approvalLifetime]. It is called before
  /// the tool runs, so a call runs at most once: a crash in the middle does not
  /// repeat it.
  ///
  /// Without this callback the handler remembers ids in memory and accepts only
  /// approvals that it asked for itself. An approval that reaches another
  /// instance, or this one after a restart, then does not run the call: the
  /// user reads that the question is no longer open.
  final FutureOr<bool> Function(String approvalId)? claimApproval;

  /// How long after the question an approval is accepted. 24 hours by default.
  final Duration approvalLifetime;

  /// Chooses the text that the client sees for an error. Return null for the
  /// default, which gives no detail.
  ///
  /// It is asked for every text that a user can read: a failed run, a failed
  /// tool, a refused request and an approval that cannot count. So it is also
  /// the place to translate them. [ChatException.code] tells these cases apart:
  ///
  /// ```dart
  /// errorText: (error) => switch (error) {
  ///   ChatException(code: 'sign-in-required') => 'Bitte melde dich an.',
  ///   ChatException(code: 'unverified-chat') =>
  ///     'Dieser Chat kann nicht weitergehen. Bitte beginne einen neuen.',
  ///   ChatException(code: null, :final message) => message, // your own
  ///   _ => 'Da ist etwas schiefgegangen.',
  /// },
  /// ```
  ///
  /// A callback that returns a text for every error replaces the texts of
  /// refusals too, also that of a [ChatException] which the app throws. The
  /// status code of a refusal stays the same.
  ///
  /// For a failed tool and for an approval, the model reads the same text. A
  /// failed input arrives as an [InvalidToolInput]. When the callback throws, the
  /// client gets the default text, and [onError] gets what it threw.
  final String? Function(Object error)? errorText;

  /// Receives every error in full, with whatever private data it holds.
  ///
  /// A refused request arrives here as a [ChatException], also one that only
  /// lacked a sign-in. Its `toString` has the reason, which can say more than
  /// the client reads. Without this callback, nothing is logged.
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// Returns metadata to add to the answer, or null. It is called for each
  /// event of the run.
  final Map<String, Object?>? Function(StreamTextEvent event)? messageMetadata;

  /// Decides whether a user may attach a file by [Uri]. `https` by default.
  ///
  /// This package never fetches a URL, and passes it on to the provider. Data
  /// URLs are always accepted.
  final bool Function(Uri url)? allowFileUrl;

  /// The largest request body. A bigger one gets a 413. 4 MiB by default.
  final int maxBodyBytes;

  /// The most messages in one request. More get a 413. 200 by default.
  final int maxMessages;

  /// How much output waits for a slow client. 4 MiB by default.
  ///
  /// A model run cannot be paused. Beyond this limit it is cancelled.
  final int maxBufferedBytes;

  /// How long the client may take to send the body before it gets a 408.
  /// 30 seconds by default.
  final Duration bodyTimeout;

  /// The time between comments on a silent stream. 15 seconds by default.
  ///
  /// They keep proxies from closing the connection. On `dart:io` they are also
  /// how a lost client is noticed while the model is silent.
  final Duration keepAlive;

  final _instance = _randomId();

  /// The used approval ids, with the user's answer, until they expire.
  final _claimed = <String, ({DateTime until, bool approved})>{};

  /// Answers one request.
  ///
  /// Never throws. A refused request gets a 4xx status and starts no model
  /// call. Otherwise the model call starts when you listen to the body.
  Future<ChatResponse> handle(ChatRequest request) async {
    try {
      if (request.method != 'POST') {
        throw const ChatException(
          'Use POST.',
          statusCode: 405,
          code: 'invalid-request',
        );
      }
      final mediaType = request.headers['content-type']?.split(';').first;
      // A cross-site form cannot send this type, so this also stops the
      // simplest forged requests to an app that uses cookies.
      if (mediaType?.trim().toLowerCase() != 'application/json') {
        throw const ChatException(
          'The content type must be application/json.',
          statusCode: 415,
          code: 'invalid-request',
        );
      }
      final userId = await authenticate(request);
      if (userId == null || userId.isEmpty) {
        throw const ChatException(
          'Sign in first.',
          statusCode: 401,
          code: 'sign-in-required',
        );
      }
      final body = _parse(await _read(request));
      final chatId = body['id'];
      final signer = PartSigner(
        secrets: [secret, ...previousSecrets],
        userId: userId,
        chatId: chatId is String ? chatId : null,
      );
      final chat = UiMessageDecoder(
        signer: signer,
        maxMessages: maxMessages,
        allowFileUrl: allowFileUrl ?? (url) => url.isScheme('https'),
      ).decode(body['messages']);
      final userTools = await tools?.call(userId) ?? const {};
      return ChatResponse(
        statusCode: 200,
        headers: const {
          'content-type': 'text/event-stream',
          'cache-control': 'no-cache',
          'x-vercel-ai-ui-message-stream': 'v1',
          // Tells nginx not to collect the stream.
          'x-accel-buffering': 'no',
        },
        body: _Output(
          maxBufferedBytes: maxBufferedBytes,
          keepAlive: keepAlive,
          produce: (output, signal) => _answer(
            output,
            signal,
            signer,
            chat,
            userTools,
            body,
            request.headers,
          ),
          onOverflow: () => _describe(
            StateError('The client reads too slowly.'),
            StackTrace.current,
          ),
        ).stream,
      );
    } catch (error, stackTrace) {
      _report(error, stackTrace);
      return _refusal(error);
    }
  }

  Future<void> _answer(
    _Output output,
    _RunSignal signal,
    PartSigner signer,
    DecodedChat chat,
    ToolSet userTools,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) async {
    final guarded = guardTools(userTools, _describe);
    final encoder = UiMessageEncoder(
      emit: output.frame,
      signer: signer,
      tools: guarded,
      firstStep: chat.nextStep,
      usedCallIds: chat.callIds,
      describe: _describe,
      messageMetadata: messageMetadata,
      approvalId: (call, wireId, visibleInput, exactInput) {
        final issued = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
        final instance = claimApproval == null ? _instance : '';
        final signature = signer.sign(
          'approval',
          approvalFields(
            issued,
            instance,
            wireId,
            call.toolName,
            visibleInput,
            exactInput,
          ),
        );
        return '$issued.$instance.$signature';
      },
    );
    output.frame({
      'type': 'start',
      'messageId': chat.continuedMessageId ?? 'msg-${_randomId()}',
    });
    try {
      for (final answered in chat.answered) {
        encoder.resumeCall(answered);
        await _settle(answered, chat, encoder, guarded, signal);
      }
      signal.observed = false;
      final result = await run(
        ChatTurn(
          userId: signer.userId,
          messages: chat.messages,
          tools: guarded,
          abortSignal: signal,
          body: body,
          headers: headers,
        ),
      );
      if (!signal.observed) {
        throw StateError('Pass turn.abortSignal to the run.');
      }
      await encoder.encode(result);
    } catch (error, stackTrace) {
      if (signal.isDone) {
        output.frame({'type': 'abort'});
        return;
      }
      signal.cancel();
      output.frame({
        'type': 'error',
        'errorText': _describe(error, stackTrace),
      });
      encoder.finishAfterError();
    }
  }

  /// Runs or refuses a call that the user has answered.
  Future<void> _settle(
    AnsweredCall answered,
    DecodedChat chat,
    UiMessageEncoder encoder,
    ToolSet guarded,
    _RunSignal signal,
  ) async {
    final call = answered.call;
    void finish(String text, {required bool isError}) {
      answered.resolve(text, isError: isError);
      encoder.sendResult(
        toolResult(call, ToolResultOutputText(text), isError: isError),
      );
    }

    final closed = _whyClosed(answered);
    if (closed != null) {
      // The model must not ask again after a denial. It must not read a plain
      // denial either: the call may have run by then.
      final text = answered.approved
          ? closed
          : const ChatException(
              'The user denied this tool call, but the question was no longer '
              'open. It is not known whether the call ran before.',
              code: 'denial-not-open',
            );
      return finish(_textFor(text), isError: true);
    }
    // A denial uses the id up too. Otherwise it could be approved later.
    final isFirst = await _claim(answered);
    // A client that got no response sends its answer again, or lets the user
    // answer anew. A denial must not hide that the call may have run by then.
    if (!isFirst && (answered.approved || !_wasDenied(answered))) {
      return finish(
        _textFor(
          const ChatException(
            'This approval was already used. It is not known how the call '
            'ended.',
            code: 'approval-already-used',
          ),
        ),
        isError: true,
      );
    }
    if (!answered.approved) {
      answered.resolve(deniedText(answered.reason), isError: true);
      encoder.sendDenied(call.toolCallId);
      return;
    }
    final tool = guarded[call.toolName];
    final execute = tool?.executeDynamic;
    if (tool == null || execute == null) {
      return finish(
        _textFor(
          const ChatException(
            'This tool is no longer available.',
            code: 'tool-unavailable',
          ),
        ),
        isError: true,
      );
    }
    try {
      final input = call.input;
      final parsed = tool.dynamic
          ? input
          : tool.inputSchema.fromJson(
              input is Map<String, dynamic>
                  ? input
                  : throw SafeToolError(
                      _describe(
                        const InvalidToolInput('It is not a JSON object.'),
                        StackTrace.current,
                      ),
                    ),
            );
      final options = ToolExecutionOptions(
        toolCallId: call.toolCallId,
        messages: [
          for (final message in chat.messages)
            LanguageModelV4Message(
              role: LanguageModelV4Role.values.byName(message.role.name),
              content: message.parts!,
            ),
        ],
        abortSignal: signal,
        toolContext: tool.toolContextIsBound
            ? ToolExecutionContext<Object?>(tool.toolContext)
            : null,
      );
      Object? output = await signal.race<Object?>(execute(parsed, options));
      if (output is Stream<Object?>) {
        final done = Completer<Object?>();
        Object? latest;
        final items = output.listen(
          (item) => encoder.sendPreliminary(call.toolCallId, latest = item),
          onError: (Object error, StackTrace stackTrace) {
            if (!done.isCompleted) done.completeError(error, stackTrace);
          },
          onDone: () {
            if (!done.isCompleted) done.complete(latest);
          },
        );
        try {
          output = await signal.race<Object?>(done.future);
        } finally {
          items.cancel().ignore();
        }
      }
      finish(toolText(output), isError: false);
    } on SafeToolError catch (error) {
      finish(error.text, isError: true);
    }
  }

  /// Why the question can no longer be answered, or null while it can.
  ChatException? _whyClosed(AnsweredCall answered) {
    final age = DateTime.now().difference(answered.issuedAt);
    if (age >= approvalLifetime) {
      return const ChatException(
        'The approval came too late. Ask for it again.',
        code: 'approval-too-late',
      );
    }
    // Without shared storage, only the instance that asked knows whether the
    // answer was used. Likewise, a handler with shared storage cannot know
    // whether an instance-bound approval was already used in memory.
    if (claimApproval != null
        ? answered.instance.isEmpty
        : answered.instance == _instance) {
      return null;
    }
    if (claimApproval == null) {
      _report(
        StateError(
          'An approval came from another instance, or from before a restart. '
          'Set claimApproval to accept it.',
        ),
        StackTrace.current,
      );
    }
    return const ChatException(
      'This question is no longer open. Ask again.',
      code: 'approval-not-open',
    );
  }

  Future<bool> _claim(AnsweredCall answered) async {
    if (claimApproval case final claim?) return claim(answered.approvalId);
    // Looked up before old ids are dropped: an id that expires between the
    // check in [_whyClosed] and this one must still count as used.
    if (_claimed.containsKey(answered.approvalId)) return false;
    final now = DateTime.now();
    _claimed.removeWhere((_, used) => !used.until.isAfter(now));
    _claimed[answered.approvalId] = (
      until: answered.issuedAt.add(approvalLifetime),
      approved: answered.approved,
    );
    return true;
  }

  /// Whether the user has denied this call before, so that it never ran. With
  /// [claimApproval], only the app could know that.
  bool _wasDenied(AnsweredCall answered) =>
      _claimed[answered.approvalId]?.approved == false;

  Future<Uint8List> _read(ChatRequest request) async {
    final tooLarge = ChatException(
      'The request body is larger than $maxBodyBytes bytes.',
      statusCode: 413,
      code: 'body-too-large',
    );
    final declared = int.tryParse(request.headers['content-length'] ?? '');
    if (declared != null && declared > maxBodyBytes) throw tooLarge;
    final bytes = BytesBuilder(copy: false);
    final done = Completer<void>();
    void fail(Object error) {
      if (!done.isCompleted) done.completeError(error);
    }

    final subscription = request.body.listen(
      (chunk) {
        if (bytes.length + chunk.length > maxBodyBytes) return fail(tooLarge);
        bytes.add(chunk);
      },
      onError: (Object _) => fail(
        const ChatException('The body broke off.', code: 'invalid-request'),
      ),
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    final timer = Timer(
      bodyTimeout,
      () => fail(
        const ChatException(
          'The body took too long.',
          statusCode: 408,
          code: 'body-timeout',
        ),
      ),
    );
    try {
      await done.future;
    } finally {
      timer.cancel();
      subscription.cancel().ignore();
    }
    return bytes.takeBytes();
  }

  Map<String, dynamic> _parse(Uint8List bytes) {
    try {
      if (jsonDecode(utf8.decode(bytes)) case final Map<String, dynamic> body) {
        return body;
      }
    } on FormatException {
      // Refused below, without repeating the client's text.
    }
    throw const ChatException(
      'The request body must be a JSON object.',
      code: 'invalid-request',
    );
  }

  /// Reports [error] and returns the text for the model and the client.
  String _describe(Object error, StackTrace stackTrace) {
    if (error is SafeToolError) return error.text;
    if (error is! ChatException) _report(error, stackTrace);
    return _textFor(error);
  }

  /// The text of the app for [error], or else a default one without detail.
  String _textFor(Object error) {
    String? chosen;
    try {
      chosen = errorText?.call(error);
    } catch (error, stackTrace) {
      _report(error, stackTrace);
    }
    return chosen ??
        switch (error) {
          ChatException(:final message) => message,
          InvalidToolInput() => 'The tool input was not valid.',
          _ => _defaultText,
        };
  }

  void _report(Object error, StackTrace stackTrace) {
    try {
      // An `async` hook returns a future, whatever its type says. Its error
      // would end a server that has no zone for it.
      final Object? pending = (onError as Object? Function(Object, StackTrace)?)
          ?.call(error, stackTrace);
      if (pending is Future<Object?>) pending.ignore();
    } catch (_) {
      // A broken error hook must not break the answer.
    }
  }

  ChatResponse _refusal(Object error) {
    final statusCode = error is ChatException ? error.statusCode : 500;
    return ChatResponse(
      statusCode: statusCode,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        if (statusCode == 405) 'allow': 'POST',
      },
      body: Stream.value(utf8.encode(jsonEncode({'error': _textFor(error)}))),
    );
  }

  static const _defaultText = 'An error occurred.';

  static String _randomId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}

/// Cancels one run, and knows whether the run listens.
class _RunSignal extends CancellationToken {
  bool observed = false;

  /// Like [isCancelled], for the handler's own use.
  bool get isDone => super.isCancelled;

  @override
  bool get isCancelled {
    observed = true;
    return super.isCancelled;
  }

  @override
  Future<void> get onCancelled {
    observed = true;
    return super.onCancelled;
  }

  /// Waits for [operation], but no longer than the client does.
  Future<T> race<T>(Future<T> operation) => Future.any([
    operation,
    super.onCancelled.then<T>((_) => throw const AiOperationCancelledError()),
  ]);
}

/// The response body: a single stream of events with a bounded buffer.
class _Output {
  _Output({
    required this.maxBufferedBytes,
    required Duration keepAlive,
    required Future<void> Function(_Output output, _RunSignal signal) produce,
    required this.onOverflow,
  }) {
    Timer? timer;
    _controller = StreamController<List<int>>(
      // Synchronous, so a pause shows before the next chunk is handed over.
      // Otherwise chunks would pile up where nothing counts them.
      sync: true,
      onListen: () {
        timer = Timer.periodic(keepAlive, (_) {
          if (_quiet && _queue.isEmpty) _write(': keep-alive\n\n');
          _quiet = true;
        });
        Future(() => produce(this, _signal)).whenComplete(() {
          timer?.cancel();
          if (!_overflowed) _write('data: [DONE]\n\n');
          _finished = true;
          _drain();
        }).ignore();
      },
      onResume: () => scheduleMicrotask(_drain),
      onCancel: () {
        timer?.cancel();
        // This also runs after a normal end, when nothing is left to stop.
        if (!_finished) _signal.cancel();
        _finished = true;
        _queue.clear();
      },
    );
  }

  final int maxBufferedBytes;
  final String Function() onOverflow;
  late final StreamController<List<int>> _controller;
  final _signal = _RunSignal();
  final _queue = Queue<List<int>>();
  int _queuedBytes = 0;
  bool _quiet = true;
  bool _finished = false;
  bool _overflowed = false;

  Stream<List<int>> get stream => _controller.stream;

  void frame(Map<String, Object?> frame) =>
      _write('data: ${jsonEncode(frame)}\n\n');

  void _write(String text) {
    if (_finished || _overflowed) return;
    final bytes = utf8.encode(text);
    if (_queuedBytes + bytes.length > maxBufferedBytes &&
        _controller.isPaused) {
      _overflow();
    } else {
      _add(bytes);
    }
    _quiet = false;
    _drain();
  }

  void _add(List<int> bytes) {
    _queue.add(bytes);
    _queuedBytes += bytes.length;
  }

  void _overflow() {
    _overflowed = true;
    final frames = [
      {'type': 'error', 'errorText': onOverflow()},
      {'type': 'finish', 'finishReason': 'error'},
    ];
    for (final frame in frames) {
      _add(utf8.encode('data: ${jsonEncode(frame)}\n\n'));
    }
    _add(utf8.encode('data: [DONE]\n\n'));
    _signal.cancel();
  }

  void _drain() {
    while (_queue.isNotEmpty && !_controller.isPaused) {
      final bytes = _queue.removeFirst();
      _queuedBytes -= bytes.length;
      _controller.add(bytes);
    }
    if (_finished && _queue.isEmpty && !_controller.isClosed) {
      _controller.close().ignore();
    }
  }
}
