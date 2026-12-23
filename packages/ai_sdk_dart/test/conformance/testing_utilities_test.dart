import 'dart:async';
import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

void main() {
  group('testing utilities', () {
    // ── MockLanguageModelV4 ───────────────────────────────────────────────

    group('MockLanguageModelV4', () {
      test('returns configured text response from generateText', () async {
        final model = MockLanguageModelV4(
          response: [mockText('Hello, world!')],
        );
        final result = await generateText(model: model, prompt: 'hi');
        expect(result.text, 'Hello, world!');
      });

      test('records calls in generateCalls list', () async {
        final model = MockLanguageModelV4(response: [mockText('ok')]);
        await generateText(model: model, prompt: 'first');
        await generateText(model: model, prompt: 'second');
        expect(model.generateCalls.length, 2);
      });

      test('records calls in streamCalls list', () async {
        final model = MockLanguageModelV4(response: [mockText('ok')]);
        final result = await streamText(model: model, prompt: 'test');
        await result.text; // consume the stream
        expect(model.streamCalls.length, 1);
      });

      test('throws doGenerateError when configured', () async {
        final model = MockLanguageModelV4(
          response: [],
          doGenerateError: Exception('generate error'),
        );
        expect(
          () => generateText(model: model, prompt: 'hi'),
          throwsA(isA<Exception>()),
        );
      });

      test('returns reasoning from streamText', () async {
        final model = MockLanguageModelV4(
          response: [mockReasoning('thinking...'), mockText('done')],
        );
        final result = await streamText(model: model, prompt: 'hi');
        await result.text; // consume stream
        expect(result.reasoningText, completion(contains('thinking')));
      });

      test('returns correct finishReason', () async {
        final model = MockLanguageModelV4(
          response: [mockText('hi')],
          finishReason: LanguageModelV4FinishReason.stop,
        );
        final result = await generateText(model: model, prompt: 'test');
        expect(result.finishReason, LanguageModelV4FinishReason.stop);
      });

      test('reports usage when configured', () async {
        final model = MockLanguageModelV4(
          response: [mockText('hi')],
          usage: const LanguageModelV4Usage(
            inputTokens: LanguageModelV4InputTokenUsage(total: 10),
            outputTokens: LanguageModelV4OutputTokenUsage(total: 5),
          ),
        );
        final result = await generateText(model: model, prompt: 'test');
        expect(result.usage?.inputTokens.total, 10);
        expect(result.usage?.outputTokens.total, 5);
      });

      test(
        'responses plays a tool loop in generateText and streamText',
        () async {
          MockLanguageModelV4 model() => MockLanguageModelV4(
            responses: [
              [
                mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'}),
              ],
              [mockText('It is sunny.')],
            ],
          );
          final cities = <Object?>[];
          final tools = {
            'getWeather': tool<Map<String, dynamic>, String>(
              inputSchema: jsonSchema({'type': 'object'}),
              execute: (input, _) async {
                cities.add(input['city']);
                return 'sunny';
              },
            ),
          };

          final generated = await generateText(
            model: model(),
            prompt: 'hi',
            tools: tools,
            maxSteps: 5,
          );
          final streamed = await streamText(
            model: model(),
            prompt: 'hi',
            tools: tools,
            maxSteps: 5,
          );

          expect(generated.text, 'It is sunny.');
          expect(await streamed.text, 'It is sunny.');
          expect(cities, ['Paris', 'Paris']);
          for (final steps in [generated.steps, await streamed.steps]) {
            expect(steps.map((step) => step.finishReason), [
              LanguageModelV4FinishReason.toolCalls,
              LanguageModelV4FinishReason.stop,
            ]);
            expect(steps.map((step) => step.rawFinishReason), [
              'tool_calls',
              'stop',
            ]);
          }
        },
      );

      test(
        'responses shares one position and repeats the last entry',
        () async {
          final model = MockLanguageModelV4(
            responses: [
              [mockText('one')],
              [mockText('two')],
              [mockText('three')],
            ],
            finishReason: LanguageModelV4FinishReason.length,
            rawFinishReason: 'max_tokens',
          );
          final first = await generateText(model: model, prompt: 'hi');
          final second = await streamText(model: model, prompt: 'hi');

          expect(first.text, 'one');
          expect(first.finishReason, LanguageModelV4FinishReason.length);
          expect(first.rawFinishReason, 'max_tokens');
          expect(await second.text, 'two');
          for (var i = 0; i < 2; i++) {
            final result = await generateText(model: model, prompt: 'hi');
            expect(result.text, 'three');
          }
        },
      );

      test('response keeps finishReason for a tool call', () async {
        final model = MockLanguageModelV4(
          response: [mockToolCall(toolName: 'getWeather', input: const {})],
        );
        final result = await generateText(
          model: model,
          prompt: 'hi',
          tools: {
            'getWeather': tool<Map<String, dynamic>, String>(
              inputSchema: jsonSchema({'type': 'object'}),
              execute: (_, _) async => 'sunny',
            ),
          },
        );
        expect(result.finishReason, LanguageModelV4FinishReason.stop);
      });

      test(
        'doGenerateError and doStreamError do not move responses position',
        () async {
          final generateFailing = MockLanguageModelV4(
            responses: [
              [mockText('first')],
              [mockText('second')],
            ],
            doGenerateError: Exception('boom'),
          );
          await expectLater(
            () => generateText(model: generateFailing, prompt: 'hi'),
            throwsA(isA<Exception>()),
          );
          final streamed = await streamText(
            model: generateFailing,
            prompt: 'hi',
          );
          expect(await streamed.text, 'first');

          final streamFailing = MockLanguageModelV4(
            responses: [
              [mockText('first')],
              [mockText('second')],
            ],
            doStreamError: Exception('boom'),
          );
          final failingStream = await streamText(
            model: streamFailing,
            prompt: 'hi',
          );
          await expectLater(failingStream.text, throwsA(isA<Exception>()));
          final generated = await generateText(
            model: streamFailing,
            prompt: 'hi',
          );
          expect(generated.text, 'first');
        },
      );

      test('refuses response with responses, and empty responses', () {
        expect(
          () => MockLanguageModelV4(
            response: [mockText('a')],
            responses: [
              [mockText('b')],
            ],
          ),
          throwsA(isA<AssertionError>()),
        );
        expect(
          () => MockLanguageModelV4(responses: []),
          throwsA(isA<AssertionError>()),
        );
      });

      test('mockText helper creates LanguageModelV4TextPart', () {
        final part = mockText('hello');
        expect(part.text, 'hello');
      });

      test('mockReasoning helper creates LanguageModelV4ReasoningPart', () {
        final part = mockReasoning('think');
        expect(part.text, 'think');
      });

      test('mockToolCall helper creates LanguageModelV4ToolCallPart', () {
        final part = mockToolCall(toolName: 'search', input: {'q': 'test'});
        expect(part.toolName, 'search');
        expect(part.input, {'q': 'test'});
      });
    });

    // ── MockEmbeddingModelV2 ──────────────────────────────────────────────

    group('MockEmbeddingModelV2', () {
      test('returns configured embedding vector', () async {
        final model = MockEmbeddingModelV2<String>(embedding: [0.1, 0.2, 0.3]);
        final result = await embed(model: model, value: 'hello');
        expect(result.embedding, [0.1, 0.2, 0.3]);
      });

      test('returns same vector for all inputs via doEmbed', () async {
        final model = MockEmbeddingModelV2<String>(embedding: [1.0, 0.0]);
        final raw = await model.doEmbed(
          const EmbeddingModelV2CallOptions(values: ['a', 'b', 'c']),
        );
        expect(raw.embeddings.length, 3);
        for (final e in raw.embeddings) {
          expect(e.embedding, [1.0, 0.0]);
        }
      });

      test('records calls in embedCalls list', () async {
        final model = MockEmbeddingModelV2<String>(embedding: [0.5]);
        await embed(model: model, value: 'first');
        await embed(model: model, value: 'second');
        expect(model.embedCalls.length, 2);
      });

      test('throws doEmbedError when configured', () async {
        final model = MockEmbeddingModelV2<String>(
          embedding: [],
          doEmbedError: Exception('embed error'),
        );
        expect(
          () => embed(model: model, value: 'hi'),
          throwsA(isA<Exception>()),
        );
      });

      test('throws AiNoImageGeneratedError for an empty result', () {
        final model = MockImageModelV3(images: const []);
        expect(
          () => generateImage(model: model, prompt: 'hi'),
          throwsA(isA<AiNoImageGeneratedError>()),
        );
      });

      test('forwards headers and providerOptions to the model', () async {
        final model = MockImageModelV3(
          images: [
            Uint8List.fromList([1]),
          ],
        );
        const providerOptions = <String, Map<String, dynamic>>{
          'openai': {'quality': 'hd'},
        };

        await generateImage(
          model: model,
          prompt: 'hi',
          headers: const {'x-test': '1'},
          providerOptions: providerOptions,
        );

        expect(model.generateCalls.single.headers, {'x-test': '1'});
        expect(model.generateCalls.single.providerOptions, providerOptions);
      });

      test('image getter throws AiNoImageGeneratedError when empty', () {
        expect(
          () => const GenerateImageResult(images: []).image,
          throwsA(isA<AiNoImageGeneratedError>()),
        );
      });
    });

    // ── MockEmbeddingModelV3 ─────────────────────────────────────────────

    group('MockEmbeddingModelV3', () {
      test('returns configured embedding vector via embed()', () async {
        final model = MockEmbeddingModelV3<String>(embedding: [0.4, 0.5, 0.6]);
        final result = await embed(model: model, value: 'hello');
        expect(result.embedding, [0.4, 0.5, 0.6]);
      });

      test('specificationVersion is v2 (underlying spec)', () {
        final model = MockEmbeddingModelV3<String>(embedding: [0.1]);
        expect(model.specificationVersion, 'v2');
      });

      test('records calls in embedCalls list', () async {
        final model = MockEmbeddingModelV3<String>(embedding: [0.1, 0.2]);
        await embed(model: model, value: 'first');
        await embed(model: model, value: 'second');
        expect(model.embedCalls.length, 2);
      });

      test('throws doEmbedError when configured', () {
        final model = MockEmbeddingModelV3<String>(
          embedding: [],
          doEmbedError: Exception('v4 embed error'),
        );
        expect(
          () => embed(model: model, value: 'hi'),
          throwsA(isA<Exception>()),
        );
      });

      test('returns same vector for all inputs via doEmbed', () async {
        final model = MockEmbeddingModelV3<String>(embedding: [9.0, 8.0]);
        final raw = await model.doEmbed(
          const EmbeddingModelV2CallOptions(values: ['x', 'y']),
        );
        expect(raw.embeddings.length, 2);
        for (final e in raw.embeddings) {
          expect(e.embedding, [9.0, 8.0]);
        }
      });

      test('works with embedMany()', () async {
        final model = MockEmbeddingModelV3<String>(embedding: [0.7, 0.8]);
        final result = await embedMany(model: model, values: ['a', 'b', 'c']);
        expect(result.embeddings, hasLength(3));
        for (final e in result.embeddings) {
          expect(e.embedding, [0.7, 0.8]);
        }
      });
    });

    // ── MockImageModelV3 ─────────────────────────────────────────────────

    group('MockImageModelV3', () {
      test('returns configured image bytes', () async {
        final bytes = Uint8List.fromList([0, 1, 2, 3]);
        final model = MockImageModelV3(images: [bytes]);
        final result = await generateImage(model: model, prompt: 'a cat');
        expect(result.image.bytes, bytes);
      });

      test('records calls in generateCalls list', () async {
        final model = MockImageModelV3(
          images: [
            Uint8List.fromList([0]),
          ],
        );
        await generateImage(model: model, prompt: 'test 1');
        await generateImage(model: model, prompt: 'test 2');
        expect(model.generateCalls.length, 2);
      });

      test('throws doGenerateError when configured', () async {
        final model = MockImageModelV3(
          images: [],
          doGenerateError: Exception('image error'),
        );
        expect(
          () => generateImage(model: model, prompt: 'hi'),
          throwsA(isA<Exception>()),
        );
      });
    });

    // ── mockId() ─────────────────────────────────────────────────────────

    group('mockId()', () {
      test('starts at 0 and increments', () {
        final id = mockId();
        expect(id(), '0');
        expect(id(), '1');
        expect(id(), '2');
      });

      test('two independent generators are independent', () {
        final id1 = mockId();
        final id2 = mockId();
        expect(id1(), '0');
        expect(id1(), '1');
        expect(id2(), '0');
        expect(id1(), '2');
        expect(id2(), '1');
      });
    });

    // ── mockValues() ─────────────────────────────────────────────────────

    group('mockValues()', () {
      test('returns values in order', () {
        final next = mockValues(['a', 'b', 'c']);
        expect(next(), 'a');
        expect(next(), 'b');
        expect(next(), 'c');
      });

      test('stays at last value after exhausting list', () {
        final next = mockValues([1, 2]);
        expect(next(), 1);
        expect(next(), 2);
        expect(next(), 2);
        expect(next(), 2);
      });

      test('works with single element list', () {
        final next = mockValues(['only']);
        expect(next(), 'only');
        expect(next(), 'only');
      });

      test('throws for empty list', () {
        expect(() => mockValues<String>([]), throwsArgumentError);
      });
    });

    // ── wrapImageModel() ─────────────────────────────────────────────────

    group('wrapImageModel()', () {
      test('preserves provider, modelId, specificationVersion', () {
        final inner = MockImageModelV3(images: []);
        final wrapped = wrapImageModel(
          model: inner,
          middleware: <ImageModelMiddleware>[],
        );
        expect(wrapped.provider, inner.provider);
        expect(wrapped.modelId, inner.modelId);
        expect(wrapped.specificationVersion, inner.specificationVersion);
      });

      test('passes call through with empty middleware list', () async {
        final bytes = Uint8List.fromList([9, 8, 7]);
        final inner = MockImageModelV3(images: [bytes]);
        final wrapped = wrapImageModel(
          model: inner,
          middleware: <ImageModelMiddleware>[],
        );
        final result = await generateImage(model: wrapped, prompt: 'sunset');
        expect(result.image.bytes, bytes);
      });

      test('transformParams can modify prompt', () async {
        final inner = MockImageModelV3(
          images: [
            Uint8List.fromList([1]),
          ],
        );
        final mw = _PrefixPromptMiddleware('detailed: ');
        final wrapped = wrapImageModel(model: inner, middleware: mw);

        await wrapped.doGenerate(const ImageModelV3CallOptions(prompt: 'cat'));

        expect(inner.generateCalls.first.prompt, 'detailed: cat');
      });

      test('single middleware can be passed without a list', () async {
        final inner = MockImageModelV3(
          images: [
            Uint8List.fromList([1]),
          ],
        );
        // _ConcreteImageMiddleware is a no-op concrete subclass
        final mw = _ConcreteImageMiddleware();
        final wrapped = wrapImageModel(model: inner, middleware: mw);
        final result = await wrapped.doGenerate(
          const ImageModelV3CallOptions(prompt: 'cat'),
        );
        expect(result.images.single.bytes, [1]);
      });

      test('throws ArgumentError for invalid middleware type', () {
        final inner = MockImageModelV3(images: []);
        expect(
          () => wrapImageModel(model: inner, middleware: 'invalid'),
          throwsArgumentError,
        );
      });
    });
  });
}

/// Concrete no-op image middleware for testing instantiation.
class _ConcreteImageMiddleware extends ImageModelMiddlewareBase {}

/// Middleware that prepends a prefix to the prompt.
class _PrefixPromptMiddleware extends ImageModelMiddlewareBase {
  _PrefixPromptMiddleware(this.prefix);
  final String prefix;

  @override
  FutureOr<ImageModelV3CallOptions> transformParams({
    required ImageModelV3CallOptions options,
    required ImageModelV3 model,
  }) {
    return ImageModelV3CallOptions(
      prompt: options.prompt != null ? '$prefix${options.prompt}' : null,
      n: options.n,
      size: options.size,
      aspectRatio: options.aspectRatio,
      seed: options.seed,
      headers: options.headers,
      providerOptions: options.providerOptions,
    );
  }
}
