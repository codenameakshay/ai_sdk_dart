import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:http/http.dart' as http;

import 'connection_error.dart' if (dart.library.io) 'connection_error_io.dart';

/// The UI message stream version this package reads.
///
/// The transport sends it in the `x-vercel-ai-ui-message-stream` header, and
/// fails when the response does not carry the same value.
const remoteUiMessageStreamVersion = 'v1';

/// The backend's response broke the UI message stream protocol.
///
/// It arrives as an error on the stream from [RemoteConversationTransport.send]
/// when the status is not 2xx, the response headers are wrong, a frame cannot
/// be read, or the stream ends without a `finish` or `abort` frame and
/// `[DONE]`.
class RemoteProtocolException implements Exception {
  /// Creates an exception. The transport throws these; create one yourself only
  /// in a test. [statusCode] and [serverText] are for a refused request.
  const RemoteProtocolException(
    this.message, {
    this.statusCode,
    this.serverText,
  });

  /// What was wrong, in English, for a log. For the user, see [serverText].
  final String message;

  /// The HTTP status of a refused request, such as 401 or 429. Null when the
  /// server accepted the request and the stream broke the protocol.
  final int? statusCode;

  /// What the server wrote for the user when it refused the request, as plain
  /// text of at most 500 characters.
  ///
  /// It is the `error` of a JSON body, which `ai_sdk_server` sends, or with a
  /// 4xx status a `text/plain` body. Null for any other body, such as the HTML
  /// page of a proxy.
  ///
  /// With a 5xx status, it can be the text of an exception, so the chat widgets
  /// do not show it.
  final String? serverText;

  @override
  String toString() => 'RemoteProtocolException: $message';
}

/// Whether [error] says that the connection to the server failed: the server
/// is off, the device is offline, or the connection broke.
///
/// Such an error comes from the HTTP client. On the web, a server without CORS
/// headers looks the same. A certificate that the device does not trust counts
/// too.
bool isRemoteConnectionError(Object error) =>
    error is http.ClientException || isIoConnectionError(error);

/// A request was cancelled, or its transport disposed, before the response
/// arrived.
///
/// It arrives as an error on the stream from
/// [RemoteConversationTransport.send].
class RemoteCancelledException implements Exception {
  /// Creates an exception. The transport throws these; create one yourself only
  /// in a test.
  const RemoteCancelledException();
  @override
  String toString() => 'RemoteCancelledException';
}

/// Cancels a request started by [RemoteConversationTransport.send].
///
/// One token can cancel several requests. It cannot be reset, so use a new
/// token for the next turn.
class RemoteCancellationToken {
  bool _cancelled = false;
  final _changes = StreamController<void>.broadcast();
  final _cancelledSignal = Completer<void>();

  /// Whether [cancel] or [dispose] was called.
  bool get isCancelled => _cancelled;

  /// Emits once when the token is cancelled. It does not replay that event to
  /// later listeners; [whenCancelled] does.
  Stream<void> get changes => _changes.stream;

  /// Completes when the token is cancelled.
  Future<void> get whenCancelled => _cancelledSignal.future;

  /// Aborts every request that uses this token. Later calls do nothing.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancelledSignal.complete();
    _changes.add(null);
  }

  /// Cancels the token and closes [changes]. A request that still uses the
  /// token is aborted too, so call this after the request ends.
  Future<void> dispose() async {
    cancel();
    unawaited(_changes.close().catchError((Object _) {}));
  }
}

/// Sends a conversation to your backend and streams back its answer.
///
/// The backend must reply with a Vercel AI SDK UI message stream. It keeps the
/// provider keys, checks the user's access and runs the tools. This class does
/// not retry a request or resume a broken stream.
///
/// ```dart
/// final transport = RemoteConversationTransport(
///   endpoint: Uri.parse('https://example.com/api/chat'),
///   authHeaders: () => {'Authorization': 'Bearer $sessionToken'},
/// );
/// await for (final conversation in transport.send(history)) {
///   show(conversation);
/// }
/// transport.dispose();
/// ```
class RemoteConversationTransport {
  /// Creates a transport that posts to [endpoint].
  ///
  /// [headers] go with every request, and [authHeaders] win over them. The
  /// transport sets `accept`, `content-type` and the stream version itself.
  ///
  /// Pass [client] to share an HTTP client. You then close it yourself.
  /// Otherwise [dispose] closes the client that the transport creates.
  RemoteConversationTransport({
    required this.endpoint,
    http.Client? client,
    this.authHeaders,
    this.body,
    Map<String, String> headers = const {},
  }) : _client = client ?? http.Client(),
       _headers = Map.unmodifiable(headers),
       _ownsClient = client == null;

  /// The URL that receives the POST request with the messages as JSON.
  final Uri endpoint;

  /// Called before each request, so that it can return a fresh token.
  ///
  /// An error it throws arrives on the stream from [send], and no request is
  /// made.
  final FutureOr<Map<String, String>> Function()? authHeaders;

  /// Returns fields to add to the JSON body of a request, such as the chat's id
  /// or a choice of the user. Without it, the body has only `messages`.
  ///
  /// ```dart
  /// body: (conversation) => {'id': conversation.id, 'quality': 'fast'},
  /// ```
  ///
  /// The server must treat these fields as untrusted: anyone can send any
  /// value. Never put a user id or a permission in them. Use [authHeaders].
  ///
  /// `ai_sdk_server` signs parts of the conversation for the `id` that it gets.
  /// So send an `id` only for chats that had it from their first message, and
  /// keep it the same. Otherwise the server refuses a chat with tool calls.
  ///
  /// It is called for each request. An error it throws arrives on the stream
  /// from [send], and no request is made. The same happens with an
  /// [ArgumentError] when it returns `messages`, which the transport sets.
  final FutureOr<Map<String, Object?>> Function(Conversation conversation)?
  body;
  final http.Client _client;
  final bool _ownsClient;
  final Map<String, String> _headers;
  final _activeAborters = <Completer<void>>{};
  bool _closed = false;

