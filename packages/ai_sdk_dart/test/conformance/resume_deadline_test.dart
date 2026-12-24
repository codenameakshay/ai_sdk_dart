import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

/// Records the timers of the run. Nothing here waits for one.
void main() {
  const total = Duration(hours: 1);
  late List<(Duration, Timer)> timers;

  Future<StreamTextResult<dynamic>> resume(CancellationToken stop) async {
    final tools = {
      'save': dynamicTool(
        approvalPolicy: ToolApprovalPolicy.always,
        execute: (input, options) async => 'saved',
      ),
    };
    final paused = await generateText(
      model: MockLanguageModelV4(
        response: [mockToolCall(toolName: 'save', input: {})],
      ),
      prompt: 'p',
      tools: tools,
    );
    final replay = ToolApprovalReplay.fromResponse(paused.responseMessages);
    return ToolLoopAgent(
      model: MockLanguageModelV4(
        response: [mockText('Done.')],
        delay: const Duration(days: 1),
      ),
      tools: tools,
    ).resume(
      replay: replay,
      toolApprovalResponses: [replay.requests.single.answer(approved: true)],
      timeout: const TimeoutConfiguration(total: total),
      abortSignal: stop,
    );
  }

  Future<void> recorded(Future<void> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        final timer = parent.createTimer(zone, duration, callback);
        timers.add((duration, timer));
        return timer;
      },
    ),
  );

  setUp(() => timers = []);

  // With two timers for one deadline, the error depends on which ends first.
  test('one timer watches the total time once the model is asked', () async {
    await recorded(() async {
      final stop = CancellationToken();
      final result = await resume(stop);
      final deadlines = [
        for (final (duration, timer) in timers)
          if (duration > const Duration(minutes: 59) && duration <= total)
            timer,
      ];
      expect(deadlines, hasLength(2), reason: 'The tools, then the model.');
      expect(deadlines.first.isActive, isFalse);
      expect(deadlines.last.isActive, isTrue);
      stop.cancel();
      await expectLater(result.text, throwsA(isA<AiOperationCancelledError>()));
    });
  });

  test('a cancel of the caller still ends the resumed run', () async {
    await recorded(() async {
      final stop = CancellationToken();
      final result = await resume(stop);
      stop.cancel();
      await expectLater(result.text, throwsA(isA<AiOperationCancelledError>()));
      await pumpEventQueue();
      expect(timers.where((entry) => entry.$2.isActive), isEmpty);
    });
  });
}
