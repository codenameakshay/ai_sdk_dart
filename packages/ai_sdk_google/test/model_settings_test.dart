import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

const _none = LanguageModelV4Reasoning.none;
const _minimal = LanguageModelV4Reasoning.minimal;
const _low = LanguageModelV4Reasoning.low;
const _medium = LanguageModelV4Reasoning.medium;
const _high = LanguageModelV4Reasoning.high;
const _xhigh = LanguageModelV4Reasoning.xhigh;

const _prompt = LanguageModelV4Prompt(
  messages: [
    LanguageModelV4Message(
      role: LanguageModelV4Role.user,
      content: [LanguageModelV4TextPart(text: 'hi')],
    ),
  ],
);

/// Sends [options] with doGenerate and with doStream, checks that both send the
/// same body and report the same warnings, and returns them.
Future<(Map<String, dynamic>, List<LanguageModelV4Warning>)> _send(
  String modelId,
  LanguageModelV4CallOptions options,
) async {
  final gemini = FakeGemini([
    candidate([
      {'text': 'ok'},
    ]),
  ]);
  final model = gemini.provider()(modelId);
  final generated = await model.doGenerate(options);
  final body = gemini.body;
  final streamed = await model.doStream(options);
  expect(gemini.body, body, reason: 'doStream body');
  final start = (await streamed.stream.toList()).first as StreamPartStreamStart;
  final warnings = generated.warnings.map(_describe).toList();
  expect(streamed.warnings.map(_describe), warnings, reason: 'stream result');
  expect(start.warnings.map(_describe), warnings, reason: 'stream start');
  return (
    (body['generationConfig'] as Map).cast<String, dynamic>(),
    generated.warnings,
  );
}

String _describe(LanguageModelV4Warning warning) => switch (warning) {
  LanguageModelV4UnsupportedWarning(:final feature, :final details) ||
  LanguageModelV4CompatibilityWarning(
    :final feature,
    :final details,
  ) => '${warning.type} $feature: $details',
  _ => warning.type,
};