  static const _disposedText =
      'Remote transport is disposed. A chat backend disposes its transport, so '
      'make a new transport for each backend.';

  /// Posts [conversation] and streams it back with the answer added.
  ///
  /// Each event is the whole conversation so far, so show the latest one. The
  /// request starts when you listen, and you can listen once. When the stream
  /// ends normally, the answer's status is `complete`, `interrupted` after an
  /// `abort` frame, `pendingApproval`, or `failed` after an `error` frame
  /// followed by `finish`. The error text is in the answer's
  /// `metadata['error']`.
  ///
  /// To cancel, cancel the stream subscription or [cancellation]. If
  /// [cancellation] is already cancelled before you listen, the stream ends
  /// empty without an error. If you cancel it after listening and before the
  /// response arrives, the stream ends with a [RemoteCancelledException]. After
  /// the response arrives it ends without an error, and the last answer keeps
  /// the status it already had (usually `streaming`).
  ///
  /// Throws a [StateError] after [dispose], or emits one on the stream if
  /// [dispose] is called before you listen. These errors arrive on the stream:
  ///
  /// - [RemoteProtocolException] when the response breaks the protocol.
  /// - [UnsupportedError] when the conversation has a part that the protocol
  ///   cannot carry, such as a provider file reference.
  /// - Errors from [authHeaders], from [body] and from the HTTP client.
  Stream<Conversation> send(
    Conversation conversation, {
    RemoteCancellationToken? cancellation,
  }) {
    if (_closed) throw StateError(_disposedText);
    if (cancellation?.isCancelled ?? false) return const Stream.empty();
    Completer<void>? aborter;
    var paused = false;
    StreamSubscription<void>? cancellationSubscription;
    StreamSubscription<Conversation>? producer;
    late final StreamController<Conversation> controller;
    controller = StreamController<Conversation>(
      onListen: () {
        if (cancellation?.isCancelled ?? false) {
          unawaited(controller.close());
          return;
        }
        if (_closed) {
          controller.addError(StateError(_disposedText));
          unawaited(controller.close());
          return;
        }
        final activeAborter = aborter = Completer<void>();
        _activeAborters.add(activeAborter);
        final cancellationSignal = Completer<void>();
        if (cancellation != null) {
          cancellationSubscription = cancellation.changes.listen((_) {
            if (!cancellationSignal.isCompleted) {
              cancellationSignal.complete();
            }
          });
          if (cancellation.isCancelled) cancellationSignal.complete();
        }
        final abortTrigger = cancellation == null
            ? activeAborter.future
            : Future.any<void>([
                activeAborter.future,
                cancellationSignal.future,
              ]);
        producer =
            _sendBody(
              conversation,
              cancellation: cancellation,
              aborter: activeAborter,
              abortTrigger: abortTrigger,
              cancellationSubscription: cancellationSubscription,
            ).listen(
              controller.add,
              onError: controller.addError,
              onDone: controller.close,
            );
        if (paused) producer!.pause();
      },
      onPause: () {
        paused = true;
        producer?.pause();
      },
      onResume: () {
        paused = false;
        producer?.resume();
      },
      onCancel: () async {
        final activeAborter = aborter;
        if (activeAborter == null) return;
        if (!activeAborter.isCompleted) activeAborter.complete();
        try {
          await cancellationSubscription?.cancel();
        } catch (_) {
          // Preserve the producer's first error.
        }
        try {
          await producer?.cancel();
        } catch (_) {
          // Downstream cancellation completes normally. The producer's
          // RemoteCancelledException is intentionally not delivered through
          // StreamSubscription.cancel(); active sends surface it via their
          // stream future instead.
        }
      },
    );
    return controller.stream;
  }

