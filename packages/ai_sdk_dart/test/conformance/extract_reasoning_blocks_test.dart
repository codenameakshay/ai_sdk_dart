import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

void main() {
  LanguageModelV4 model(String text) => wrapLanguageModel(
    model: MockLanguageModelV4(response: [mockText(text)]),
    middleware: extractReasoningMiddleware(),
  );

  // A streamed text block without text gives an empty part, as it always did.
  List<String> shape(List<LanguageModelV4ContentPart> content) => [
    for (final part in content)
      if (part is! LanguageModelV4TextPart || part.text.isNotEmpty)
        switch (part) {
          LanguageModelV4TextPart(:final text) => 'text:$text',
          LanguageModelV4ReasoningPart(:final text) => 'reasoning:$text',
          _ => '$part',
        },
  ];

  for (final (text, content) in [
    ('<think>a</think>x', ['reasoning:a', 'text:x']),
    (
      '<think>a</think>x<think>b</think>y',
      ['reasoning:a', 'text:x', 'reasoning:b', 'text:y'],
    ),
    ('x<think>a</think>y', ['text:x', 'reasoning:a', 'text:y']),
    ('<think>a</think><think>b</think>', ['reasoning:a', 'reasoning:b']),
    ('</think>x<think>a</think>y', ['text:</think>x', 'reasoning:a', 'text:y']),
    ('no tags', ['text:no tags']),
  ]) {
    test('generateText and streamText split alike: $text', () async {
      final generated = await generateText(model: model(text), prompt: 'p');
      final streamed = await streamText(model: model(text), prompt: 'p');
      expect(shape(generated.content), content);
      expect(shape(await streamed.content), content);
      expect(generated.text, await streamed.text);
      expect(generated.reasoningText, await streamed.reasoningText);
    });
  }

  test('generateText still trims the text around the blocks', () async {
    final result = await generateText(
      model: model(' <think>a</think>\n\nx \n<think>b</think>\n y \n'),
      prompt: 'p',
    );
    expect(result.text, 'x \n\n y');
    expect(result.reasoningText, 'ab');
  });

  test('generateText keeps the text of a block that never ends', () async {
    final result = await generateText(
      model: model('<think>a</think>x <think>y'),
      prompt: 'p',
    );
    expect(result.reasoningText, 'a');
    expect(result.text, 'x <think>y');
  });
}
