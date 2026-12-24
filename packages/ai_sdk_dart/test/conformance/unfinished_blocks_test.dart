import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'helpers/fake_models.dart';

const _finish = StreamPartFinish(
  finishReason: LanguageModelV4FinishReason.stop,
);

void main() {
  Future<StreamTextResult<Object?>> run(
    List<LanguageModelV4StreamPart> parts, {
    ToolSet tools = const {},
    StreamTextOnInputAvailable? onInputAvailable,
  }) => streamText(
    model: FakeStreamModel([...parts, _finish]),
    prompt: 'p',
    tools: tools,
    onInputAvailable: onInputAvailable,
  );

  test('text has what textStream gave when a block never ends', () async {
    final result = await run(const [
      StreamPartTextStart(id: '1'),
      StreamPartTextDelta(id: '1', delta: 'Hello, '),
      StreamPartTextDelta(
        id: '1',
        delta: 'world',
        providerMetadata: {
          'fake': {'key': 'value'},
        },
      ),
    ]);
    final events = result.stream.toList();
    expect(await result.textStream.join(), 'Hello, world');
    expect(await result.text, 'Hello, world');
    final part = (await result.content).single as LanguageModelV4TextPart;
    expect(part.text, 'Hello, world');
    expect(part.providerOptions, {
      'fake': {'key': 'value'},
    });
    expect((await events).whereType<StreamTextTextEndEvent>(), hasLength(1));
    final history = (await result.response).messages.single.content.single;
    expect((history as LanguageModelV4TextPart).text, 'Hello, world');
  });

  test('text without a start part or an end part is kept', () async {
    final result = await run(const [
      StreamPartTextDelta(id: '1', delta: 'Hello'),
    ]);
    expect(await result.text, 'Hello');
  });

  test('a block that starts again keeps what it had', () async {
    final result = await run(const [
      StreamPartTextStart(id: '1'),
      StreamPartTextDelta(id: '1', delta: 'one '),
      StreamPartTextStart(id: '1'),
      StreamPartTextDelta(id: '1', delta: 'two'),
      StreamPartTextEnd(id: '1'),
    ]);
    final events = result.stream.toList();
    expect(await result.textStream.join(), 'one two');
    expect(await result.text, 'one two');
    expect((await events).whereType<StreamTextTextEndEvent>(), hasLength(2));
  });

  test('open text around open reasoning keeps its order', () async {
    final result = await run(const [
      StreamPartTextStart(id: 't'),
      StreamPartTextDelta(id: 't', delta: 'a'),
      StreamPartReasoningStart(id: 'r'),
      StreamPartReasoningDelta(id: 'r', delta: 'why'),
      StreamPartTextDelta(id: 't', delta: 'b'),
    ]);
    expect(await result.text, 'ab');
    expect(await result.reasoningText, 'why');
  });

  test('open blocks end in the order that clients know', () async {
    final result = await run(
      const [
        StreamPartTextDelta(id: 't', delta: 'a'),
        StreamPartReasoningDelta(id: 'r', delta: 'why'),
        StreamPartToolInputStart(id: 'c', toolName: 'echo'),
        StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'c',
            toolName: 'echo',
            input: {'a': 1},
          ),
        ),
      ],
      tools: {'echo': dynamicTool(execute: (input, options) async => input)},
    );
    final events = await result.stream.toList();
    expect(
      [
        for (final event in events)
          if (event
              case StreamTextToolInputEndEvent() ||
                  StreamTextReasoningEndEvent() ||
                  StreamTextToolResultEvent() ||
                  StreamTextTextEndEvent() ||
                  StreamTextFinishStepEvent())
            event.runtimeType,
      ],
      [
        StreamTextToolInputEndEvent,
        StreamTextReasoningEndEvent,
        StreamTextToolResultEvent,
        StreamTextTextEndEvent,
        StreamTextFinishStepEvent,
      ],
    );
  });

  test('an open block without text adds no empty part', () async {
    final result = await run(const [StreamPartTextStart(id: '1')]);
    final events = result.stream.toList();
    expect(await result.content, isEmpty);
    expect((await events).whereType<StreamTextTextEndEvent>(), hasLength(1));
  });

  test('a call whose input never ends still gives its input', () async {
    final inputs = <StreamTextToolInputEndEvent>[];
    final result = await run(
      const [
        StreamPartToolInputStart(id: 'c', toolName: 'echo'),
        StreamPartToolInputDelta(id: 'c', delta: '{"a":'),
        StreamPartToolInputDelta(id: 'c', delta: '1}'),
        StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'c',
            toolName: 'echo',
            input: {'a': 1},
          ),
        ),
      ],
      tools: {'echo': dynamicTool(execute: (input, options) async => input)},
      onInputAvailable: inputs.add,
    );
    final events = await result.stream.toList();
    final end = events.whereType<StreamTextToolInputEndEvent>().single;
    expect(end.input, {'a': 1});
    expect(inputs, [same(end)]);
    expect(
      events.indexOf(end),
      lessThan(events.indexWhere((e) => e is StreamTextToolResultEvent)),
    );
  });

  test('a call without deltas and without an end gives its input', () async {
    final inputs = <Object?>[];
    final result = await run(
      const [
        StreamPartToolInputStart(id: 'c', toolName: 'echo'),
        StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'c',
            toolName: 'echo',
            input: {'a': 1},
          ),
        ),
      ],
      tools: {'echo': dynamicTool(execute: (input, options) async => input)},
      onInputAvailable: (event) => inputs.add(event.input),
    );
    await result.text;
    expect(inputs, [
      {'a': 1},
    ]);
  });

  test('a call without a start still gives its input', () async {
    final result = await run(
      const [
        StreamPartToolInputDelta(id: 'c', delta: '{"a":1}'),
        StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'c',
            toolName: 'echo',
            input: {'a': 1},
          ),
        ),
      ],
      tools: {'echo': dynamicTool(execute: (input, options) async => input)},
    );
    final events = await result.stream.toList();
    expect(
      events.whereType<StreamTextToolInputDeltaEvent>().single.toolName,
      '',
    );
    final end = events.whereType<StreamTextToolInputEndEvent>().single;
    expect(end.toolName, 'echo');
    expect(end.input, {'a': 1});
  });

  test('an input that was cut off has no end', () async {
    final result = await run(const [
      StreamPartToolInputStart(id: 'c', toolName: 'echo'),
      StreamPartToolInputDelta(id: 'c', delta: '{"a":'),
    ]);
    final events = await result.stream.toList();
    expect(events.whereType<StreamTextToolInputEndEvent>(), isEmpty);
  });
}