  Stream<Conversation> _sendBody(
    Conversation conversation, {
    required RemoteCancellationToken? cancellation,
    required Completer<void> aborter,
    required Future<void> abortTrigger,
    required StreamSubscription<void>? cancellationSubscription,
  }) async* {
    bool stopped() => _closed || (cancellation?.isCancelled ?? false);
    try {
      // Validate and materialize media before obtaining auth or opening the
      // HTTP request. Provider-scoped references cannot be represented by the
      // UI-message protocol and must fail instead of becoming a null URL.
      final uiMessages = _toUiMessages(conversation);
      final fields = body == null
          ? const <String, Object?>{}
          : await _beforeAbort(body!(conversation), abortTrigger);
      if (fields.containsKey('messages')) {
        throw ArgumentError.value(
          'messages',
          'body',
          'The transport sets this field',
        );
      }
      final auth = authHeaders == null
          ? null
          : await _beforeAbort(authHeaders!(), abortTrigger);
      if (stopped()) {
        throw const RemoteCancelledException();
      }
      final request =
          http.AbortableRequest('POST', endpoint, abortTrigger: abortTrigger)
            ..headers.addAll(_headers)
            ..headers.addAll(auth ?? const {})
            ..headers.addAll(const {
              'accept': 'text/event-stream',
              'content-type': 'application/json',
              'x-vercel-ai-ui-message-stream': remoteUiMessageStreamVersion,
            })
            ..body = jsonEncode({...fields, 'messages': uiMessages});
      final response = await _client.send(request);
      final streamVersion = response.headers['x-vercel-ai-ui-message-stream'];
      final mediaType = (response.headers['content-type'] ?? '')
          .split(';')
          .first
          .trim()
          .toLowerCase();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final text = await _refusalText(response, mediaType);
        if (stopped()) throw const RemoteCancelledException();
        throw RemoteProtocolException(
          'Remote request failed (${response.statusCode})',
          statusCode: response.statusCode,
          serverText: text,
        );
      }
      if (streamVersion != remoteUiMessageStreamVersion ||
          mediaType != 'text/event-stream') {
        throw const RemoteProtocolException(
          'Invalid UI message stream headers',
        );
      }
      final reducer = _ConversationReducer(conversation);
      var done = false;
      try {
        await for (final frame in _sseFrames(response.stream)) {
          if (stopped()) return;
          if (frame['__done__'] == true) {
            done = true;
            if (!reducer.hasTerminalEvent) {
              throw const RemoteProtocolException(
                'UI message stream ended without finish or abort',
              );
            }
            break;
          }
          yield reducer.apply(frame);
        }
      } on http.ClientException {
        // Closing the client can break the connection before the abort trigger
        // runs, so the error is not always a RequestAbortedException.
        if (stopped()) return;
        rethrow;
      } on FormatException catch (error) {
        throw RemoteProtocolException('Malformed SSE or JSON frame: $error');
      } on ConversationValidationException catch (error) {
        throw RemoteProtocolException(
          'Invalid conversation frame: ${error.message}',
        );
      }
      if (stopped()) return;
      if (!done) {
        throw const RemoteProtocolException('Truncated UI message stream');
      }
    } on http.ClientException {
      if (stopped()) {
        throw const RemoteCancelledException();
      }
      rethrow;
    } finally {
      if (!aborter.isCompleted) aborter.complete();
      _activeAborters.remove(aborter);
      try {
        await cancellationSubscription?.cancel();
      } catch (_) {
        // Cleanup must not replace a transport or protocol failure.
      }
    }
  }

  /// Aborts the active requests and closes the client if the transport made it.
  ///
  /// A stream that already has its response ends without an error, and the last
  /// answer keeps the status it had. One that still waits for its response ends
  /// with a [RemoteCancelledException]. Later calls do nothing.
  void dispose() {
    if (_closed) return;
    _closed = true;
    for (final aborter in _activeAborters.toList()) {
      if (!aborter.isCompleted) aborter.complete();
    }
    if (_ownsClient) _client.close();
  }
}

/// The text for the user in a refusal, see [RemoteProtocolException.serverText].
Future<String?> _refusalText(
  http.StreamedResponse response,
  String mediaType,
) async {
  final isJson = mediaType == 'application/json';
  // The text of a 5xx can be a stack trace.
  if (!isJson && (mediaType != 'text/plain' || response.statusCode >= 500)) {
    return null;
  }
  Future<String?> read() async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > 64 * 1024) return null;
    }
    final body = utf8.decode(bytes.takeBytes());
    if (!isJson) return body;
    final json = jsonDecode(body);
    final error = json is Map ? json['error'] : null;
    return error is String ? error : null;
  }

  try {
    // The status is what counts. A slow body must not hold it back for long.
    final text = await read().timeout(const Duration(seconds: 5));
    final plain = text?.replaceAll(_blankOrControl, ' ').trim() ?? '';
    return plain.isEmpty ? null : String.fromCharCodes(plain.runes.take(500));
  } catch (_) {
    return null;
  }
}

final _blankOrControl = RegExp(r'[\s\x00-\x1f\x7f-\x9f]+');

Future<T> _beforeAbort<T>(FutureOr<T> operation, Future<void> abortTrigger) {
  return Future.any<T>([
    Future<T>.value(operation),
    abortTrigger.then<T>((_) => throw const RemoteCancelledException()),
  ]);
}

