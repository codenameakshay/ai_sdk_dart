import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

const _delay = Duration(milliseconds: 40);

void main() {
  group('delay', () {
    test('comes before a generated answer', () async {
      final watch = Stopwatch()..start();
      final result = await generateText(
        model: MockLanguageModelV4(response: [mockText('Hi')], delay: _delay),
        prompt: 'p',
      );
      expect(result.text, 'Hi');
      expect(watch.elapsed, greaterThanOrEqualTo(_delay));
    });

    test('comes before each part of a streamed answer', () async {
      final watch = Stopwatch()..start();
      final times = <Duration>[];
      final result = await streamText(
        model: MockLanguageModelV4(
          response: [mockText('a'), mockText('b'), mockText('c')],
          delay: _delay,
        ),
        prompt: 'p',
      );
      final texts = await result.textStream.map((text) {
        times.add(watch.elapsed);
        return text;
      }).toList();
      expect(texts, ['a', 'b', 'c']);
      for (var i = 0; i < 3; i++) {
        expect(times[i], greaterThanOrEqualTo(_delay * (i + 1)));
      }
    });

    test('a cancel ends a generated answer during the delay', () async {
      final stop = CancellationToken();
      Timer(const Duration(milliseconds: 10), stop.cancel);
      await expectLater(
        generateText(
          model: MockLanguageModelV4(
            response: [mockText('Hi')],
            delay: const Duration(minutes: 1),
          ),
          prompt: 'p',
          abortSignal: stop,
        ),
        throwsA(isA<AiOperationCancelledError>()),
      );
    });

    test('a cancel keeps the parts that have arrived', () async {
      final stop = CancellationToken();
      final result = await streamText(
        model: MockLanguageModelV4(
          response: [mockText('a'), mockText('b')],
          delay: _delay,
        ),
        prompt: 'p',
        abortSignal: stop,
      );
      final texts = <String>[];
      result.textStream.listen((text) {
        texts.add(text);
        stop.cancel();
      }, onError: (_) {});
      await expectLater(result.text, throwsA(isA<AiOperationCancelledError>()));
      await Future<void>.delayed(_delay * 2);
      expect(texts, ['a']);
    });

    test('lets a time limit end the run', () async {
      final result = await streamText(
        model: MockLanguageModelV4(
          response: [mockText('a')],
          delay: const Duration(minutes: 1),
        ),
        prompt: 'p',
        timeout: const TimeoutConfiguration(
          firstChunk: Duration(milliseconds: 20),
        ),
      );
      await expectLater(result.text, throwsA(isA<TimeoutException>()));
    });

    test('comes before an error too', () async {
      final model = MockLanguageModelV4(
        doGenerateError: StateError('a'),
        doStreamError: StateError('b'),
        delay: _delay,
      );
      const options = LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(messages: []),
      );
      for (final call in [model.doGenerate, model.doStream]) {
        final watch = Stopwatch()..start();
        await expectLater(call(options), throwsStateError);
        expect(watch.elapsed, greaterThanOrEqualTo(_delay));
      }
    });

    test('keeps the order of the calls', () async {
      final model = MockLanguageModelV4(
        responses: [
          for (final text in ['1', '2', '3']) [mockText(text)],
        ],
        delay: _delay,
      );
      const prompt = LanguageModelV4Prompt(messages: []);
      final stop = CancellationToken();
      final cancelled = expectLater(
        model.doGenerate(
          LanguageModelV4CallOptions(prompt: prompt, abortSignal: stop),
        ),
        throwsA(isA<AiOperationCancelledError>()),
      );
      const options = LanguageModelV4CallOptions(prompt: prompt);
      final generated = model.doGenerate(options);
      final streamed = model.doStream(options);
      stop.cancel();
      await cancelled;
      expect(
        (await generated).content.single,
        isA<LanguageModelV4TextPart>().having((part) => part.text, 'text', '2'),
      );
      final parts = await (await streamed).stream.toList();
      expect(parts.whereType<StreamPartTextDelta>().single.delta, '3');
    });

    test('does not start for a run that is cancelled already', () async {
      final watch = Stopwatch()..start();
      await expectLater(
        MockLanguageModelV4(
          response: [mockText('a')],
          delay: const Duration(minutes: 1),
        ).doGenerate(
          LanguageModelV4CallOptions(
            prompt: const LanguageModelV4Prompt(messages: []),
            abortSignal: CancellationToken()..cancel(),
          ),
        ),
        throwsA(isA<AiOperationCancelledError>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('leaves no timer when nobody listens any more', () async {
      final timers = <Timer>[];
      await runZoned(
        () async {
          final model = MockLanguageModelV4(
            response: [mockText('a')],
            delay: const Duration(minutes: 1),
          );
          final result = await model.doStream(
            const LanguageModelV4CallOptions(
              prompt: LanguageModelV4Prompt(messages: []),
            ),
          );
          final subscription = result.stream.listen((_) {});
          await Future<void>.value();
          await subscription.cancel();
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
      expect(timers.where((timer) => timer.isActive), isEmpty);
    });
  });

  group('respond', () {
    MockLanguageModelV4 model() => MockLanguageModelV4(
      respond: (options) =>
          options.prompt.messages.last.role == LanguageModelV4Role.tool
          ? [mockText('It is sunny.')]
          : [
              mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'}),
            ],
    );
    final tools = {
      'getWeather': dynamicTool(execute: (input, options) async => 'Sunny'),
    };

    test('chooses the answer from the prompt, in any order', () async {
      final shared = model();
      final results = await Future.wait([
        for (var i = 0; i < 3; i++)
          generateText(model: shared, prompt: 'p', tools: tools, maxSteps: 3),
      ]);
      for (final result in results) {
        expect(result.text, 'It is sunny.');
        expect(
          result.steps.first.finishReason,
          LanguageModelV4FinishReason.toolCalls,
        );
        expect(
          result.steps.last.finishReason,
          LanguageModelV4FinishReason.stop,
        );
      }
      final streamed = await streamText(
        model: shared,
        prompt: 'p',
        tools: tools,
        maxSteps: 3,
      );
      expect(await streamed.text, 'It is sunny.');
    });

    test('is the only answer that is set', () {
      List<LanguageModelV4ContentPart> respond(LanguageModelV4CallOptions _) =>
          const [];
      expect(
        () => MockLanguageModelV4(respond: respond, response: [mockText('a')]),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => MockLanguageModelV4(
          respond: respond,
          responses: [
            [mockText('a')],
          ],
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
