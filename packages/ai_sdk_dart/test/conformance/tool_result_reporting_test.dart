import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

Tool<Map<String, dynamic>, Object?> _tool(
  FutureOr<Object?> Function() execute,
) => tool(
  inputSchema: jsonSchema({'type': 'object'}),
  execute: (_, _) async => execute(),
);

MockLanguageModelV4 _model(List<String> names) => MockLanguageModelV4(
  responses: [
    [
      for (final name in names)
        mockToolCall(toolName: name, toolCallId: name, input: const {}),
    ],
    [mockText('done')],
  ],
);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

/// The final results and errors in [events], by call id.
List<String> _reports(List<StreamTextEvent> events) => [
  for (final event in events)
    if (event case StreamTextToolResultEvent(
      :final toolResult,
      preliminary: false,
    ))
      toolResult.toolCallId
    else if (event case StreamTextToolErrorEvent(:final toolCallId))
      'error $toolCallId',
];

void main() {
  group('a tool result event', () {
    test('arrives while a later tool of the step still runs', () async {
      final slow = Completer<String>();
      final result = await streamText(
        model: _model(['a', 'b']),
        prompt: 'go',
        maxSteps: 2,
        tools: {'a': _tool(() => 'A'), 'b': _tool(() => slow.future)},
      );
      final events = <StreamTextEvent>[];
      final done = result.stream.forEach(events.add);
      await _settle();
      expect(_reports(events), ['a']);

      slow.complete('B');
      await done;
      expect(_reports(events), ['a', 'b']);
    });

    test('waits for an earlier call that is still running', () async {
      final first = Completer<String>();
      final result = await streamText(
        model: _model(['a', 'b']),
        prompt: 'go',
        maxSteps: 2,
        maxToolConcurrency: 2,
        tools: {'a': _tool(() => first.future), 'b': _tool(() => 'B')},
      );
      final events = <StreamTextEvent>[];
      final done = result.stream.forEach(events.add);
      await _settle();
      expect(_reports(events), isEmpty);

      first.complete('A');
      await done;
      expect(_reports(events), ['a', 'b']);
    });

    test('comes once when another tool of the step times out', () async {
      final unhandled = <Object>[];
      final reports = await runZonedGuarded(() async {
        final result = await streamText(
          model: _model(['a', 'b', 'c']),
          prompt: 'go',
          maxSteps: 2,
          maxToolConcurrency: 3,
          timeout: const TimeoutConfiguration(
            tools: {'b': Duration(milliseconds: 20)},
          ),
          tools: {
            'a': _tool(() => 'A'),
            'b': _tool(() => Completer<String>().future),
            'c': _tool(() => 'C'),
          },
        );
        final events = <StreamTextEvent>[];
        await expectLater(
          result.stream.forEach(events.add),
          throwsA(isA<TimeoutException>()),
        );
        await _settle();
        return _reports(events);
      }, (error, _) => unhandled.add(error));
      expect(reports, ['a', 'c']);
      expect(unhandled, isEmpty);
    });

    test('comes once when the run is cancelled halfway', () async {
      final unhandled = <Object>[];
      final late = Completer<String>();
      final reports = await runZonedGuarded(() async {
        final signal = CancellationToken();
        final result = await streamText(
          model: _model(['a', 'b', 'c']),
          prompt: 'go',
          maxSteps: 2,
          abortSignal: signal,
          tools: {
            'a': _tool(() => 'A'),
            'b': _tool(() => late.future),
            'c': _tool(() => 'C'),
          },
        );
        final events = <StreamTextEvent>[];
        final done = expectLater(
          result.stream.forEach(events.add),
          throwsA(isA<AiOperationCancelledError>()),
        );
        await _settle();
        signal.cancel();
        await done;
        // The tool does not listen to the signal and finishes anyway.
        late.complete('B');
        await _settle();
        return _reports(events);
      }, (error, _) => unhandled.add(error));
      expect(reports, ['a']);
      expect(unhandled, isEmpty);
    });

    test('that makes onChunk throw ends the run with that error', () async {
      final result = await streamText(
        model: _model(['a', 'b']),
        prompt: 'go',
        maxSteps: 2,
        tools: {'a': _tool(() => 'A'), 'b': _tool(() => 'B')},
        onChunk: (chunk) {
          if (chunk is StreamTextToolResultChunk) throw StateError('ui');
        },
      );
      await expectLater(
        result.stream.drain<void>(),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('onToolExecutionEnd', () {
    for (final streaming in [false, true]) {
      final mode = streaming ? 'streamText' : 'generateText';

      Future<List<LanguageModelV4ToolResultPart?>> run(
        Tool<dynamic, dynamic> tool, {
        TimeoutConfiguration? timeout,
      }) async {
        final results = <LanguageModelV4ToolResultPart?>[];
        void onEnd(GenerateTextExperimentalToolCallFinishEvent event) =>
            results.add(event.toolResult);
        try {
          if (streaming) {
            final result = await streamText(
              model: _model(['a']),
              prompt: 'go',
              maxSteps: 2,
              timeout: timeout,
              tools: {'a': tool},
              onToolExecutionEnd: onEnd,
            );
            await result.stream.drain<void>();
          } else {
            await generateText(
              model: _model(['a']),
              prompt: 'go',
              maxSteps: 2,
              timeout: timeout,
              tools: {'a': tool},
              onToolExecutionEnd: onEnd,
            );
          }
        } on TimeoutException {
          // The run fails, and the callback has still been called.
        }
        return results;
      }

      test('has the result that the model gets, in $mode', () async {
        final result = (await run(_tool(() => {'n': 1}))).single!;
        expect((result.output as ToolResultOutputText).text, '{"n":1}');
        expect((result.toolCallId, result.isError), ('a', false));
      });

      test('has the error text of a tool that throws, in $mode', () async {
        final result = (await run(
          _tool(() => throw StateError('full')),
        )).single!;
        expect((result.output as ToolResultOutputText).text, contains('full'));
        expect(result.isError, isTrue);
      });

      test('has no result for a tool that timed out, in $mode', () async {
        final results = await run(
          _tool(() => Completer<String>().future),
          timeout: const TimeoutConfiguration(tool: Duration(milliseconds: 5)),
        );
        expect(results, [null]);
      });
    }
  });
}