List<Map<String, dynamic>> _toUiMessages(Conversation conversation) {
  final toolResults = <String, ToolResultPart>{};
  final approvals = <String, ApprovalPart>{};
  for (final message in conversation.messages) {
    for (final part in message.parts) {
      if (part is ToolResultPart) toolResults[part.callId] = part;
      if (part is ApprovalPart) approvals[part.callId] = part;
    }
  }
  final messages = conversation.messages.map((message) {
    final parts = <Map<String, dynamic>>[];
    for (final part in message.parts) {
      switch (part) {
        case TextPart():
          parts.add({
            'type': 'text',
            'text': part.text,
            if (part.providerOptions.isNotEmpty)
              'providerMetadata': part.providerOptions,
          });
        case ReasoningPart():
          parts.add({
            'type': 'reasoning',
            'text': part.text,
            if (part.providerOptions.isNotEmpty)
              'providerMetadata': part.providerOptions,
          });
        case FilePart(:final uri, :final data, :final mimeType, :final name):
          final url = switch (data) {
            ConversationFileBytes(:final bytes) =>
              'data:$mimeType;base64,${base64Encode(bytes)}',
            ConversationFileProviderReference(:final namespace, :final id) =>
              throw UnsupportedError(
                'Provider file reference $namespace/$id cannot be sent '
                'through the UI-message transport.',
              ),
            null => uri!,
          };
          final file = <String, dynamic>{
            'type': 'file',
            'url': url,
            'mediaType': mimeType,
          };
          if (name != null) file['filename'] = name;
          if (part.providerOptions.isNotEmpty) {
            file['providerMetadata'] = part.providerOptions;
          }
          parts.add(file);
        case ReasoningFilePart(
          :final uri,
          :final data,
          :final mimeType,
          :final name,
          :final providerOptions,
        ):
          final url = switch (data) {
            ConversationFileBytes(:final bytes) =>
              'data:$mimeType;base64,${base64Encode(bytes)}',
            ConversationFileProviderReference(:final namespace, :final id) =>
              throw UnsupportedError(
                'Provider reasoning file reference $namespace/$id cannot be '
                'sent through the UI-message transport.',
              ),
            null => uri!,
          };
          final file = <String, dynamic>{
            'type': 'reasoning-file',
            'url': url,
            'mediaType': mimeType,
          };
          if (name != null) file['filename'] = name;
          if (providerOptions.isNotEmpty) {
            file['providerMetadata'] = providerOptions;
          }
          parts.add(file);
        case ImagePart(
          :final uri,
          :final data,
          :final mimeType,
          :final providerOptions,
        ):
          if (mimeType == null) {
            throw UnsupportedError(
              'Image part ${part.id} requires a MIME type for UI transport.',
            );
          }
          final url = switch (data) {
            ConversationFileBytes(:final bytes) =>
              'data:$mimeType;base64,${base64Encode(bytes)}',
            ConversationFileProviderReference() => throw UnsupportedError(
              'Provider image references are not supported by UI transport.',
            ),
            null => uri!,
          };
          parts.add({
            'type': 'file',
            'url': url,
            'mediaType': mimeType,
            if (providerOptions.isNotEmpty) 'providerMetadata': providerOptions,
          });
        case RedactedReasoningPart():
          throw UnsupportedError(
            'Redacted reasoning is not supported by UI transport.',
          );
        case SourcePart():
          parts.add({
            'type': 'source-url',
            'sourceId': part.sourceId ?? part.id,
            'url': part.uri,
            if (part.title != null) 'title': part.title,
            if (part.providerMetadata.isNotEmpty)
              'providerMetadata': part.providerMetadata,
          });
        case DocumentSourcePart():
          parts.add({
            'type': 'source-document',
            'sourceId': part.sourceId ?? part.id,
            'mediaType': part.mediaType,
            'title': part.title,
            if (part.name != null) 'filename': part.name,
            if (part.providerMetadata.isNotEmpty)
              'providerMetadata': part.providerMetadata,
          });
        case ToolCallPart() when part.extra['inputPending'] == true:
          continue;
        case ToolCallPart():
          final result = toolResults[part.callId];
          final approval = approvals[part.callId];
          final dynamicTool =
              part.extra['dynamic'] == true || result?.isDynamic == true;
          // A denied call can have another result: the server answers with an
          // error when the same approval was used before, because the call may
          // have run then. That result must stay what the server signed.
          final denied = result?.outputKind == 'execution_denied';
          if (denied && approval?.status != ApprovalStatus.rejected) {
            throw UnsupportedError(
              'Denied tool output ${part.callId} requires a rejected approval.',
            );
          }
          if (result != null && result.isError && !denied) {
            if (result.output is! String) {
              throw UnsupportedError(
                'UI transport supports tool errors with text output only.',
              );
            }
          }
          final state = result != null
              ? denied
                    ? 'output-denied'
                    : (result.isError ? 'output-error' : 'output-available')
              : approval != null
              ? (approval.status == ApprovalStatus.pending
                    ? 'approval-requested'
                    : 'approval-responded')
              : 'input-available';
          final encoded = <String, dynamic>{
            'type': dynamicTool ? 'dynamic-tool' : 'tool-${part.name}',
            'toolCallId': part.callId,
            'state': state,
            'input': part.arguments,
            if (dynamicTool) 'toolName': result?.toolName ?? part.name,
            if (part.providerExecuted) 'providerExecuted': true,
            if (part.providerOptions.isNotEmpty)
              'callProviderMetadata': part.providerOptions,
            if (result != null && result.preliminary) 'preliminary': true,
            if (result != null && result.providerOptions.isNotEmpty)
              'resultProviderMetadata': result.providerOptions,
            if (approval != null)
              'approval': {
                'id': approval.approvalId ?? approval.id,
                if (approval.status != ApprovalStatus.pending)
                  'approved': approval.status == ApprovalStatus.approved,
                if (approval.extra['reason'] case final String reason)
                  'reason': reason,
              },
          };
          if (result != null && !denied) {
            if (result.isError) {
              encoded['errorText'] = result.output;
            } else {
              encoded['output'] = result.output;
            }
          }
          parts.add(encoded);
        case ToolResultPart() || ApprovalPart():
          continue;
        case UnknownPart():
          parts.add({...part.raw});
      }
    }
    return {
      ...message.extra,
      'id': message.id,
      'role': message.role.name,
      'parts': parts,
      if (message.metadata.isNotEmpty) 'metadata': message.metadata,
    };
  }).toList();
  return [
    for (final message in messages)
      if ((message['parts'] as List).isNotEmpty) message,
  ];
}

const _doneFrame = <String, dynamic>{'__done__': true};

Stream<Map<String, dynamic>> _sseFrames(Stream<List<int>> bytes) async* {
  final decoder = utf8.decoder;
  var pending = '';
  var data = <String>[];
  await for (final chunk in decoder.bind(bytes)) {
    pending += chunk;
    var newline = pending.indexOf('\n');
    while (newline >= 0) {
      var line = pending.substring(0, newline);
      pending = pending.substring(newline + 1);
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          final joined = data.join('\n');
          data = [];
          if (joined == '[DONE]') {
            yield _doneFrame;
          } else {
            final decoded = jsonDecode(joined);
            if (decoded is! Map) {
              throw const FormatException('SSE data must be a JSON object');
            }
            final frame = <String, dynamic>{};
            for (final entry in decoded.entries) {
              if (entry.key is! String) {
                throw const FormatException('SSE object keys must be strings');
              }
              frame[entry.key as String] = entry.value;
            }
            yield frame;
          }
        }
      } else if (!line.startsWith(':')) {
        if (line.startsWith('data:')) {
          var value = line.substring(5);
          if (value.startsWith(' ')) value = value.substring(1);
          data.add(value);
        }
      }
      newline = pending.indexOf('\n');
    }
  }
  if (pending.isNotEmpty || data.isNotEmpty) {
    throw const FormatException('Truncated SSE event');
  }
}

class _ConversationReducer {
  _ConversationReducer(Conversation initial)
    : _conversationId = initial.id,
      _messages = [...initial.messages],
      _conversationMetadata = initial.metadata,
      _conversationExtra = initial.extra;

