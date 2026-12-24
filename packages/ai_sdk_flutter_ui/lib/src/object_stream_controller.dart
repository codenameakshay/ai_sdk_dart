import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'streaming_controller_base.dart';

/// Holds a JSON object for the UI while the model writes it.
///
/// With a [model] and a [schema], call [submit]:
///
/// ```dart
/// final book = ObjectStreamController<Map<String, dynamic>>(
///   model: model,
///   schema: jsonSchema(const {
///     'type': 'object',
///     'properties': {'title': {'type': 'string'}},
///   }),
/// );
/// await book.submit('Suggest a book.');
/// // Show book.value with a ListenableBuilder. It grows while the model writes.
/// // In State.dispose:
/// book.dispose();
/// ```
///
/// [T] can also be a class of your own, which the [schema] makes. For a stream
/// that does not come from [submit], use [bind]. This class is what `useObject`
/// is in the JavaScript AI SDK.
class ObjectStreamController<T> extends StreamingControllerBase {
  /// Creates a controller whose [value] is `initialValue`. The
  /// `notificationScheduler` is for tests: it decides when listeners hear about
  /// new values.
  ObjectStreamController({
    this.id,
    this.model,
    this.schema,
    T? initialValue,
    this.onFinish,
    this.onError,
    super.notificationScheduler,
  }) : _value = initialValue;

  /// Optional identifier for this controller.
  final String? id;

  /// Model used by [submit]. Required only when calling [submit];
  /// [bind] works without it.
  final LanguageModelV4? model;

  /// Describes the object for [submit] and makes a [T] of it. [bind] works
  /// without it. When [T] is a map, the schema checks the last value, but [value]
  /// stays the JSON.
  final Schema<T>? schema;

  /// Called when the stream has ended without an error, with the last value. It
  /// is null when there was none. Errors from the callback are ignored.
  final FutureOr<void> Function(T? value)? onFinish;

  /// Called when an error occurs.
  /// Errors from the callback are ignored after state is updated.
  final FutureOr<void> Function(Object error)? onError;

  /// Notifies when loading/streaming/error state changes.
  @override
  Listenable get statusListenable => super.statusListenable;

  /// Notifies when [value] changes.
  @override
  Listenable get contentListenable => super.contentListenable;

  T? _value;

  /// The latest value, or null. It stays after [stop] and after an error, until
  /// the next [submit], [bind] or [clear].
  T? get value => _value;

  Object? _error;

  /// What made the last run fail, or null.
  Object? get error => _error;

  bool _isLoading = false;

  /// True from [submit] or [bind] until the stream ends, is stopped or fails.
  bool get isLoading => _isLoading;

  bool _isStreaming = false;

  /// True from the first value until the stream ends, is stopped or fails.
  bool get isStreaming => _isStreaming;

  StreamSubscription<T>? _subscription;
  CancellationToken? _activeAbortSignal;

