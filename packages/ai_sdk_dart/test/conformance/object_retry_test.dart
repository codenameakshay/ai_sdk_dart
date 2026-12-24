import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/src/core/retry_helper.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

const _busy = AiApiCallError(
  'Overloaded',
  statusCode: 529,
  isRetryable: true,
  responseBody: 'private',
);

/// Fails the first [failures] requests with [error].
class _Flaky extends MockLanguageModelV4 {
  _Flaky(this.failures, {this.error = _busy, String answer = '{"n":1}'})
    : super(response: [mockText(answer)]);

  final int failures;
  final Object error;
  var requests = 0;

  void _count() {
    if (requests++ < failures) throw error;
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    _count();
    return super.doGenerate(options);
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    _count();
    return super.doStream(options);
  }
}

/// Sends a part of the answer and then fails.
class _Breaks extends _Flaky {
  _Breaks() : super(0);

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    _count();
    return LanguageModelV4StreamResult(
      stream: Stream.fromIterable(const [
        StreamPartTextStart(id: '1'),
        StreamPartTextDelta(id: '1', delta: '{"n":'),
        StreamPartError(error: _busy),
      ]),
    );
  }
}

typedef _Ask =
    Future<Object?> Function(
      LanguageModelV4 model, {
      int? maxRetries,
      Duration? timeout,
      CancellationToken? abortSignal,
    });

void main() {
  final schema = Schema<int>(
    jsonSchema: const {'type': 'object'},
    fromJson: (json) => json['n'] as int,
  );
  final delays = <Duration>[];

  setUp(() {
    delays.clear();
    debugConfigureRetryHooksForTests(
      sleep: (delay) async => delays.add(delay),
      randomDouble: () => 1,
    );
  });
  tearDown(debugResetRetryHooksForTests);

  Future<Object?> generate(
    LanguageModelV4 model, {
    int? maxRetries,
    Duration? timeout,
    CancellationToken? abortSignal,
  }) async => (await generateObject(
    model: model,
    schema: schema,
    prompt: 'p',
    maxRetries: maxRetries ?? 2,
    timeout: timeout,
    abortSignal: abortSignal,
  )).object;

  Future<Object?> stream(
    LanguageModelV4 model, {
    int? maxRetries,
    Duration? timeout,
    CancellationToken? abortSignal,
  }) async => (await streamObject(
    model: model,
    schema: schema,
    prompt: 'p',
    maxRetries: maxRetries ?? 2,
    timeout: timeout,
    abortSignal: abortSignal,
  )).object;

  for (final (name, ask) in <(String, _Ask)>[
    ('generateObject', generate),
    ('streamObject', stream),
  ]) {
    group(name, () {
      test('tries a failed request again', () async {
        final model = _Flaky(2);
        expect(await ask(model), 1);
        expect(model.requests, 3);
        expect(delays, hasLength(2));
      });

      test('gives an AiRetryError after the last try', () async {
        final model = _Flaky(9);
        final error = await _errorOf(ask(model));
        expect(error, isA<AiRetryError>());
        error as AiRetryError;
        expect(error.attempts, 3);
        final last = error.lastError as AiApiCallError;
        expect(last.statusCode, 529);
        expect(last.responseBody, isNull, reason: 'Bodies stay private.');
        expect(model.requests, 3);
      });

      test('makes one request with maxRetries 0', () async {
        final model = _Flaky(9);
        expect(await _errorOf(ask(model, maxRetries: 0)), isA<AiRetryError>());
        expect(model.requests, 1);
      });

      test('does not try again after a request that cannot work', () async {
        final model = _Flaky(
          9,
          error: const AiApiCallError('No access', statusCode: 401),
        );
        expect(await _errorOf(ask(model)), isA<AiApiCallError>());
        expect(model.requests, 1);
      });

      test('does not ask again when the schema refuses the answer', () async {
        final model = _Flaky(0, answer: '{"n":"x"}');
        expect(await _errorOf(ask(model)), isNotNull);
        expect(model.requests, 1);
      });

      test('a cancel ends the wait for the next try', () async {
        final stop = CancellationToken();
        debugConfigureRetryHooksForTests(
          sleep: (_) {
            scheduleMicrotask(stop.cancel);
            return Completer<void>().future;
          },
        );
        final model = _Flaky(9);
        expect(
          await _errorOf(ask(model, abortSignal: stop)),
          isA<AiOperationCancelledError>(),
        );
        expect(model.requests, 1);
      });

      test('sends nothing before the time of Retry-After', () async {
        // The clock stands still, as if the timer had ended a little early.
        debugConfigureRetryHooksForTests(elapsed: () => Duration.zero);
        final model = _Flaky(
          9,
          error: const AiApiCallError(
            'Overloaded',
            isRetryable: true,
            responseHeaders: {'Retry-After': '60'},
          ),
        );
        expect(
          await _errorOf(ask(model, timeout: const Duration(seconds: 1))),
          isA<TimeoutException>(),
        );
        expect(delays, [const Duration(seconds: 1)]);
        expect(model.requests, 1);
      });

      test('the timeout covers all tries', () async {
        debugConfigureRetryHooksForTests(
          sleep: (_) => Completer<void>().future,
        );
        final model = _Flaky(9);
        expect(
          await _errorOf(ask(model, timeout: const Duration(milliseconds: 40))),
          isA<TimeoutException>(),
        );
        expect(model.requests, 1);
      });
    });
  }

  test('streamObject does not start again after a part has arrived', () async {
    final model = _Breaks();
    final result = await streamObject(
      model: model,
      schema: schema,
      prompt: 'p',
    );
    expect(await _errorOf(result.object), isA<AiApiCallError>());
    expect(model.requests, 1);
  });
}

Future<Object?> _errorOf(Future<Object?> future) async {
  try {
    await future;
    return null;
  } catch (error) {
    return error;
  }
}
