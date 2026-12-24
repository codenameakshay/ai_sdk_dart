import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/src/core/retry_helper.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

const _busy = AiApiCallError('Busy', statusCode: 503, isRetryable: true);

void main() {
  tearDown(debugResetRetryHooksForTests);

  MockLanguageModelV4 busy() =>
      MockLanguageModelV4(doGenerateError: _busy, doStreamError: _busy);

  /// Cancels as soon as the run waits for its next try.
  CancellationToken cancelInWait({double random = 1}) {
    final stop = CancellationToken();
    debugConfigureRetryHooksForTests(
      randomDouble: () {
        // A wait of no time at all has to notice the cancel too.
        if (random == 0) stop.cancel();
        return random;
      },
      sleep: (_) {
        scheduleMicrotask(stop.cancel);
        return Completer<void>().future;
      },
    );
    return stop;
  }

  for (final random in [1.0, 0.0]) {
    test('generateText is cancelled during a wait ($random)', () async {
      final model = busy();
      await expectLater(
        generateText(
          model: model,
          prompt: 'p',
          abortSignal: cancelInWait(random: random),
        ),
        throwsA(isA<AiOperationCancelledError>()),
      );
      expect(model.generateCalls, hasLength(1));
    });

    test('streamText is cancelled during a wait ($random)', () async {
      final model = busy();
      final calls = <String>[];
      final result = await streamText(
        model: model,
        prompt: 'p',
        abortSignal: cancelInWait(random: random),
        onAbort: () => calls.add('abort'),
        onError: (error) => calls.add('${error.runtimeType}'),
      );
      final last = result.stream.handleError((_) {}).last;
      await expectLater(result.text, throwsA(isA<AiOperationCancelledError>()));
      expect(
        ((await last) as StreamTextErrorEvent).error,
        isA<AiOperationCancelledError>(),
      );
      expect(calls, ['abort', 'AiOperationCancelledError']);
      expect(model.streamCalls, hasLength(1));
    });
  }

  test('a time limit during a wait stays a time limit', () async {
    debugConfigureRetryHooksForTests(
      randomDouble: () => 1,
      sleep: (_) => Completer<void>().future,
    );
    await expectLater(
      generateText(
        model: busy(),
        prompt: 'p',
        abortSignal: CancellationToken(),
        timeout: const TimeoutConfiguration(total: Duration(milliseconds: 30)),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });
}
