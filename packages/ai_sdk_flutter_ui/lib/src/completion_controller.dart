import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'streaming_controller_base.dart';

/// Holds one answer for the UI, without a conversation.
///
/// ```dart
/// final completion = CompletionController(agent: agent);
/// await completion.complete('Write a haiku about rain.');
/// // Show completion.completion with a ListenableBuilder.
/// // In State.dispose:
/// completion.dispose();
/// ```
///
/// For a chat, use `ChatController`. This class is what `useCompletion` is in
/// the JavaScript AI SDK.
class CompletionController extends StreamingControllerBase {
  /// Creates a controller for [agent]. The `notificationScheduler` is for
  /// tests: it decides when listeners hear about new text.
  CompletionController({
    required this.agent,
    this.onFinish,
    this.onError,
    super.notificationScheduler,
  });

  /// The agent that answers. The controller does not dispose anything of it.
  final ToolLoopAgent agent;

  /// Called when completion finishes with the full text.
  /// Errors from the callback are ignored after state is updated.
  final FutureOr<void> Function(String text)? onFinish;

  /// Called when an error occurs.
  /// Errors from the callback are ignored after state is updated.
  final FutureOr<void> Function(Object error)? onError;

  /// Notifies when loading/streaming/error state changes.
  @override
  Listenable get statusListenable => super.statusListenable;

  /// Notifies when [completion] or [lastUsage] changes.
  @override
  Listenable get contentListenable => super.contentListenable;

  String _completion = '';

  /// The text so far. It stays after [stop] and after an error, until the next
  /// [complete] or [clear].
  String get completion => _completion;

  Object? _error;

  /// What made the last run fail, or null.
  Object? get error => _error;

  bool _isLoading = false;

  /// True from [complete] until the answer is complete, is stopped or fails.
  bool get isLoading => _isLoading;

  bool _isStreaming = false;

  /// True while the run is under way. The first text can still be missing.
  bool get isStreaming => _isStreaming;

  /// Token usage reported by the most recent completion, if any.
  LanguageModelV4Usage? get lastUsage => _lastUsage;
  LanguageModelV4Usage? _lastUsage;

  StreamSubscription<String>? _activeSubscription;
  StreamSubscription<StreamTextEvent>? _errorSubscription;
  CancellationToken? _activeAbortSignal;

  void _cancelActiveRequestSync() {
    activeRequestId = null;
    _activeAbortSignal?.cancel();
    _activeAbortSignal = null;
    unawaited(_activeSubscription?.cancel());
    _activeSubscription = null;
    unawaited(_errorSubscription?.cancel());
    _errorSubscription = null;
  }

  Future<void> _cancelActiveRequest() async {
    activeRequestId = null;
    _activeAbortSignal?.cancel();
    _activeAbortSignal = null;
    final subscription = _activeSubscription;
    final errorSubscription = _errorSubscription;
    _activeSubscription = null;
    _errorSubscription = null;
    await subscription?.cancel();
    await errorSubscription?.cancel();
  }

  /// Asks for an answer to [prompt], and drops the one before it.
  ///
  /// The future completes when the answer has started, not when it is complete.
  /// Listen to the controller, or use [onFinish]. It never throws: a failure
  /// shows in [error].
  Future<void> complete(String prompt) async {
    if (isDisposed) return;
    _cancelActiveRequestSync();
    final requestId = ++nextRequestId;
    final abortSignal = CancellationToken();
    activeRequestId = requestId;
    _activeAbortSignal = abortSignal;
    _completion = '';
    _error = null;
    _lastUsage = null;
    _isLoading = true;
    _isStreaming = false;
    notifyListenersSafely(immediate: true, status: true, content: true);

    try {
      final streamResult = await agent.stream(
        prompt: prompt,
        abortSignal: abortSignal,
      );
      if (!isCurrentRequest(requestId)) return;
      _isStreaming = true;
      notifyListenersSafely(immediate: true, status: true);

      // The result's `text`/`output` futures reject on a streaming error; we
      // surface errors via [stream] instead, so swallow those completions
      // to keep them from becoming unhandled async errors.
      streamResult.text.then((_) {}, onError: (_) {});
      streamResult.output.then((_) {}, onError: (_) {});

      // Streaming errors surface on the full event stream (not the text
      // stream), so watch both: text for content, stream for errors.
      _errorSubscription = streamResult.stream.listen((event) {
        if (!isCurrentRequest(requestId)) return;
        if (event is StreamTextErrorEvent) _handleError(event.error, requestId);
      }, onError: (Object err) => _handleError(err, requestId));

      _activeSubscription = streamResult.textStream.listen(
        (delta) {
          if (!isCurrentRequest(requestId)) return;
          _completion += delta;
          notifyListenersSafely(immediate: false, content: true);
        },
        onDone: () async {
          _activeSubscription = null;
          unawaited(_errorSubscription?.cancel());
          _errorSubscription = null;
          if (!isCurrentRequest(requestId) || _error != null) return;
          try {
            _lastUsage =
                await streamResult.totalUsage ?? await streamResult.usage;
          } catch (_) {
            // Usage is best-effort.
          }
          if (!isCurrentRequest(requestId) || _error != null) return;
          activeRequestId = null;
          _activeAbortSignal = null;
          _isLoading = false;
          _isStreaming = false;
          notifyListenersSafely(immediate: true, status: true, content: true);
          try {
            final result = onFinish?.call(_completion);
            if (result is Future<void>) unawaited(result.catchError((_) {}));
          } catch (_) {}
        },
        onError: (Object err) => _handleError(err, requestId),
        cancelOnError: true,
      );
    } catch (err) {
      if (!isCurrentRequest(requestId) || abortSignal.isCancelled) return;
      _handleError(err, requestId);
    }
  }

  void _handleError(Object err, int requestId) {
    if (!isCurrentRequest(requestId) || _error != null) return;
    activeRequestId = null;
    _activeAbortSignal = null;
    unawaited(_activeSubscription?.cancel());
    _activeSubscription = null;
    unawaited(_errorSubscription?.cancel());
    _errorSubscription = null;
    _error = err;
    _isLoading = false;
    _isStreaming = false;
    notifyTerminalListeners(statusChanged: true);
    try {
      final result = onError?.call(err);
      if (result is Future<void>) unawaited(result.catchError((_) {}));
    } catch (_) {}
  }

  /// Ends the running answer and keeps its text. [onFinish] is not called.
  Future<void> stop() async {
    if (isDisposed) return;
    final generation = nextRequestId;
    await _cancelActiveRequest();
    if (isDisposed || generation != nextRequestId) return;
    _isLoading = false;
    _isStreaming = false;
    notifyTerminalListeners(statusChanged: true);
  }

  /// Ends the running answer, and removes the text, the usage and the error.
  void clear() {
    if (isDisposed) return;
    _cancelActiveRequestSync();
    _completion = '';
    _error = null;
    _lastUsage = null;
    _isLoading = false;
    _isStreaming = false;
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  @override
  void dispose() {
    isDisposed = true;
    _cancelActiveRequestSync();
    super.dispose();
  }
}