  final String _conversationId;
  final List<ConversationMessage> _messages;
  final Map<String, dynamic> _conversationMetadata;
  final Map<String, dynamic> _conversationExtra;
  final Map<String, String> _inputBuffers = {};
  final Map<String, String> _approvalCalls = {};
  final Map<String, int> _unknownCounts = {};
  String? _assistantId;
  final List<ConversationPart> _parts = [];
  final Map<String, int> _partIndexes = {};
  final Map<String, int> _toolIndexes = {};
  int _currentStepStart = 0;
  Map<String, dynamic> _messageMetadata = {};
  Map<String, dynamic> _messageExtra = {};
  ConversationMessageStatus _status = ConversationMessageStatus.streaming;
  bool _hasTerminalEvent = false;
  bool get hasTerminalEvent => _hasTerminalEvent;

  Conversation apply(Map<String, dynamic> event) {
    final type = event['type'];
    if (type is! String) {
      throw const RemoteProtocolException('Event type is missing');
    }
    switch (type) {
      case 'start':
        _start(event);
      case 'text-start':
        _textStart(event, reasoning: false);
      case 'text-delta':
        _textDelta(event, reasoning: false);
      case 'text-end':
        _textMetadata(event, reasoning: false);
      case 'reasoning-start':
        _textStart(event, reasoning: true);
      case 'reasoning-delta':
        _textDelta(event, reasoning: true);
      case 'reasoning-end':
        _textMetadata(event, reasoning: true);
      case 'tool-input-start':
        _toolStart(event);
      case 'tool-input-delta':
        _toolDelta(event);
      case 'tool-input-available':
        _toolAvailable(event, false);
      case 'tool-input-error':
        _toolAvailable(event, true);
      case 'tool-approval-request':
        _approvalRequest(event);
      case 'tool-approval-response':
        _approvalResponse(event);
      case 'tool-output-available':
        _toolOutput(event, false);
      case 'tool-output-error':
        _toolOutput(event, true);
      case 'tool-output-denied':
        _toolOutputDenied(event);
      case 'source-url':
        _sourceUrl(event);
      case 'source-document':
        _sourceDocument(event);
      case 'file':
        _file(event, reasoning: false);
      case 'reasoning-file':
        _file(event, reasoning: true);
      case 'message-metadata':
        _messageMetadata = _mergeProviderMetadata(
          _messageMetadata,
          _optionalMap(event, 'messageMetadata'),
        );
      case 'error':
        _status = ConversationMessageStatus.failed;
        _messageMetadata['error'] = _string(event, 'errorText');
      case 'abort':
        _status = ConversationMessageStatus.interrupted;
        _hasTerminalEvent = true;
      case 'finish':
        _messageMetadata = _mergeProviderMetadata(
          _messageMetadata,
          _optionalMap(event, 'messageMetadata'),
        );
        _hasTerminalEvent = true;
        if (_status == ConversationMessageStatus.streaming) {
          _status = ConversationMessageStatus.complete;
        }
      case 'start-step' || 'finish-step' || 'reset-step':
        if (type == 'start-step') {
          _currentStepStart = _parts.length;
        }
        if (type == 'reset-step') {
          if (_currentStepStart < _parts.length) {
            _parts.removeRange(_currentStepStart, _parts.length);
          }
          _partIndexes.clear();
          _toolIndexes.clear();
          _inputBuffers.removeWhere(
            (callId, _) => !_parts.any(
              (part) => part is ToolCallPart && part.callId == callId,
            ),
          );
          _approvalCalls.removeWhere(
            (_, callId) => !_parts.any(
              (part) => part is ToolCallPart && part.callId == callId,
            ),
          );
          for (var index = 0; index < _parts.length; index++) {
            final part = _parts[index];
            if (part is ToolCallPart) _toolIndexes[part.callId] = index;
          }
          final hasPendingApproval = _parts.any(
            (part) =>
                part is ApprovalPart && part.status == ApprovalStatus.pending,
          );
          if (hasPendingApproval) {
            _status = ConversationMessageStatus.pendingApproval;
          } else if (_status == ConversationMessageStatus.pendingApproval ||
              _status == ConversationMessageStatus.failed) {
            _status = ConversationMessageStatus.streaming;
          }
          _currentStepStart = _parts.length;
        }
      default:
        _unknown(event);
    }
    return _snapshot();
  }

  void _start(Map<String, dynamic> event) {
    _assistantId =
        _optionalString(event, 'messageId') ?? 'remote-${_messages.length + 1}';
    _parts.clear();
    _partIndexes.clear();
    _toolIndexes.clear();
    _inputBuffers.clear();
    _approvalCalls.clear();
    ConversationMessage? continuedMessage;
    for (final message in _messages) {
      if (message.id == _assistantId &&
          message.role == ConversationRole.assistant) {
        continuedMessage = message;
        break;
      }
    }
    if (continuedMessage != null) {
      _parts.addAll(continuedMessage.parts);
      for (var index = 0; index < _parts.length; index++) {
        final part = _parts[index];
        if (part case final ToolCallPart call) {
          _toolIndexes[call.callId] = index;
        } else if (part case final ApprovalPart approval
            when approval.approvalId != null) {
          _approvalCalls[approval.approvalId!] = approval.callId;
        }
      }
    }
    _currentStepStart = continuedMessage == null ? 0 : _parts.length;
    _messageMetadata = Map<String, dynamic>.of(
      continuedMessage?.metadata ?? const {},
    );
    _messageExtra = Map<String, dynamic>.of(
      continuedMessage?.extra ?? const {},
    );
    if (event['messageMetadata'] != null) {
      _messageMetadata = _mergeProviderMetadata(
        _messageMetadata,
        _map(event['messageMetadata'], 'messageMetadata'),
      );
    }
    _status =
        _parts.any(
          (part) =>
              part is ApprovalPart && part.status == ApprovalStatus.pending,
        )
        ? ConversationMessageStatus.pendingApproval
        : ConversationMessageStatus.streaming;
  }

