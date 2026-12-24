import 'dart:async';

import 'package:ai_sdk_dart/src/core/retry_helper.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:test/test.dart';

class _ObservedToken extends CancellationToken {
  _ObservedToken() {
    _events = StreamController<void>.broadcast(
      onListen: () => attaches++,
      onCancel: () => detaches++,
    );
  }

  late final StreamController<void> _events;
  final _cancelled = Completer<void>();
  var cancelled = false;
  var attaches = 0;
  var detaches = 0;

  @override
  bool get isCancelled => cancelled;

  @override
  Future<void> get onCancelled => _cancelled.future;

  @override
  Stream<void> get cancellationEvents => _events.stream;

  @override
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _cancelled.complete();
    _events
      ..add(null)
      ..close();
  }
}

class _CancelOnListenSignal extends CancellationToken {
  final _cancelled = Completer<void>();
  var _listenCount = 0;
  late final StreamController<void> _events = StreamController<void>.broadcast(
    sync: true,
    onListen: () {
      _listenCount++;
      if (_listenCount == 2) {
        _isCancelled = true;
        _cancelled.complete();
        _events.add(null);
        unawaited(_events.close());
      }
    },
  );
  var _isCancelled = false;

  @override
  bool get isCancelled => _isCancelled;

  @override
  Future<void> get onCancelled => _cancelled.future;

  @override
  Stream<void> get cancellationEvents => _events.stream;
}

class _PassiveSignal extends CancellationToken {
  final _events = StreamController<void>.broadcast(sync: true);
  final _cancelled = Completer<void>();

  @override
  bool get isCancelled => false;

  @override
  Future<void> get onCancelled => _cancelled.future;

  @override
  Stream<void> get cancellationEvents => _events.stream;

  Future<void> close() => _events.close();
}

void main() {
  tearDown(debugResetRetryHooksForTests);

  test('retry reports timeout when a retry starts after its budget', () async {
    var elapsedCalls = 0;
    debugConfigureRetryHooksForTests(
      elapsed: () {
        elapsedCalls++;
        return elapsedCalls >= 3
            ? const Duration(milliseconds: 10)
            : Duration.zero;
      },
      sleep: (_) async {},
      randomDouble: () => 0,
    );

    await expectLater(
      withRetry<void>(
        maxRetries: 1,
        totalTimeout: const Duration(milliseconds: 10),
        stepTimeout: const Duration(milliseconds: 10),
        fn: (_) async {
          throw const AiApiCallError('retry', isRetryable: true);
        },
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test(
    'retry disposes a cancellation observer that fires during attach',
    () async {
      final signal = _CancelOnListenSignal();
      await expectLater(
        withRetry<void>(
          maxRetries: 1,
          totalTimeout: null,
          stepTimeout: null,
          abortSignal: signal,
          fn: (_) async {
            throw const AiApiCallError('retry', isRetryable: true);
          },
        ),
        throwsA(isA<AiOperationCancelledError>()),
      );
    },
  );

  test(
    'retry propagates a failing backoff and detaches its observer',
    () async {
      final signal = _PassiveSignal();
      final error = StateError('backoff failed');
      debugConfigureRetryHooksForTests(
        sleep: (_) => Future<void>.error(error),
        randomDouble: () => 1,
      );

      await expectLater(
        withRetry<void>(
          maxRetries: 1,
          totalTimeout: null,
          stepTimeout: null,
          abortSignal: signal,
          fn: (_) async {
            throw const AiApiCallError('retry', isRetryable: true);
          },
        ),
        throwsA(same(error)),
      );
      expect(signal._events.hasListener, isFalse);
      await signal.close();
    },
  );

  test('retry backoff detaches observers after repeated completion', () async {
    final token = _ObservedToken();
    addTearDown(token._events.close);
    debugConfigureRetryHooksForTests(
      sleep: (_) async {},
      randomDouble: () => 1,
    );

    for (var index = 0; index < 50; index++) {
      await expectLater(
        withRetry<void>(
          maxRetries: 1,
          totalTimeout: null,
          stepTimeout: null,
          abortSignal: token,
          fn: (_) async {
            throw const AiApiCallError('retry', isRetryable: true);
          },
        ),
        throwsA(isA<AiRetryError>()),
      );
      expect(token._events.hasListener, isFalse);
    }

    expect(token.attaches, greaterThan(50));
    expect(token.detaches, token.attaches);
  });

  test('a cancel during the wait leaves no timer behind', () async {
    final timers = <Timer>[];
    await runZoned(
      () async {
        final stop = CancellationToken();
        final retry = withRetry<void>(
          maxRetries: 1,
          totalTimeout: null,
          stepTimeout: null,
          abortSignal: stop,
          fn: (_) async => throw const AiApiCallError(
            'retry',
            isRetryable: true,
            responseHeaders: {'Retry-After': '60'},
          ),
        );
        final ended = expectLater(
          retry,
          throwsA(isA<AiOperationCancelledError>()),
        );
        await Future<void>.delayed(Duration.zero);
        stop.cancel();
        await ended;
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          timers.add(timer);
          return timer;
        },
      ),
    );
    expect(
      timers,
      hasLength(2),
      reason: 'The wait of this test, and the retry.',
    );
    expect(timers.where((timer) => timer.isActive), isEmpty);
  });

  test('retry backoff detaches observer when cancellation wins', () async {
    final token = _ObservedToken();
    addTearDown(token._events.close);
    final sleeping = Completer<void>();
    debugConfigureRetryHooksForTests(
      sleep: (_) => sleeping.future,
      randomDouble: () => 1,
    );

    final retry = withRetry<void>(
      maxRetries: 1,
      totalTimeout: null,
      stepTimeout: null,
      abortSignal: token,
      fn: (_) async {
        throw const AiApiCallError('retry', isRetryable: true);
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(token._events.hasListener, isTrue);
    token.cancel();

    await expectLater(retry, throwsA(isA<AiOperationCancelledError>()));
    await Future<void>.delayed(Duration.zero);
    expect(token._events.hasListener, isFalse);
    sleeping.complete();
  });
}