void main() {
  group('reasoning', () {
    // The levels that each model accepts, from the thinking guide and the API.
    const accepted = {
      'gemini-helium': [_minimal, _low, _medium, _high, _xhigh],
      'gemini-4-helium': [_minimal, _low, _medium, _high, _xhigh],
      'gemini-4-neon': [_low, _medium, _high, _xhigh],
      'gemini-4-hydrogen': [_low, _medium, _high, _xhigh],
      'gemini-4-carbon': [_low, _medium, _high],
      'gemini-4-argon': [_low, _medium, _high],
      'gemini-carbon': [_low, _medium, _high],
      'gemini-argon': [_low, _medium, _high],
      'gemini-3.8-flash': [_low, _medium, _high],
      'gemini-3.7-flash': [_low, _medium, _high],
      'gemini-flash-latest': [_low, _medium, _high],
      'gemini-3.1-pro-preview': [_low, _medium, _high],
      'gemini-pro-latest': [_low, _medium, _high],
      'gemini-3.6-flash': [_minimal, _low, _medium, _high],
      'gemini-3.5-flash': [_minimal, _low, _medium, _high],
      'gemini-3.5-flash-lite': [_minimal, _low, _medium, _high],
      'gemini-flash-lite-latest': [_minimal, _low, _medium, _high],
      'gemini-3.1-flash-lite': [_minimal, _low, _medium, _high],
      'gemini-3-flash-preview': [_minimal, _low, _medium, _high],
      'gemini-robotics-er-2-preview': [_minimal, _low, _medium, _high],
      'gemini-nano-banana-3': [_minimal, _medium, _high],
      'gemini-3.1-flash-image': [_minimal, _high],
      'gemini-3-pro-image': [_low, _high],
      'gemini-3.0-pro': [_low, _high],
      'gemma-4-31b-it': [_minimal, _high],
      // Not released yet: treated like the newest models.
      'gemini-3.9-flash': [_low, _medium, _high, _xhigh],
      'gemini-3.10-flash': [_low, _medium, _high, _xhigh],
      'gemini-3.5-pro': [_low, _medium, _high, _xhigh],
      'gemini-3.5-flash-image': [_low, _medium, _high, _xhigh],
      'gemma-5-27b-it': [_low, _medium, _high, _xhigh],
      'gemini-5-xenon': [_low, _medium, _high, _xhigh],
      'models/gemini-krypton': [_low, _medium, _high, _xhigh],
    };
    for (final MapEntry(key: modelId, value: levels) in accepted.entries) {
      test('sends $modelId only thinking levels it accepts', () async {
        for (final reasoning in LanguageModelV4Reasoning.values.skip(1)) {
          final (config, warnings) = await _send(
            modelId,
            LanguageModelV4CallOptions(prompt: _prompt, reasoning: reasoning),
          );
          final sent = (config['thinkingConfig'] as Map)['thinkingLevel'];
          expect(config['thinkingConfig'], {'thinkingLevel': sent});
          if (levels.contains(reasoning)) {
            expect(sent, reasoning.name);
            expect(warnings, isEmpty);
          } else {
            expect(levels.map((level) => level.name), contains(sent));
            expect(
              _describe(warnings.single),
              allOf(
                startsWith('compatibility reasoning: $modelId '),
                contains('"$sent" was sent'),
              ),
            );
          }
        }
      });
    }

    test('rounds an unsupported effort down, never up', () async {
      for (final (modelId, reasoning, sent) in [
        ('gemini-3.8-flash', _xhigh, 'high'),
        ('gemini-3.8-flash', _none, 'low'),
        ('gemini-helium', _none, 'minimal'),
        ('gemini-nano-banana-3', _low, 'minimal'),
      ]) {
        final (config, _) = await _send(
          modelId,
          LanguageModelV4CallOptions(prompt: _prompt, reasoning: reasoning),
        );
        expect(config['thinkingConfig'], {'thinkingLevel': sent});
      }
    });

    test('keeps the thinking budget on Gemini 2.5', () async {
      for (final (modelId, reasoning, maxOutputTokens, budget) in [
        ('gemini-2.5-pro', _high, null, 32768),
        ('gemini-2.5-flash', _high, 1000, 600),
        ('gemini-2.5-flash', _none, 1000, 0),
        ('gemini-2.5-flash-lite', _none, 1000, 0),
        // Flash-Lite rejects a budget from 1 to 511.
        ('gemini-2.5-flash-lite', _low, 1000, 512),
      ]) {
        final (config, warnings) = await _send(
          modelId,
          LanguageModelV4CallOptions(
            prompt: _prompt,
            reasoning: reasoning,
            maxOutputTokens: maxOutputTokens,
          ),
        );
        expect(config['thinkingConfig'], {'thinkingBudget': budget});
        expect(warnings, isEmpty);
      }
    });

    test('sends a raw thinkingConfig as it is', () async {
      final (config, warnings) = await _send(
        'gemini-4-carbon',
        const LanguageModelV4CallOptions(
          prompt: _prompt,
          reasoning: _low,
          providerOptions: {
            'google': {
              'thinkingConfig': {'thinkingBudget': 5, 'includeThoughts': true},
            },
          },
        ),
      );
      expect(config['thinkingConfig'], {
        'thinkingBudget': 5,
        'includeThoughts': true,
      });
      expect(warnings, isEmpty);
    });

    test('warns when a raw thinkingConfig hides the effort', () async {
      final (config, warnings) = await _send(
        'gemini-4-carbon',
        const LanguageModelV4CallOptions(
          prompt: _prompt,
          reasoning: _low,
          providerOptions: {
            'google': {
              'thinkingConfig': {'includeThoughts': true},
            },
          },
        ),
      );
      expect(config['thinkingConfig'], {'includeThoughts': true});
      expect(
        _describe(warnings.single),
        contains('"low" effort was not applied'),
      );
    });

    test('suggests thinkingBudget when a raw thinkingConfig hides effort on '
        'Gemini 2.5', () async {
      final (config, warnings) = await _send(
        'gemini-2.5-flash',
        const LanguageModelV4CallOptions(
          prompt: _prompt,
          reasoning: _low,
          providerOptions: {
            'google': {
              'thinkingConfig': {'includeThoughts': true},
            },
          },
        ),
      );
      expect(config['thinkingConfig'], {'includeThoughts': true});
      expect(
        _describe(warnings.single),
        allOf(
          contains('"low" effort was not applied'),
          contains('thinkingBudget'),
          isNot(contains('thinkingLevel')),
        ),
      );
    });

    test(
      'warns when thinkingConfig in provider options is not a map',
      () async {
        final (defaultConfig, defaultWarnings) = await _send(
          'gemini-4-carbon',
          const LanguageModelV4CallOptions(
            prompt: _prompt,
            reasoning: LanguageModelV4Reasoning.providerDefault,
            providerOptions: {
              'google': {'thinkingConfig': 'high'},
            },
          ),
        );
        expect(defaultConfig, isNot(contains('thinkingConfig')));
        expect(defaultWarnings.map(_describe), [
          startsWith('unsupported thinkingConfig: '),
        ]);

        final (lowConfig, lowWarnings) = await _send(
          'gemini-4-carbon',
          const LanguageModelV4CallOptions(
            prompt: _prompt,
            reasoning: _low,
            providerOptions: {
              'google': {'thinkingConfig': 'high'},
            },
          ),
        );
        expect(lowConfig['thinkingConfig'], {'thinkingLevel': 'low'});
        expect(lowWarnings.map(_describe), [
          startsWith('unsupported thinkingConfig: '),
        ]);
      },
    );

    test(
      'merges generationConfig provider options over generated settings',
      () async {
        final (config, warnings) = await _send(
          'gemini-4-carbon',
          const LanguageModelV4CallOptions(
            prompt: _prompt,
            maxOutputTokens: 100,
            seed: 7,
            reasoning: _low,
            providerOptions: {
              'google': {
                'generationConfig': {
                  'temperature': 0.5,
                  'responseModalities': ['TEXT', 'IMAGE'],
                },
              },
            },
          ),
        );
        expect(config, {
          'maxOutputTokens': 100,
          'seed': 7,
          'thinkingConfig': {'thinkingLevel': 'low'},
          'temperature': 0.5,
          'responseModalities': ['TEXT', 'IMAGE'],
        });
        expect(warnings, isEmpty);
      },
    );

    test(
      'warns once when generationConfig thinkingConfig hides the effort',
      () async {
        for (final reasoning in [_low, _xhigh]) {
          final (config, warnings) = await _send(
            'gemini-4-carbon',
            LanguageModelV4CallOptions(
              prompt: _prompt,
              reasoning: reasoning,
              providerOptions: const {
                'google': {
                  'generationConfig': {
                    'thinkingConfig': {'includeThoughts': true},
                  },
                },
              },
            ),
          );
          expect(config['thinkingConfig'], {'includeThoughts': true});
          expect(
            _describe(warnings.single),
            allOf(
              contains('"${reasoning.name}" effort was not applied'),
              isNot(contains('was sent')),
            ),
          );
        }
      },
    );
  });

  group('sampling settings', () {
    const options = LanguageModelV4CallOptions(
      prompt: _prompt,
      temperature: 0.5,
      topP: 0.9,
      topK: 20,
      seed: 7,
      stopSequences: ['END'],
      maxOutputTokens: 100,
    );
    const kept = {
      'maxOutputTokens': 100,
      'stopSequences': ['END'],
      'seed': 7,
    };

    for (final modelId in [
      'gemini-3.5-flash-lite',
      'gemini-3.6-flash',
      'gemini-3.8-flash',
      'gemini-3.10-flash',
      'gemini-4-neon',
      'gemini-helium',
      'gemini-flash-latest',
      'gemini-flash-lite-latest',
      'models/gemini-krypton',
    ]) {
      test(
        'drops them with warnings on $modelId, which ignores them',
        () async {
          final (config, warnings) = await _send(modelId, options);
          expect(config, kept);
          expect(warnings.map(_describe), [
            for (final feature in ['temperature', 'topP', 'topK'])
              'unsupported $feature: $modelId does not support $feature.',
          ]);
        },
      );
    }

    for (final modelId in [
      'gemini-2.5-flash-lite',
      'gemini-3-flash-preview',
      'gemini-3.1-pro-preview',
      'gemini-pro-latest',
      'gemini-nano-banana-3',
      'gemma-4-31b-it',
      'my-own-model',
    ]) {
      test('sends them to $modelId', () async {
        final (config, warnings) = await _send(modelId, options);
        expect(config, {...kept, 'temperature': 0.5, 'topP': 0.9, 'topK': 20});
        expect(warnings, isEmpty);
      });
    }

    test('drops penalties with warnings on every model', () async {
      for (final modelId in ['gemini-2.5-flash-lite', 'gemini-helium']) {
        final (config, warnings) = await _send(
          modelId,
          const LanguageModelV4CallOptions(
            prompt: _prompt,
            presencePenalty: 0.1,
            frequencyPenalty: 0.2,
          ),
        );
        expect(config, isEmpty);
        expect(warnings.map(_describe), [
          'unsupported presencePenalty: '
              '$modelId does not support presencePenalty.',
          'unsupported frequencyPenalty: '
              '$modelId does not support frequencyPenalty.',
        ]);
      }
    });

    test('streamText reports the warnings to the caller', () async {
      final gemini = FakeGemini([
        candidate([
          {'text': 'ok'},
        ]),
      ]);
      final result = await streamText(
        model: gemini.provider()('gemini-helium'),
        prompt: 'hi',
        temperature: 0.5,
      );
      expect((await result.warnings).map(_describe), [
        'unsupported temperature: gemini-helium does not support temperature.',
      ]);
    });

    test('keeps the warnings when a stream fails before it starts', () async {
      final gemini = FakeGemini([<Object>[]]);
      final result = await gemini.provider()('gemini-helium').doStream(
        const LanguageModelV4CallOptions(prompt: _prompt, temperature: 0.5),
      );
      final parts = await result.stream.toList();
      expect((parts.first as StreamPartStreamStart).warnings, hasLength(1));
      expect(parts.last, isA<StreamPartError>());
    });
  });

  group('a model that the API does not know', () {
    Map<String, Object?> notFound(String message) => {
      'error': {'code': 404, 'status': 'NOT_FOUND', 'message': message},
    };

    test('points to the deprecations page', () async {
      const message =
          'This model models/gemini-2.0-flash is no longer available.';
      final google = FakeGemini([
        notFound(message),
      ], statusCode: 404).provider();
      const options = LanguageModelV4CallOptions(prompt: _prompt);
      final matcher = throwsA(
        isA<AiApiCallError>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.type, 'type', 'NOT_FOUND')
            .having(
              (e) => e.message,
              'message',
              allOf(
                startsWith(message),
                contains('https://aistudio.google.com/docs/deprecations'),
              ),
            ),
      );
      await expectLater(
        google('gemini-2.0-flash').doGenerate(options),
        matcher,
      );
      await expectLater(google('gemini-2.0-flash').doStream(options), matcher);
      await expectLater(
        google
            .embedding('gemini-2.0-flash')
            .doEmbed(const EmbeddingModelV2CallOptions(values: ['a'])),
        matcher,
      );
    });

    test('leaves a 404 about something else unchanged', () async {
      final gemini = FakeGemini([
        notFound('Cached content not found.'),
      ], statusCode: 404);
      await expectLater(
        gemini.provider()('gemini-helium').doGenerate(
          const LanguageModelV4CallOptions(prompt: _prompt),
        ),
        throwsA(
          isA<AiApiCallError>().having(
            (e) => e.message,
            'message',
            'Cached content not found.',
          ),
        ),
      );
    });

    test(
      'points to the deprecations page regardless of models/ prefix or case',
      () async {
        const message = 'This model gemini-2.0-flash is no longer available.';
        final google = FakeGemini([
          notFound(message),
        ], statusCode: 404).provider();
        const options = LanguageModelV4CallOptions(prompt: _prompt);
        final matcher = throwsA(
          isA<AiApiCallError>().having(
            (e) => e.message,
            'message',
            allOf(
              startsWith(message),
              contains('https://aistudio.google.com/docs/deprecations'),
            ),
          ),
        );
        for (final modelId in ['models/gemini-2.0-flash', 'Gemini-2.0-Flash']) {
          await expectLater(google(modelId).doGenerate(options), matcher);
          await expectLater(google(modelId).doStream(options), matcher);
        }
      },
    );

    test(
      'leaves an unrelated 404 unchanged when the model id is empty',
      () async {
        final gemini = FakeGemini([
          notFound('Cached content not found.'),
        ], statusCode: 404);
        await expectLater(
          gemini.provider()('').doGenerate(
            const LanguageModelV4CallOptions(prompt: _prompt),
          ),
          throwsA(
            isA<AiApiCallError>().having(
              (e) => e.message,
              'message',
              'Cached content not found.',
            ),
          ),
        );
      },
    );
  });
}