  void _textStart(Map<String, dynamic> e, {required bool reasoning}) {
    final wireId = _string(e, 'id');
    if (_partIndexes.containsKey(wireId)) return;
    final id = _uniqueId(wireId);
    _partIndexes[wireId] = _parts.length;
    _parts.add(
      reasoning
          ? ReasoningPart(
              id: id,
              text: '',
              providerOptions: _optionalMap(e, 'providerMetadata'),
            )
          : TextPart(
              id: id,
              text: '',
              providerOptions: _optionalMap(e, 'providerMetadata'),
            ),
    );
  }

  void _textDelta(Map<String, dynamic> e, {required bool reasoning}) {
    final id = _string(e, 'id');
    final delta = _stringAllowEmpty(e, 'delta');
    final index = _partIndexes[id];
    if (index == null) {
      throw RemoteProtocolException('Delta without start for $id');
    }
    final old = _parts[index];
    if (reasoning && old is ReasoningPart) {
      _parts[index] = ReasoningPart(
        id: old.id,
        text: old.text + delta,
        providerOptions: _mergeProviderMetadata(
          old.providerOptions,
          _optionalMap(e, 'providerMetadata'),
        ),
      );
    } else if (!reasoning && old is TextPart) {
      _parts[index] = TextPart(
        id: old.id,
        text: old.text + delta,
        providerOptions: _mergeProviderMetadata(
          old.providerOptions,
          _optionalMap(e, 'providerMetadata'),
        ),
      );
    } else {
      throw RemoteProtocolException('Mismatched text boundary for $id');
    }
  }

  void _textMetadata(Map<String, dynamic> e, {required bool reasoning}) {
    final id = _string(e, 'id');
    final index = _partIndexes[id];
    if (index == null) {
      throw RemoteProtocolException('Boundary without start for $id');
    }
    final old = _parts[index];
    final providerOptions = _optionalMap(e, 'providerMetadata');
    if (reasoning && old is ReasoningPart) {
      _parts[index] = ReasoningPart(
        id: old.id,
        text: old.text,
        providerOptions: _mergeProviderMetadata(
          old.providerOptions,
          providerOptions,
        ),
      );
    } else if (!reasoning && old is TextPart) {
      _parts[index] = TextPart(
        id: old.id,
        text: old.text,
        providerOptions: _mergeProviderMetadata(
          old.providerOptions,
          providerOptions,
        ),
      );
    } else {
      throw RemoteProtocolException('Mismatched text boundary for $id');
    }
    _partIndexes.remove(id);
  }

  void _toolStart(Map<String, dynamic> e) {
    final id = _string(e, 'toolCallId');
    if (_toolIndexes.containsKey(id)) return;
    final name = _string(e, 'toolName');
    _toolIndexes[id] = _parts.length;
    _parts.add(
      ToolCallPart(
        id: 'tool-$id',
        callId: id,
        name: name,
        arguments: {},
        providerExecuted: e['providerExecuted'] == true,
        providerOptions: _optionalMap(e, 'providerMetadata'),
        extra: {
          if (e['dynamic'] == true) 'dynamic': true,
          'inputPending': true,
        },
      ),
    );
  }

  void _toolDelta(Map<String, dynamic> e) {
    final id = _string(e, 'toolCallId');
    _inputBuffers[id] =
        (_inputBuffers[id] ?? '') + _stringAllowEmpty(e, 'inputTextDelta');
  }

  void _toolAvailable(Map<String, dynamic> e, bool error) {
    final callId = _string(e, 'toolCallId');
    final name = _string(e, 'toolName');
    final rawInput = e['input'];
    final keepRaw = error && rawInput is! Map;
    final args = keepRaw ? <String, dynamic>{} : _map(rawInput, 'input');
    final index = _toolIndexes[callId];
    final previous = index == null ? null : _parts[index];
    final previousCall = previous is ToolCallPart ? previous : null;
    final dynamicTool =
        e['dynamic'] == true || (previousCall?.extra['dynamic'] == true);
    final part = ToolCallPart(
      id: previousCall?.id ?? 'tool-$callId',
      callId: callId,
      name: name,
      arguments: args,
      providerExecuted:
          e['providerExecuted'] == true ||
          (previousCall?.providerExecuted ?? false),
      providerOptions: _mergeProviderMetadata(
        previousCall?.providerOptions ?? const {},
        _optionalMap(e, 'providerMetadata'),
      ),
      extra: {
        if (previousCall != null)
          for (final entry in previousCall.extra.entries)
            if (entry.key != 'inputPending' && entry.key != 'rawInput')
              entry.key: entry.value,
        if (dynamicTool) 'dynamic': true,
        if (keepRaw) 'rawInput': rawInput,
      },
    );
    if (index == null) {
      _toolIndexes[callId] = _parts.length;
      _parts.add(part);
    } else {
      _parts[index] = part;
    }
    if (error) {
      _addPart(
        ToolResultPart(
          id: 'tool-error-$callId',
          callId: callId,
          output: _string(e, 'errorText'),
          isError: true,
          toolName: name,
          outputKind: 'error_text',
        ),
      );
    }
  }

