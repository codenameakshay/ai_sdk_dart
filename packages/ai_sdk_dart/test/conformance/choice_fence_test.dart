import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

void main() {
  final output = Output.choice(options: const ['yes', 'no', '```raw```']);

  for (final answer in [
    'yes',
    '"yes"',
    '```\nyes\n```',
    '```yes```',
    '```json\n"yes"\n```',
    ' ```text\nyes\n``` \n',
  ]) {
    test('Output.choice reads ${answer.replaceAll('\n', r'\n')}', () async {
      final model = MockLanguageModelV4(response: [mockText(answer)]);
      final generated = await generateText(
        model: model,
        prompt: 'p',
        output: output,
      );
      expect(generated.output, 'yes');
      final streamed = await streamText(
        model: model,
        prompt: 'p',
        output: output,
      );
      expect(await streamed.output, 'yes');
    });
  }

  test('an option that is a fence itself still counts', () async {
    final result = await generateText(
      model: MockLanguageModelV4(response: [mockText('```raw```')]),
      prompt: 'p',
      output: output,
    );
    expect(result.output, '```raw```');
  });

  for (final answer in ['```\nmaybe\n```', '```\nyes\n```\nor\n```\nno\n```']) {
    test('Output.choice refuses ${answer.replaceAll('\n', r'\n')}', () async {
      await expectLater(
        generateText(
          model: MockLanguageModelV4(response: [mockText(answer)]),
          prompt: 'p',
          output: output,
        ),
        throwsA(isA<AiNoObjectGeneratedError>()),
      );
    });
  }
}