  void _cancelActiveRequestSync() {
    activeRequestId = null;
    _activeAbortSignal?.cancel();
    _activeAbortSignal = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  Future<void> _cancelActiveRequest() async {
    activeRequestId = null;
    _activeAbortSignal?.cancel();
    _activeAbortSignal = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }

  int _beginRequest({required bool clearValue}) {
    _cancelActiveRequestSync();
    final requestId = ++nextRequestId;
    activeRequestId = requestId;
    _activeAbortSignal = CancellationToken();
    if (clearValue) _value = null;
    _error = null;
    _isLoading = true;
    _isStreaming = false;
    notifyListenersSafely(immediate: true, status: true, content: clearValue);
    return requestId;
  }

  void _listenToStream(Stream<T> stream, int requestId) {
    _subscription = stream.listen(
      (event) {
        if (!isCurrentRequest(requestId)) return;
        final wasStreaming = _isStreaming;
        _value = event;
        _isStreaming = true;
        notifyListenersSafely(
          immediate: wasStreaming ? false : true,
          status: !wasStreaming,
          content: true,
        );
      },
      onDone: () {
        if (!isCurrentRequest(requestId)) return;
        activeRequestId = null;
        _activeAbortSignal = null;
        _subscription = null;
        _isLoading = false;
        _isStreaming = false;
        notifyListenersSafely(immediate: true, status: true, content: true);
        try {
          final result = onFinish?.call(_value);
          if (result is Future<void>) unawaited(result.catchError((_) {}));
        } catch (_) {}
      },
      onError: (Object err) {
        if (!isCurrentRequest(requestId)) return;
        activeRequestId = null;
        _activeAbortSignal = null;
        _subscription = null;
        _error = err;
        _isLoading = false;
        _isStreaming = false;
        notifyTerminalListeners(statusChanged: true);
        try {
          final result = onError?.call(err);
          if (result is Future<void>) unawaited(result.catchError((_) {}));
        } catch (_) {}
      },
      cancelOnError: true,
    );
  }

  /// Asks the [model] for an object and puts each part of it in [value].
  ///
  /// The future completes when the answer has started, not when it is complete.
  /// Listen to the controller, or use [onFinish]. A failure of the model shows
  /// in [error].
  ///
  /// When [T] is a map, each part is the JSON so far. For another type, the
  /// [schema] converts it, and a part that it cannot convert yet is left out.
  ///
  /// Throws a [StateError] when [model] or [schema] is null.
  Future<void> submit(String prompt) async {
    if (isDisposed) return;
    final model = this.model;
    final schema = this.schema;
    if (model == null || schema == null) {
      throw StateError(
        'ObjectStreamController.submit requires both `model` and `schema` to '
        'be provided to the constructor. Either pass them, or build the '
        'stream yourself and call bind().',
      );
    }

    final requestId = _beginRequest(clearValue: true);
    final abortSignal = _activeAbortSignal!;

    try {
      final result = await streamText<T>(
        model: model,
        prompt: prompt,
        output: Output.object(schema: schema),
        abortSignal: abortSignal,
      );
      if (!isCurrentRequest(requestId)) return;
      _listenToStream(_valuesOf(result, schema), requestId);
    } catch (err) {
      if (!isCurrentRequest(requestId) || abortSignal.isCancelled) return;
      activeRequestId = null;
      _activeAbortSignal = null;
      _error = err;
      _isLoading = false;
      _isStreaming = false;
      notifyTerminalListeners(statusChanged: true);
      try {
        final result = onError?.call(err);
        if (result is Future<void>) unawaited(result.catchError((_) {}));
      } catch (_) {}
    }
  }

  /// The parts of the answer as values of [T]. The last part is the whole JSON.
  static Stream<T> _valuesOf<T>(StreamTextResult<T> result, Schema<T> schema) {
    // A map stays the JSON as the model wrote it.
    if (const <String, dynamic>{} is T) {
      return result.partialOutputStream.map((value) => value as T);
    }
    var isConverted = false;
    return result.partialOutputStream.transform(
      StreamTransformer.fromHandlers(
        handleData: (part, sink) {
          try {
            sink.add(schema.fromJson(part! as Map<String, dynamic>));
            isConverted = true;
          } catch (_) {
            // Something that the schema needs has not arrived yet. When it
            // never arrives, the run fails.
            isConverted = false;
          }
        },
        handleDone: (sink) async {
          // A part cannot be changed, so a conversion that sorts a list in
          // place fails for each one. It works for the output of the run.
          try {
            if (!isConverted) sink.add(await result.output);
          } catch (error, stackTrace) {
            sink.addError(error, stackTrace);
          }
          sink.close();
        },
      ),
    );
  }

  /// Shows the values of a [stream] of your own. Each one replaces the one
  /// before it.
  ///
  /// A stream that was bound before is cancelled, and [value] starts at null.
  /// The future completes at once.
  Future<void> bind(Stream<T> stream) async {
    if (isDisposed) return;
    final requestId = _beginRequest(clearValue: true);
    _listenToStream(stream, requestId);
  }

  /// Stops listening, ends a run of [submit], and keeps the [value]. [onFinish]
  /// is not called.
  Future<void> stop() async {
    if (isDisposed) return;
    final generation = nextRequestId;
    await _cancelActiveRequest();
    if (isDisposed || generation != nextRequestId) return;
    _isLoading = false;
    _isStreaming = false;
    notifyTerminalListeners(statusChanged: true);
  }

  /// Ends the run, and removes the [value] and the [error]. The `initialValue`
  /// does not come back.
  void clear() {
    if (isDisposed) return;
    _cancelActiveRequestSync();
    _value = null;
    _error = null;
    _isLoading = false;
    _isStreaming = false;
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  /// The same as [clear].
  void reset() => clear();

  @override
  void dispose() {
    isDisposed = true;
    _cancelActiveRequestSync();
    super.dispose();
  }
}