  void _approvalRequest(Map<String, dynamic> e) {
    final approvalId = _string(e, 'approvalId');
    final callId = _string(e, 'toolCallId');
    if (!_toolIndexes.containsKey(callId)) {
      throw RemoteProtocolException('Approval without tool input $callId');
    }
    if (_parts.whereType<ToolResultPart>().any(
      (result) => result.callId == callId,
    )) {
      throw RemoteProtocolException(
        'Approval after completed tool call $callId',
      );
    }
    _approvalCalls[approvalId] = callId;
    final previousIndex = _parts.indexWhere(
      (part) =>
          part is ApprovalPart &&
          (part.approvalId == approvalId || part.callId == callId),
    );
    final previous = previousIndex < 0
        ? null
        : _parts[previousIndex] as ApprovalPart;
    _addPart(
      ApprovalPart(
        id: previous?.id ?? 'approval-$approvalId',
        callId: callId,
        status: ApprovalStatus.pending,
        approvalId: approvalId,
        metadata: _mergeProviderMetadata(
          previous?.metadata ?? const {},
          _optionalMap(e, 'providerMetadata'),
        ),
        extra: previous?.extra ?? const {},
      ),
    );
    _status = ConversationMessageStatus.pendingApproval;
  }

  void _approvalResponse(Map<String, dynamic> e) {
    final approvalId = _string(e, 'approvalId');
    final callId = _approvalCalls[approvalId];
    if (callId == null) {
      throw RemoteProtocolException('Unknown approval $approvalId');
    }
    final index = _parts.indexWhere(
      (part) => part is ApprovalPart && part.approvalId == approvalId,
    );
    if (index < 0) {
      throw RemoteProtocolException('Missing approval part $approvalId');
    }
    final previous = _parts[index] as ApprovalPart;
    _parts[index] = ApprovalPart(
      id: previous.id,
      callId: callId,
      status: e['approved'] == true
          ? ApprovalStatus.approved
          : ApprovalStatus.rejected,
      approvalId: approvalId,
      metadata: _mergeProviderMetadata(
        previous.metadata,
        _optionalMap(e, 'providerMetadata'),
      ),
      extra: {
        ...previous.extra,
        if (e['reason'] case final String reason) 'reason': reason,
      },
    );
    _status =
        _parts.any(
          (part) =>
              part is ApprovalPart && part.status == ApprovalStatus.pending,
        )
        ? ConversationMessageStatus.pendingApproval
        : ConversationMessageStatus.streaming;
  }

  void _toolOutput(Map<String, dynamic> e, bool error) {
    final callId = _string(e, 'toolCallId');
    if (!_toolIndexes.containsKey(callId)) {
      throw RemoteProtocolException('Tool output without input $callId');
    }
    ToolResultPart? previousResult;
    for (final part in _parts) {
      if (part is ToolResultPart && part.callId == callId) {
        previousResult = part;
        break;
      }
    }
    _addPart(
      ToolResultPart(
        id: previousResult?.id ?? 'result-$callId',
        callId: callId,
        output: error ? _string(e, 'errorText') : e['output'],
        isError: error,
        toolName: _optionalString(e, 'toolName') ?? previousResult?.toolName,
        outputKind:
            _optionalString(e, 'outputKind') ??
            // A tool that returns a string has text, as in a local chat.
            (error
                ? 'error_text'
                : e['output'] is String
                ? 'text'
                : 'json'),
        preliminary: e['preliminary'] == true,
        isDynamic: e['dynamic'] == true,
        providerOptions: _mergeProviderMetadata(
          previousResult?.providerOptions ?? const {},
          _optionalMap(e, 'providerMetadata'),
        ),
        extra: previousResult?.extra ?? const {},
      ),
    );
  }

  void _toolOutputDenied(Map<String, dynamic> e) {
    final callId = _string(e, 'toolCallId');
    if (!_toolIndexes.containsKey(callId)) {
      throw RemoteProtocolException('Tool output without input $callId');
    }
    final previousResult = _parts
        .whereType<ToolResultPart>()
        .where((result) => result.callId == callId)
        .firstOrNull;
    _addPart(
      ToolResultPart(
        id: previousResult?.id ?? 'denied-$callId',
        callId: callId,
        output: null,
        isError: true,
        toolName: _optionalString(e, 'toolName') ?? previousResult?.toolName,
        outputKind: 'execution_denied',
        executionDeniedReason:
            _optionalString(e, 'reason') ?? 'Tool execution denied',
        executionDeniedApprovalId: _optionalString(e, 'approvalId'),
        preliminary: e['preliminary'] == true,
        isDynamic: e['dynamic'] == true,
        providerOptions: _mergeProviderMetadata(
          previousResult?.providerOptions ?? const {},
          _optionalMap(e, 'providerMetadata'),
        ),
        extra: previousResult?.extra ?? const {},
      ),
    );
  }

  void _sourceUrl(Map<String, dynamic> e) {
    final sourceId = _string(e, 'sourceId');
    final previous = _parts
        .whereType<SourcePart>()
        .where((part) => part.sourceId == sourceId)
        .firstOrNull;
    _addPart(
      SourcePart(
        id: previous?.id ?? _uniqueId('source-url-$sourceId'),
        sourceId: sourceId,
        uri: _string(e, 'url'),
        title: _optionalString(e, 'title'),
        providerMetadata: _optionalMap(e, 'providerMetadata'),
      ),
    );
  }

  void _sourceDocument(Map<String, dynamic> e) {
    final sourceId = _string(e, 'sourceId');
    final previous = _parts
        .whereType<DocumentSourcePart>()
        .where((part) => part.sourceId == sourceId)
        .firstOrNull;
    _addPart(
      DocumentSourcePart(
        id: previous?.id ?? _uniqueId('source-document-$sourceId'),
        sourceId: sourceId,
        mediaType: _string(e, 'mediaType'),
        title: _string(e, 'title'),
        name: _optionalString(e, 'filename'),
        providerMetadata: _optionalMap(e, 'providerMetadata'),
      ),
    );
  }

