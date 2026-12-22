import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The frames of one question, without the signed metadata.
Future<List<Map<String, dynamic>>> _frames(
  LanguageModelV4 model, {
  ToolSet tools = const {},
  int maxToolConcurrency = 1,
  Map<String, Object?>? Function(StreamTextEvent event)? messageMetadata,
}) async {
  final response =
      await handlerFor(
        model,
        tools: tools,
        maxToolConcurrency: maxToolConcurrency,
        messageMetadata: messageMetadata,
      ).handle(
        jsonRequest({
          'messages': [userMessage('Hi')],
        }),
      );
  expect(response.statusCode, 200);
  return [
    for (final frame in await framesOf(response))
      {
        for (final MapEntry(:key, :value) in frame.entries)
          if (key != 'providerMetadata') key: value,
      },
  ];
}

void main() {
  test('a text answer has the protocol headers and frame order', () async {
    final response =
        await handlerFor(
          ScriptedModel([
            [...textParts('Hello'), finishStop],
          ]),
        ).handle(
          jsonRequest({
            'messages': [userMessage('Hi')],
          }),
        );
    expect(response.headers, {
      'content-type': 'text/event-stream',
      'cache-control': 'no-cache',
      'x-vercel-ai-ui-message-stream': 'v1',
      'x-accel-buffering': 'no',
    });
    final frames = await framesOf(response);
    expect(frames.map((frame) => frame['type']), [
      'start',
      'start-step',
      'text-start',
      'text-delta',
      'text-end',
      'finish-step',
      'finish',
    ]);
    expect(frames.first['messageId'], startsWith('msg-'));
    expect(frames.last['finishReason'], 'stop');
  });

  test('parallel tools over two steps keep their order and ids', () async {
    final slow = Completer<void>();
    final frames = await _frames(
      ScriptedModel([
        [
          ...textParts('Looking.'),
          ...callParts('c1', 'slow', {'q': 1}),
          ...callParts('c2', 'fast', {'q': 2}),
          finishTools,
        ],
        // The provider uses the same text id again.
        [...textParts('Done.'), finishStop],
      ]),
      maxToolConcurrency: 2,
      tools: {
        'slow': simpleTool((_) async {
          await slow.future;
          return {'n': 1};
        }),
        'fast': simpleTool((_) {
          slow.complete();
          return {'n': 2};
        }),
      },
    );
    expect(frames.skip(1), [
      {'type': 'start-step'},
      {'type': 'text-start', 'id': 'text-0-0'},
      {'type': 'text-delta', 'id': 'text-0-0', 'delta': 'Looking.'},
      {'type': 'text-end', 'id': 'text-0-0'},
      {'type': 'tool-input-start', 'toolCallId': 'c1', 'toolName': 'slow'},
      {
        'type': 'tool-input-delta',
        'toolCallId': 'c1',
        'inputTextDelta': '{"q":1}',
      },
      {
        'type': 'tool-input-available',
        'toolCallId': 'c1',
        'toolName': 'slow',
        'input': {'q': 1},
      },
      {'type': 'tool-input-start', 'toolCallId': 'c2', 'toolName': 'fast'},
      {
        'type': 'tool-input-delta',
        'toolCallId': 'c2',
        'inputTextDelta': '{"q":2}',
      },
      {
        'type': 'tool-input-available',
        'toolCallId': 'c2',
        'toolName': 'fast',
        'input': {'q': 2},
      },
      {
        'type': 'tool-output-available',
        'toolCallId': 'c1',
        'output': {'n': 1},
      },
      {
        'type': 'tool-output-available',
        'toolCallId': 'c2',
        'output': {'n': 2},
      },
      {'type': 'finish-step'},
      {'type': 'start-step'},
      {'type': 'text-start', 'id': 'text-1-1'},
      {'type': 'text-delta', 'id': 'text-1-1', 'delta': 'Done.'},
      {'type': 'text-end', 'id': 'text-1-1'},
      {'type': 'finish-step'},
      {'type': 'finish', 'finishReason': 'stop'},
    ]);
  });

  test('text and reasoning may use the same provider id', () async {
    final frames = await _frames(
      ScriptedModel([
        [
          const StreamPartReasoningStart(id: '0'),
          const StreamPartReasoningDelta(id: '0', delta: 'Hm'),
          const StreamPartTextStart(id: '0'),
          const StreamPartTextDelta(id: '0', delta: 'Hi'),
          const StreamPartReasoningEnd(id: '0'),
          const StreamPartTextEnd(id: '0'),
          finishStop,
        ],
      ]),
    );
    expect(
      frames.where((frame) => frame.containsKey('id')).map((f) => f['id']),
      [
        'reasoning-0-0',
        'reasoning-0-0',
        'text-0-1',
        'text-0-1',
        'reasoning-0-0',
        'text-0-1',
      ],
    );
  });

  test(
    'parts that the provider leaves open or unannounced are fixed',
    () async {
      final frames = await _frames(
        ScriptedModel([
          [
            const StreamPartReasoningEnd(id: 'r'),
            const StreamPartReasoningDelta(id: 'r2', delta: 'Hm'),
            const StreamPartTextDelta(id: 't', delta: 'Hi'),
            const StreamPartTextDelta(id: 't', delta: ''),
            // Neither a start nor an end for this input.
            const StreamPartToolInputDelta(id: 'c1', delta: '{}'),
            const StreamPartToolCall(
              toolCall: LanguageModelV4ToolCallPart(
                toolCallId: 'c1',
                toolName: 'now',
                input: <String, dynamic>{},
              ),
            ),
          ],
          [const StreamPartTextEnd(id: 'x'), finishStop],
        ]),
        tools: {'now': simpleTool((_) => 'noon')},
      );
      expect(frames.map((frame) => frame['type']), [
        'start',
        'start-step',
        'reasoning-start',
        'reasoning-end',
        'reasoning-start',
        'reasoning-delta',
        'text-start',
        'text-delta',
        'reasoning-end',
        'tool-input-available',
        'tool-output-available',
        'text-end',
        'finish-step',
        'start-step',
        'finish-step',
        'finish',
      ]);
    },
  );

  test('a tool that streams shows its earlier values', () async {
    final frames = await _frames(
      ScriptedModel([
        [...callParts('c1', 'count', {}), finishTools],
        [finishStop],
      ]),
      tools: {
        'count': simpleTool(
          (_) => Stream.fromIterable([
            {'n': 1},
            {'n': 2},
          ]),
        ),
      },
    );
    expect(frames.where((f) => f['type'] == 'tool-output-available'), [
      {
        'type': 'tool-output-available',
        'toolCallId': 'c1',
        'output': {'n': 1},
        'preliminary': true,
      },
      {
        'type': 'tool-output-available',
        'toolCallId': 'c1',
        'output': {'n': 2},
      },
    ]);
  });

  test('a provider may reuse a call id in the next step', () async {
    var runs = 0;
    final frames = await _frames(
      ScriptedModel([
        [...callParts('call_0', 'next', {}), finishTools],
        [...callParts('call_0', 'next', {}), finishTools],
        [...textParts('Done.'), finishStop],
      ]),
      tools: {'next': simpleTool((_) => 'run ${++runs}')},
    );
    expect(frames.map((frame) => frame['output']).nonNulls, ['run 1', 'run 2']);
    // The clients key a call by its id, so each one needs its own there.
    for (final type in [
      'tool-input-start',
      'tool-input-delta',
      'tool-input-available',
      'tool-output-available',
    ]) {
      expect(
        frames.where((f) => f['type'] == type).map((f) => f['toolCallId']),
        ['call_0', 'call_0#2'],
        reason: type,
      );
    }
  });

  test(
    'an id that the client holds from a cut-off call is not reused',
    () async {
      final response =
          await handlerFor(
            ScriptedModel([
              [...callParts('call_0', 'next', {}), finishTools],
              [...textParts('Done.'), finishStop],
            ]),
            tools: {'next': simpleTool((_) => 'ok')},
          ).handle(
            jsonRequest({
              'messages': [
                userMessage('Go'),
                {
                  'id': 'a1',
                  'role': 'assistant',
                  'parts': [
                    // The `ai` client sends back a call whose input never ended.
                    {
                      'type': 'tool-next',
                      'toolCallId': 'call_0',
                      'state': 'input-streaming',
                    },
                  ],
                },
                userMessage('Again', id: 'u2'),
              ],
            }),
          );
      expect(
        (await framesOf(response)).map((frame) => frame['toolCallId']).nonNulls,
        everyElement('call_0#2'),
      );
    },
  );

  test('a provider result without its call is left out', () async {
    final frames = await _frames(
      ScriptedModel([
        [
          for (final isError in [false, true])
            StreamPartToolResult(
              toolResult: LanguageModelV4ToolResultPart(
                toolCallId: 'lost-$isError',
                toolName: 'web_search',
                output: const ToolResultOutputText('x'),
                isError: isError,
              ),
            ),
          ...textParts('Hi'),
          finishStop,
        ],
      ]),
    );
    expect(
      frames.map((frame) => frame['type']),
      isNot(contains(startsWith('tool-'))),
    );
    expect(frames.last['finishReason'], 'stop');
  });

  test('dynamic tools are marked', () async {
    final frames = await _frames(
      ScriptedModel([
        [...callParts('c1', 'any', {}), finishTools],
        [finishStop],
      ]),
      tools: {'any': dynamicTool<Object?>(execute: (_, _) async => 'ok')},
    );
    expect(
      frames
          .where((frame) => frame['dynamic'] == true)
          .map((frame) => frame['type']),
      ['tool-input-start', 'tool-input-available', 'tool-output-available'],
    );
  });

  test('metadata travels while the run goes on and with its end', () async {
    final frames = await _frames(
      ScriptedModel([
        [
          ...textParts('Hi'),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.length,
            usage: LanguageModelV4Usage(
              outputTokens: LanguageModelV4OutputTokenUsage(total: 7),
            ),
          ),
        ],
      ]),
      messageMetadata: (event) => switch (event) {
        StreamTextStartEvent() => {'model': 'scripted'},
        StreamTextFinishEvent(:final usage) => {
          'tokens': usage?.outputTokens.total,
        },
        _ => null,
      },
    );
    expect(frames[1], {
      'type': 'message-metadata',
      'messageMetadata': {'model': 'scripted'},
    });
    expect(frames.last, {
      'type': 'finish',
      'finishReason': 'length',
      'messageMetadata': {'tokens': 7},
    });
  });

  for (final (reason, wire) in [
    (LanguageModelV4FinishReason.contentFilter, 'content-filter'),
    (LanguageModelV4FinishReason.toolCalls, 'tool-calls'),
    (LanguageModelV4FinishReason.error, 'error'),
    (LanguageModelV4FinishReason.other, 'other'),
    (LanguageModelV4FinishReason.unknown, 'other'),
  ]) {
    test('the finish reason ${reason.name} is sent as $wire', () async {
      final frames = await _frames(
        ScriptedModel([
          [StreamPartFinish(finishReason: reason)],
        ]),
      );
      expect(frames.last['finishReason'], wire);
    });
  }

  test('a ToolLoopAgent can be the run', () async {
    final agent = ToolLoopAgent(
      model: ScriptedModel([
        [...textParts('From the agent'), finishStop],
      ]),
    );
    final handler = ChatHandler(
      secret: secret,
      authenticate: (_) => 'user-1',
      run: (turn) =>
          agent.stream(messages: turn.messages, abortSignal: turn.abortSignal),
    );
    final frames = await framesOf(
      await handler.handle(
        jsonRequest({
          'messages': [userMessage('Hi')],
        }),
      ),
    );
    expect(frames.map((frame) => frame['delta']).nonNulls, ['From the agent']);
  });
}
