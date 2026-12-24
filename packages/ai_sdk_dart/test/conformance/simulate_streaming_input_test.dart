import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

void main() {
  Future<List<StreamTextEvent>> events(Object input) async {
    final result = await streamText(
      model: wrapLanguageModel(
        model: MockLanguageModelV4(
          response: [mockToolCall(toolName: 'echo', input: input)],
        ),
        middleware: simulateStreamingMiddleware(),
      ),
      prompt: 'p',
      tools: {'echo': dynamicTool(execute: (input, options) async => input)},
    );
    return result.stream.toList();
  }

  test('simulateStreamingMiddleware gives the tool input as JSON', () async {
    final input = {
      'city': 'Paris "Nord"',
      'days': [1, 2],
      'more': {'rain': null},
    };
    final end = (await events(
      input,
    )).whereType<StreamTextToolInputEndEvent>().single;
    expect(end.input, input);
    expect(
      end.inputBuffer,
      '{"city":"Paris \\"Nord\\"","days":[1,2],"more":{"rain":null}}',
    );
  });

  test('an input that is not JSON does not end the run', () async {
    final all = await events({'day': DateTime.utc(2026)});
    expect(all.whereType<StreamTextErrorEvent>(), isEmpty);
    expect(all.whereType<StreamTextToolResultEvent>(), hasLength(1));
  });

  test('an input that is text already stays as it is', () async {
    final end = (await events(
      '{"city":"Paris"}',
    )).whereType<StreamTextToolInputEndEvent>().single;
    expect(end.inputBuffer, '{"city":"Paris"}');
    expect(end.input, {'city': 'Paris'});
  });
}