  void _file(Map<String, dynamic> e, {required bool reasoning}) {
    final url = _optionalString(e, 'url');
    final typedData = _fileData(e['data']);
    final data = typedData ?? (url == null ? null : _fileDataFromUrl(url));
    final uri = data == null && url != null ? url : null;
    final id = _uniqueId('file-${_parts.length}');
    if (reasoning) {
      _addPart(
        ReasoningFilePart(
          id: id,
          uri: uri,
          data: data,
          mimeType: _string(e, 'mediaType'),
          name: _optionalString(e, 'filename'),
          providerOptions: _optionalMap(e, 'providerMetadata'),
        ),
      );
    } else {
      _addPart(
        FilePart(
          id: id,
          uri: uri,
          data: data,
          mimeType: _string(e, 'mediaType'),
          name: _optionalString(e, 'filename'),
          providerOptions: _optionalMap(e, 'providerMetadata'),
        ),
      );
    }
  }

  void _unknown(Map<String, dynamic> e) {
    final type = e['type'] as String;
    if (type.startsWith('data-') && e['transient'] == true) return;
    final n = (_unknownCounts[type] ?? 0) + 1;
    _unknownCounts[type] = n;
    final raw = {
      ...e,
      'id': e['id'] is String ? e['id'] : _uniqueId('remote-$type-$n'),
    };
    _addPart(UnknownPart(id: raw['id'] as String, type: type, raw: raw));
  }

  String _uniqueId(String base) {
    final used = <String>{
      _assistantId ?? 'remote-1',
      for (final message in _messages)
        if (message.id != _assistantId) ...[
          message.id,
          ...message.parts.map((part) => part.id),
        ],
      ..._parts.map((part) => part.id),
    };
    var id = base;
    for (var n = 2; used.contains(id); n++) {
      id = '$base#$n';
    }
    return id;
  }

  void _addPart(ConversationPart part) {
    final index = _parts.indexWhere((existing) => existing.id == part.id);
    if (index < 0) {
      _parts.add(part);
    } else {
      _parts[index] = part;
    }
  }

  Conversation _snapshot() {
    final message = ConversationMessage(
      id: _assistantId ?? 'remote-1',
      role: ConversationRole.assistant,
      status: _status,
      parts: List.of(_parts),
      metadata: _messageMetadata,
      extra: _messageExtra,
    );
    final index = _messages.indexWhere(
      (item) =>
          item.id == message.id && item.role == ConversationRole.assistant,
    );
    final messages = [..._messages];
    if (index < 0) {
      messages.add(message);
    } else {
      messages[index] = message;
    }
    return Conversation(
      id: _conversationId,
      messages: messages,
      metadata: _conversationMetadata,
      extra: _conversationExtra,
    );
  }
}

Map<String, dynamic> _optionalMap(Map<String, dynamic> e, String key) {
  final value = e[key];
  if (value == null) return const {};
  return _map(value, key);
}

Map<String, dynamic> _mergeProviderMetadata(
  Map<String, dynamic> previous,
  Map<String, dynamic> next,
) {
  final merged = <String, dynamic>{...previous};
  for (final entry in next.entries) {
    final previousValue = merged[entry.key];
    final nextValue = entry.value;
    if (previousValue is Map && nextValue is Map) {
      merged[entry.key] = _mergeMetadataObjects(previousValue, nextValue);
    } else {
      merged[entry.key] = nextValue;
    }
  }
  return merged;
}

Map<String, dynamic> _mergeMetadataObjects(Map previous, Map next) {
  final merged = <String, dynamic>{};
  for (final entry in previous.entries) {
    if (entry.key is String) merged[entry.key as String] = entry.value;
  }
  for (final entry in next.entries) {
    if (entry.key is! String) continue;
    final previousValue = merged[entry.key];
    final nextValue = entry.value;
    merged[entry.key as String] = previousValue is Map && nextValue is Map
        ? _mergeMetadataObjects(previousValue, nextValue)
        : nextValue;
  }
  return merged;
}

ConversationFileData? _fileData(Object? value) {
  if (value == null) return null;
  if (value is! Map) {
    throw const RemoteProtocolException('File data must be an object');
  }
  final kind = value['kind'];
  switch (kind) {
    case 'bytes' || 'base64':
      final encoded = value['base64'];
      if (encoded is! String) {
        throw const RemoteProtocolException('File data requires base64');
      }
      try {
        return ConversationFileBytes(Uint8List.fromList(base64Decode(encoded)));
      } on FormatException {
        throw const RemoteProtocolException('File data has invalid base64');
      }
    case 'provider_reference':
      if (value['namespace'] is! String || value['id'] is! String) {
        throw const RemoteProtocolException(
          'Provider file data requires namespace and id',
        );
      }
      return ConversationFileProviderReference(
        namespace: value['namespace'] as String,
        id: value['id'] as String,
      );
    default:
      throw RemoteProtocolException('Unsupported file data kind $kind');
  }
}

ConversationFileData? _fileDataFromUrl(String url) {
  if (!url.startsWith('data:')) return null;
  try {
    return ConversationFileBytes(UriData.parse(url).contentAsBytes());
  } on FormatException {
    throw const RemoteProtocolException('Invalid data URL');
  }
}

String _string(Map<String, dynamic> e, String key) {
  final value = e[key];
  if (value is! String || value.isEmpty) {
    throw RemoteProtocolException('Expected non-empty $key');
  }
  return value;
}

String? _optionalString(Map<String, dynamic> e, String key) {
  final value = e[key];
  if (value is! String?) throw RemoteProtocolException('Expected string $key');
  return value;
}

String _stringAllowEmpty(Map<String, dynamic> e, String key) {
  final value = e[key];
  if (value is! String) throw RemoteProtocolException('Expected string $key');
  return value;
}

// Conversation part constructors (e.g. ToolCallPart, ToolResultPart,
// ConversationMessage) already deep-freeze and apply depth/node limits to
// the maps built here, so this only validates the wire shape.
Map<String, dynamic> _map(Object? value, String key) {
  if (value is! Map) throw RemoteProtocolException('Expected object $key');
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw RemoteProtocolException('Expected string keys in $key');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}
