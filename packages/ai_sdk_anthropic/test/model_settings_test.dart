import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

import '../../ai_sdk_provider/test/support/prompts.dart';

/// Models that accept only adaptive thinking and never turn it off.
const _alwaysThinking = [
  'claude-fable-5',
  'claude-fable-5-1',
  'claude-fable-5-2',
  'claude-mythos-5-2',
  'claude-opus-5-5',
  'claude-opus-5-6',
  'claude-sonnet-5-6',
];

/// Ids that no list can know. They get the behaviour of the newest models.
const _unknownClaude = [
  'claude-opus-6',
  'claude-6-opus',
  'claude-haiku-6',
  'claude-newname-7-1',
  'claude-new-name-7-1',
  'claude-opus-6-20270301',
  'claude-opus-5-10',
  'claude-opus-latest',
  'claude-sonnet-5-6-latest',
  'us.anthropic.claude-opus-5-6-v1:0',
  'anthropic/claude-sonnet-5.6',
];

/// Models that accept a thinking budget and sampling settings.
const _budgetModels = [
  'claude-haiku-4-5',
  'claude-haiku-4-5-20251001',
  'claude-opus-4-5@20251101',
  'us.anthropic.claude-sonnet-4-5-20250929-v1:0',
  'claude-opus-4-20250514',
  'claude-3-7-sonnet-latest',
  'anthropic.claude-opus-4-6-v1',
  'claude-sonnet-4-6',
  'anthropic/claude-opus-4.6',
];

void main() {
  group('thinking budget', () {
    for (final modelId in [
      ..._alwaysThinking,
      ..._unknownClaude,
      'claude-haiku-5-5',
      'claude-sonnet-5-5',
      'claude-sonnet-5',
      'claude-opus-5',
      'claude-opus-4-8',
      'claude-opus-4-7-20260416',
    ]) {
      test('becomes adaptive thinking on $modelId', () async {
        final sent = await _send(modelId, thinking: _budget(10000));
        expect(sent.body['thinking'], {'type': 'adaptive'});
        expect(sent.body, isNot(contains('output_config')));
        expect(sent.body['max_tokens'], 16000);
        expect(sent.warnings, ['compatibility:thinking']);
      });
    }

    for (final modelId in [
      ..._budgetModels,
      'claude-mythos-preview',
      'other-vendor-model-5-6',
    ]) {
      test('is sent unchanged to $modelId', () async {
        final sent = await _send(modelId, thinking: _budget(10000));
        expect(sent.body['thinking'], {
          'type': 'enabled',
          'budget_tokens': 10000,
        });
        expect(sent.body['max_tokens'], 11024);
        expect(sent.warnings, isEmpty);
      });
    }

    test('keeps the effort that the caller set', () async {
      final sent = await _send(
        'claude-haiku-5-5',
        options: const AnthropicLanguageModelOptions(
          thinking: AnthropicThinkingOptions(budgetTokens: 2048),
          effort: 'xhigh',
        ).toMap(),
      );
      expect(sent.body['thinking'], {'type': 'adaptive'});
      expect(sent.body['output_config'], {'effort': 'xhigh'});
      expect(sent.warnings, ['compatibility:thinking']);
    });

    test('that is not sent needs no room in the output limit', () async {
      final sent = await _send(
        'claude-haiku-5-5',
        thinking: _budget(4096),
        maxOutputTokens: 100,
      );
      expect(sent.body['max_tokens'], 100);
      final large = await _send('claude-haiku-5-5', thinking: _budget(20000));
      expect(large.body['max_tokens'], 21024);
      final huge = await _send('claude-haiku-5-5', thinking: _budget(200000));
      expect(huge.body['max_tokens'], 128000);
    });

    test('is chosen when an older model needs one', () async {
      for (final thinking in const [
        AnthropicThinkingOptions(adaptive: true),
        AnthropicThinkingOptions(),
      ]) {
        final sent = await _send('claude-haiku-4-5', thinking: thinking);
        expect(sent.body['thinking'], {
          'type': 'enabled',
          'budget_tokens': 1229,
        });
        expect(sent.body['max_tokens'], 4096);
        expect(sent.warnings, ['compatibility:thinking']);

        final small = await _send(
          'claude-haiku-4-5',
          thinking: thinking,
          maxOutputTokens: 1024,
        );
        expect(small.body, isNot(contains('thinking')));
        expect(small.warnings, ['unsupported:thinking']);
      }
    });

    test('that is missing means adaptive thinking on Claude 4.6', () async {
      final sent = await _send(
        'claude-sonnet-4-6',
        thinking: const AnthropicThinkingOptions(),
      );
      expect(sent.body['thinking'], {'type': 'adaptive'});
      expect(sent.body['max_tokens'], 16000);
      expect(sent.warnings, ['compatibility:thinking']);
    });

    for (final toolChoice in const [
      ToolChoiceRequired(),
      ToolChoiceSpecific(toolName: 'lookup'),
    ]) {
      test('is dropped when ${toolChoice.runtimeType} forces a call', () async {
        final typed = await _send(
          'claude-sonnet-4-6',
          thinking: _budget(2048),
          toolChoice: toolChoice,
        );
        expect(typed.body, isNot(contains('thinking')));
        expect(typed.body['max_tokens'], 1024);
        expect(typed.warnings, ['unsupported:thinking']);

        final portable = await _send(
          'claude-haiku-4-5',
          reasoning: LanguageModelV4Reasoning.high,
          toolChoice: toolChoice,
        );
        expect(portable.body, isNot(contains('thinking')));
        expect(portable.body['max_tokens'], 1024);
        expect(portable.warnings, ['unsupported:reasoning']);

        for (final thinking in const [
          AnthropicThinkingOptions(adaptive: true),
          AnthropicThinkingOptions(),
        ]) {
          final fallback = await _send(
            'claude-haiku-4-5',
            thinking: thinking,
            toolChoice: toolChoice,
          );
          expect(fallback.body, isNot(contains('thinking')));
          expect(fallback.body['max_tokens'], 1024);
          expect(fallback.warnings, ['unsupported:thinking']);
        }

        final small = await _send(
          'claude-haiku-4-5',
          reasoning: LanguageModelV4Reasoning.high,
          maxOutputTokens: 512,
          toolChoice: toolChoice,
        );
        expect(small.body, isNot(contains('thinking')));
        expect(small.body['max_tokens'], 512);
        expect(small.warnings, ['unsupported:reasoning']);

        final alwaysThinks = await _send(
          'claude-mythos-preview',
          thinking: _budget(2048),
          toolChoice: toolChoice,
        );
        expect(alwaysThinks.body['thinking'], {'type': 'adaptive'});
        expect(alwaysThinks.body['max_tokens'], 16000);
        expect(alwaysThinks.warnings, ['compatibility:thinking']);
      });
    }
  });

  group('turning thinking off', () {
    const off = AnthropicThinkingOptions(enabled: false);

    for (final modelId in [..._alwaysThinking, ..._unknownClaude]) {
      test('lowers the effort on $modelId, which always thinks', () async {
        final sent = await _send(modelId, thinking: off);
        expect(sent.body, isNot(contains('thinking')));
        expect(sent.body['output_config'], {'effort': 'low'});
        expect(sent.warnings, ['compatibility:thinking']);
      });
    }

    for (final modelId in [
      'claude-haiku-5-5',
      'claude-haiku-5-5-20261007',
      'claude-opus-5',
      'claude-sonnet-5',
      'claude-opus-4-8',
      ..._budgetModels,
    ]) {
      test('is sent as it is to $modelId', () async {
        final sent = await _send(modelId, thinking: off);
        expect(sent.body['thinking'], {'type': 'disabled'});
        expect(sent.body, isNot(contains('output_config')));
        expect(sent.warnings, isEmpty);
      });
    }

    test('uses between_tools on Claude Sonnet 5.5', () async {
      final sent = await _send('claude-sonnet-5-5', thinking: off);
      expect(sent.body['thinking'], {'type': 'between_tools'});
      expect(sent.warnings, ['compatibility:thinking']);
    });

    test('keeps the effort that the caller set', () async {
      final sent = await _send(
        'claude-opus-5-6',
        options: const AnthropicLanguageModelOptions(
          thinking: off,
          effort: 'high',
        ).toMap(),
      );
      expect(sent.body, isNot(contains('thinking')));
      expect(sent.body['output_config'], {'effort': 'high'});
    });

    test('lowers an effort that needs thinking', () async {
      for (final modelId in [
        'claude-haiku-5-5',
        'claude-sonnet-5-5',
        'claude-opus-5',
      ]) {
        final sent = await _send(
          modelId,
          options: const AnthropicLanguageModelOptions(
            thinking: off,
            effort: 'max',
          ).toMap(),
        );
        expect(sent.body['output_config'], {'effort': 'high'});
        expect(sent.warnings, contains('compatibility:effort'));
      }
      final sonnet5 = await _send(
        'claude-sonnet-5',
        options: const AnthropicLanguageModelOptions(
          thinking: off,
          effort: 'max',
        ).toMap(),
      );
      expect(sonnet5.body['output_config'], {'effort': 'max'});
      expect(sonnet5.warnings, isEmpty);
    });

    test(
      'lowers typed effort next to raw disabled or between_tools thinking',
      () async {
        for (final (modelId, type, effort) in [
          ('claude-haiku-5-5', 'disabled', 'max'),
          ('claude-opus-5', 'disabled', 'xhigh'),
          ('claude-sonnet-5-5', 'between_tools', 'max'),
        ]) {
          final sent = await _send(
            modelId,
            options: {
              'thinking': {'type': type},
              'effort': effort,
            },
          );
          expect(sent.body['thinking'], {'type': type}, reason: modelId);
          expect(sent.body['output_config'], {
            'effort': 'high',
          }, reason: modelId);
          expect(sent.warnings, ['compatibility:effort'], reason: modelId);
        }

        final rawBoth = await _send(
          'claude-haiku-5-5',
          options: const {
            'thinking': {'type': 'disabled'},
            'output_config': {'effort': 'max'},
          },
        );
        expect(rawBoth.body['thinking'], {'type': 'disabled'});
        expect(rawBoth.body['output_config'], {'effort': 'max'});
        expect(rawBoth.warnings, isEmpty);
      },
    );

    test('through the speed shortcut follows the same rules', () async {
      for (final options in [
        {'speed': 'fast'},
        const AnthropicThinkingOptions(speed: 'fast').toMap(),
      ]) {
        final newer = await _send('claude-opus-5-6', options: options);
        expect(newer.body, isNot(contains('thinking')));
        expect(newer.body, isNot(contains('speed')));
        expect(newer.warnings, ['compatibility:thinking']);
        final older = await _send('claude-haiku-4-5', options: options);
        expect(older.body['thinking'], {'type': 'disabled'});
        expect(older.warnings, isEmpty);
      }
    });

    test('with the portable reasoning option', () async {
      Future<_Sent> none(String modelId) =>
          _send(modelId, reasoning: LanguageModelV4Reasoning.none);

      final haiku = await none('claude-haiku-5-5');
      expect(haiku.body['thinking'], {'type': 'disabled'});
      expect(haiku.body['output_config'], {'effort': 'low'});
      expect(haiku.warnings, isEmpty);

      final sonnet = await none('claude-sonnet-5-5');
      expect(sonnet.body['thinking'], {'type': 'between_tools'});
      expect(sonnet.warnings, ['compatibility:reasoning']);

      final opus = await none('claude-opus-5-6');
      expect(opus.body, isNot(contains('thinking')));
      expect(opus.body['output_config'], {'effort': 'low'});
      expect(opus.warnings, ['compatibility:reasoning']);

      // Thinking is already off by default here.
      final older = await none('claude-opus-4-8');
      expect(older.body, isNot(contains('thinking')));
      expect(older.body['output_config'], {'effort': 'low'});
      expect(older.warnings, isEmpty);
    });
  });

  group('model id parsing', () {
    const off = AnthropicThinkingOptions(enabled: false);

    test('reads family names after the version', () async {
      for (final modelId in [
        'claude-4-sonnet',
        'claude-4-5-sonnet',
        'claude-4-5-haiku',
        'claude-4-6-sonnet',
        'claude-5-sonnet',
        'claude-5-opus',
        'claude-5-5-haiku',
      ]) {
        final sent = await _send(modelId, thinking: off);
        expect(sent.body['thinking'], {'type': 'disabled'}, reason: modelId);
        expect(sent.warnings, isEmpty, reason: modelId);
      }

      final sonnet55 = await _send('claude-5-5-sonnet', thinking: off);
      expect(sonnet55.body['thinking'], {'type': 'between_tools'});
      expect(sonnet55.warnings, ['compatibility:thinking']);

      final opus5 = await _send(
        'claude-5-opus',
        options: const AnthropicLanguageModelOptions(
          thinking: off,
          effort: 'max',
        ).toMap(),
      );
      expect(opus5.body['thinking'], {'type': 'disabled'});
      expect(opus5.body['output_config'], {'effort': 'high'});
      expect(opus5.warnings, ['compatibility:effort']);

      for (final modelId in ['claude-4-5-opus', 'claude-4.5-opus']) {
        final medium = await _send(
          modelId,
          options: const AnthropicLanguageModelOptions(
            effort: 'medium',
          ).toMap(),
        );
        expect(medium.body['output_config'], {'effort': 'medium'});
        expect(medium.warnings, isEmpty);
      }
    });

    test('does not read alphanumeric suffixes as minor versions', () async {
      final sent = await _send(
        'claude-opus-5-1m',
        options: const AnthropicLanguageModelOptions(
          thinking: off,
          effort: 'max',
        ).toMap(),
      );
      expect(sent.body['thinking'], {'type': 'disabled'});
      expect(sent.body['output_config'], {'effort': 'high'});
      expect(sent.warnings, ['compatibility:effort']);
    });

    test('keeps legacy Bedrock claude-v2 ids on pre-4.5 limits', () async {
      for (final modelId in ['anthropic.claude-v2', 'anthropic.claude-v2:1']) {
        final sent = await _send(
          modelId,
          thinking: _budget(2048),
          temperature: 0.2,
          topP: 0.9,
        );
        expect(sent.body['thinking'], {
          'type': 'enabled',
          'budget_tokens': 2048,
        }, reason: modelId);
        expect(sent.body['temperature'], 0.2, reason: modelId);
        expect(sent.body['top_p'], 0.9, reason: modelId);
        expect(sent.warnings, isEmpty, reason: modelId);
      }
    });

    test(
      'distinguishes mythos-preview variants from other preview ids',
      () async {
        final mythosVariant = await _send(
          'claude-mythos-preview-1',
          options: const AnthropicLanguageModelOptions(
            thinking: AnthropicThinkingOptions(budgetTokens: 2048),
            effort: 'xhigh',
          ).toMap(),
        );
        expect(mythosVariant.body['thinking'], {
          'type': 'enabled',
          'budget_tokens': 2048,
        });
        expect(mythosVariant.body['output_config'], {'effort': 'high'});
        expect(mythosVariant.warnings, ['compatibility:effort']);

        final otherPreview = await _send(
          'claude-5-preview',
          options: const AnthropicLanguageModelOptions(
            thinking: AnthropicThinkingOptions(budgetTokens: 2048),
            effort: 'xhigh',
          ).toMap(),
        );
        expect(otherPreview.body['thinking'], {'type': 'adaptive'});
        expect(otherPreview.body['output_config'], {'effort': 'xhigh'});
        expect(otherPreview.warnings, ['compatibility:thinking']);
      },
    );

    test('ignores non-Claude vendor ids containing claude- mid-word', () async {
      final sent = await _send(
        'myclaude-5-6',
        thinking: _budget(2048),
        temperature: 1.5,
        topP: 0.5,
        topK: 40,
      );
      expect(sent.body['thinking'], {'type': 'enabled', 'budget_tokens': 2048});
      expect(sent.body['temperature'], 1.5);
      expect(sent.body['top_p'], 0.5);
      expect(sent.body['top_k'], 40);
      expect(sent.warnings, isEmpty);
    });
  });

  group('the output limit', () {
    const adaptive = AnthropicThinkingOptions(adaptive: true);

    for (final (modelId, thinking, reasoning, expected) in [
      // Thinks by default.
      ('claude-haiku-5-5', null, null, 16000),
      ('claude-opus-5', null, null, 16000),
      ('claude-newname-7-1', null, null, 16000),
      ('claude-opus-latest', null, null, 16000),
      ('claude-mythos-preview', null, null, 16000),
      // Thinks only when asked.
      ('claude-opus-4-8', null, null, 1024),
      ('claude-opus-4-8', adaptive, null, 16000),
      ('claude-sonnet-4-6', null, null, 1024),
      ('claude-sonnet-4-6', adaptive, null, 16000),
      ('claude-sonnet-4-6', null, LanguageModelV4Reasoning.high, 16000),
      ('claude-sonnet-4-6', null, LanguageModelV4Reasoning.none, 1024),
      // Has no adaptive thinking.
      ('claude-haiku-4-5', null, null, 1024),
      ('claude-haiku-4-5', adaptive, null, 4096),
      // Not a Claude model.
      ('other-vendor-model-5-6', null, null, 1024),
      ('other-vendor-model-5-6', adaptive, null, 1024),
    ]) {
      final asked = thinking != null
          ? ' with adaptive thinking'
          : reasoning != null
          ? ' with ${reasoning.name} reasoning'
          : '';
      test('defaults to $expected on $modelId$asked', () async {
        Future<Object?> limit([int? maxOutputTokens]) async => (await _send(
          modelId,
          thinking: thinking,
          reasoning: reasoning ?? LanguageModelV4Reasoning.providerDefault,
          maxOutputTokens: maxOutputTokens,
        )).body['max_tokens'];
        expect(await limit(), expected);
        expect(await limit(2000), 2000);
      });
    }

    test('makes room for raw adaptive thinking on Claude 4.6', () async {
      final sent = await _send(
        'claude-opus-4-6',
        options: const {
          'thinking': {'type': 'adaptive', 'display': 'omitted'},
        },
      );
      expect(sent.body['max_tokens'], 16000);

      final older = await _send(
        'claude-haiku-4-5',
        options: const {
          'thinking': {'type': 'adaptive'},
        },
      );
      expect(older.body['max_tokens'], 1024);
    });

    test('keeps raw max_tokens and raw thinking budgets as sent', () async {
      final rawLimit = await _send(
        'claude-haiku-5-5',
        options: const {'max_tokens': 500},
      );
      expect(rawLimit.body['max_tokens'], 500);

      final rawBudget = await _send(
        'claude-opus-5-6',
        options: const {
          'thinking': {'type': 'enabled', 'budget_tokens': 2048},
        },
      );
      expect(rawBudget.body['max_tokens'], 3072);
    });
  });

  group('effort', () {
    const cases = {
      ('claude-haiku-4-5', 'low'): null,
      ('claude-sonnet-4-5', 'high'): null,
      ('claude-opus-4-1-20250805', 'high'): null,
      ('claude-opus-4-5-20251101', 'max'): 'high',
      ('claude-opus-4-5-20251101', 'medium'): 'medium',
      ('claude-sonnet-4-6', 'xhigh'): 'high',
      ('claude-opus-4-6', 'max'): 'max',
      ('claude-mythos-preview', 'xhigh'): 'high',
      ('claude-opus-4-7', 'xhigh'): 'xhigh',
      ('claude-haiku-5-5', 'max'): 'max',
      ('claude-newname-7-1', 'xhigh'): 'xhigh',
      ('claude-newname-7-1', 'ultra'): 'ultra',
      ('other-vendor-model', 'xhigh'): 'xhigh',
    };
    for (final MapEntry(key: (modelId, effort), value: expected)
        in cases.entries) {
      test('"$effort" is sent to $modelId as $expected', () async {
        final sent = await _send(
          modelId,
          options: AnthropicLanguageModelOptions(effort: effort).toMap(),
        );
        final config = sent.body['output_config'] as Map?;
        expect(config?['effort'], expected);
        expect(sent.warnings, [
          if (expected == null)
            'unsupported:effort'
          else if (expected != effort)
            'compatibility:effort',
        ]);
      });
    }
  });

  group('sampling settings', () {
    for (final modelId in [
      ..._alwaysThinking,
      ..._unknownClaude,
      'claude-haiku-5-5',
      'claude-sonnet-5-5',
      'claude-sonnet-5',
      'claude-opus-4-7',
      'claude-mythos-preview',
    ]) {
      test('are dropped on $modelId with one warning each', () async {
        final sent = await _send(
          modelId,
          temperature: 0.2,
          topP: 0.9,
          topK: 40,
        );
        expect(sent.body, isNot(contains('temperature')));
        expect(sent.body, isNot(contains('top_p')));
        expect(sent.body, isNot(contains('top_k')));
        expect(sent.warnings, [
          'unsupported:temperature',
          'unsupported:topP',
          'unsupported:topK',
        ]);
      });
    }

    for (final modelId in _budgetModels) {
      test('are sent to $modelId', () async {
        final sent = await _send(modelId, temperature: 0.2, topK: 40);
        expect(sent.body['temperature'], 0.2);
        expect(sent.body['top_k'], 40);
        expect(sent.warnings, isEmpty);
        final topP = await _send(modelId, topP: 0.9);
        expect(topP.body['top_p'], 0.9);
        expect(topP.warnings, isEmpty);
      });
    }

    test('drop topP next to temperature from Claude 4.5 on', () async {
      final sent = await _send('claude-haiku-4-5', temperature: 0.2, topP: 0.9);
      expect(sent.body['temperature'], 0.2);
      expect(sent.body, isNot(contains('top_p')));
      expect(sent.warnings, ['unsupported:topP']);

      final older = await _send(
        'claude-3-7-sonnet-20250219',
        temperature: 0.2,
        topP: 0.9,
      );
      expect(older.body['top_p'], 0.9);
      expect(older.warnings, isEmpty);
    });

    test('keep only the values that work with thinking', () async {
      for (final thinking in const [
        AnthropicThinkingOptions(budgetTokens: 1024),
        AnthropicThinkingOptions(adaptive: true),
      ]) {
        final dropped = await _send(
          'claude-sonnet-4-6',
          thinking: thinking,
          temperature: 0.2,
          topP: 0.5,
          topK: 40,
        );
        expect(dropped.body, isNot(contains('temperature')));
        expect(dropped.body, isNot(contains('top_p')));
        expect(dropped.body, isNot(contains('top_k')));
        expect(dropped.warnings, [
          'unsupported:temperature',
          'unsupported:topP',
          'unsupported:topK',
        ]);

        final kept = await _send(
          'claude-sonnet-4-6',
          thinking: thinking,
          topP: 0.95,
        );
        expect(kept.body['top_p'], 0.95);
        expect(kept.warnings, isEmpty);
        final one = await _send(
          'claude-sonnet-4-6',
          thinking: thinking,
          temperature: 1,
        );
        expect(one.body['temperature'], 1);
        expect(one.warnings, isEmpty);
      }
    });

    test('limit temperature to the highest value Claude accepts', () async {
      final sent = await _send('claude-haiku-4-5', temperature: 1.5);
      expect(sent.body['temperature'], 1);
      expect(sent.warnings, ['compatibility:temperature']);
    });

    test('are sent unchanged to another vendor', () async {
      final sent = await _send(
        'vendor/model-5-6',
        temperature: 1.5,
        topP: 0.5,
        topK: 40,
      );
      expect(sent.body['temperature'], 1.5);
      expect(sent.body['top_p'], 0.5);
      expect(sent.body['top_k'], 40);
      expect(sent.warnings, isEmpty);
    });

    test('that the API does not have add a warning', () async {
      final sent = await _send(
        'claude-haiku-4-5',
        seed: 7,
        presencePenalty: 0.1,
        frequencyPenalty: 0.1,
      );
      expect(sent.warnings, [
        'unsupported:presencePenalty',
        'unsupported:frequencyPenalty',
        'unsupported:seed',
      ]);
    });
  });

  group('raw API fields in provider options', () {
    test('are sent as they are and add no warning', () async {
      const raw = {
        'thinking': {'type': 'enabled', 'budget_tokens': 2048},
        'temperature': 0.3,
        'top_p': 0.4,
        'top_k': 5,
        'output_config': {'effort': 'max'},
      };
      for (final modelId in ['claude-opus-5-6', 'claude-haiku-4-5']) {
        final sent = await _send(modelId, options: raw);
        for (final MapEntry(:key, :value) in raw.entries) {
          expect(sent.body[key], value, reason: '$modelId $key');
        }
        expect(sent.warnings, isEmpty);
      }
    });

    test('differ from typed thinking that serialises the same way', () async {
      final typed = _budget(2048).toMap();
      expect(jsonDecode(jsonEncode(typed)), {
        'thinking': {'type': 'enabled', 'budget_tokens': 2048},
      });
      final fromTyped = await _send('claude-opus-5-6', options: {...typed});
      expect(fromTyped.body['thinking'], {'type': 'adaptive'});
      final fromRaw = await _send(
        'claude-opus-5-6',
        options: (jsonDecode(jsonEncode(typed)) as Map).cast(),
      );
      expect(fromRaw.body['thinking'], {
        'type': 'enabled',
        'budget_tokens': 2048,
      });
    });
  });

  test('a request without a system prompt has no system field', () async {
    final sent = await _send('claude-haiku-5-5');
    expect(sent.body, isNot(contains('system')));
  });

  group('settings that nothing can replace', () {
    test('a forced tool choice is sent as it is', () async {
      final any = await _send(
        'claude-opus-5-6',
        toolChoice: const ToolChoiceRequired(),
      );
      expect(any.body['tool_choice'], {'type': 'any'});
      expect(any.warnings, isEmpty);
    });

    test('a final assistant message is sent as it is', () async {
      final sent = await _send(
        'claude-opus-5-6',
        messages: const [
          LanguageModelV4Message(
            role: LanguageModelV4Role.assistant,
            content: [LanguageModelV4TextPart(text: '{')],
          ),
        ],
      );
      expect((sent.body['messages'] as List).last, {
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': '{'},
        ],
      });
      expect(sent.warnings, isEmpty);
    });

    test('structured output uses neither of them', () async {
      final adapter = _Adapter();
      await generateText(
        model: _model('claude-opus-5-6', adapter),
        prompt: 'x',
        output: Output.object(
          schema: Schema<Map<String, dynamic>>(
            jsonSchema: const {'type': 'object'},
            fromJson: (json) => json,
          ),
        ),
      );
      expect(adapter.body, isNot(contains('tool_choice')));
      expect((adapter.body['messages'] as List).last['role'], 'user');
      expect((adapter.body['output_config'] as Map)['format'], isNotNull);
    });
  });

  group('warnings reach the caller', () {
    test('of generateText and streamText', () async {
      final generated = await generateText(
        model: _model('claude-haiku-5-5', _Adapter()),
        prompt: 'x',
        temperature: 0.2,
      );
      expect(_describe(generated.warnings), ['unsupported:temperature']);
      final streamed = await streamText(
        model: _model('claude-haiku-5-5', _Adapter()),
        prompt: 'x',
        temperature: 0.2,
      );
      await streamed.stream.drain<void>();
      expect(_describe(await streamed.warnings), ['unsupported:temperature']);
    });

    for (final (name, sse) in [
      ('ends without events', ''),
      ('ends early', 'data: {"type":"message_start","message":{}}\n\n'),
      (
        'emits an error event',
        'data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}\n\n',
      ),
    ]) {
      test('of a stream that $name', () async {
        final result = await _model('claude-haiku-5-5', _Adapter(sse: sse))
            .doStream(
              LanguageModelV4CallOptions(
                prompt: userPrompt('x'),
                temperature: 0.2,
              ),
            );
        final parts = await result.stream.toList();
        expect(_describe((parts.first as StreamPartStreamStart).warnings), [
          'unsupported:temperature',
        ]);
        expect(parts.last, isA<StreamPartError>());
      });
    }

    test('of a stream that fails before sending any events', () async {
      final result =
          await _model(
            'claude-haiku-5-5',
            _Adapter(
              sseStream: Stream<Uint8List>.error(StateError('stream broke')),
            ),
          ).doStream(
            LanguageModelV4CallOptions(
              prompt: userPrompt('x'),
              temperature: 0.2,
            ),
          );
      final parts = await result.stream.toList();
      expect(_describe((parts.first as StreamPartStreamStart).warnings), [
        'unsupported:temperature',
      ]);
      expect(parts.last, isA<StreamPartError>());
    });
  });

  group('responses of current models', () {
    const reasons = {
      'refusal': LanguageModelV4FinishReason.contentFilter,
      'model_context_window_exceeded': LanguageModelV4FinishReason.length,
      'server_timeout': LanguageModelV4FinishReason.length,
      'schema_enforcement_failed': LanguageModelV4FinishReason.error,
      'pause_turn': LanguageModelV4FinishReason.other,
    };
    for (final MapEntry(key: raw, value: expected) in reasons.entries) {
      test('map the stop reason $raw to ${expected.name}', () async {
        final options = LanguageModelV4CallOptions(prompt: userPrompt('x'));
        final generated = await _model(
          'claude-opus-5-6',
          _Adapter(stopReason: raw),
        ).doGenerate(options);
        expect(generated.finishReason, expected);
        expect(generated.rawFinishReason, raw);
        final streamed = await _model(
          'claude-opus-5-6',
          _Adapter(stopReason: raw),
        ).doStream(options);
        final finish = (await streamed.stream.toList())
            .whereType<StreamPartFinish>()
            .single;
        expect(finish.finishReason, expected);
        expect(finish.rawFinishReason, raw);
      });
    }

    test('report thinking tokens apart from text tokens', () async {
      final options = LanguageModelV4CallOptions(prompt: userPrompt('x'));
      final generated = await _model(
        'claude-opus-5-6',
        _Adapter(),
      ).doGenerate(options);
      final streamed = await _model(
        'claude-opus-5-6',
        _Adapter(),
      ).doStream(options);
      final finish = (await streamed.stream.toList())
          .whereType<StreamPartFinish>()
          .single;
      for (final usage in [generated.usage, finish.usage]) {
        expect(usage.outputTokens.total, 30);
        expect(usage.outputTokens.reasoning, 20);
        expect(usage.outputTokens.text, 10);
      }
    });

    test(
      'keep earlier thinking tokens when a later delta has empty output details',
      () async {
        final sse = [
          {
            'type': 'message_start',
            'message': {
              'id': 'msg_1',
              'usage': {
                'input_tokens': 5,
                'output_tokens': 25,
                'output_tokens_details': {'thinking_tokens': 20},
              },
            },
          },
          {
            'type': 'message_delta',
            'delta': {'stop_reason': 'end_turn'},
            'usage': {'output_tokens': 30, 'output_tokens_details': {}},
          },
        ].map((event) => 'data: ${jsonEncode(event)}\n\n').join();
        final streamed = await _model(
          'claude-opus-5-6',
          _Adapter(sse: sse),
        ).doStream(LanguageModelV4CallOptions(prompt: userPrompt('x')));
        final finish = (await streamed.stream.toList())
            .whereType<StreamPartFinish>()
            .single;
        expect(finish.usage.outputTokens.total, 30);
        expect(finish.usage.outputTokens.reasoning, 20);
        expect(finish.usage.outputTokens.text, 10);
      },
    );
  });
}

AnthropicThinkingOptions _budget(int tokens) =>
    AnthropicThinkingOptions(budgetTokens: tokens);

typedef _Sent = ({Map<String, dynamic> body, List<String> warnings});

/// Sends one request through generate and one through stream, checks that both
/// have the same body and the same warnings, and returns them.
Future<_Sent> _send(
  String modelId, {
  AnthropicThinkingOptions? thinking,
  Map<String, dynamic>? options,
  LanguageModelV4Reasoning reasoning = LanguageModelV4Reasoning.providerDefault,
  LanguageModelV4ToolChoice? toolChoice,
  List<LanguageModelV4Message> messages = const [],
  int? maxOutputTokens,
  double? temperature,
  double? topP,
  int? topK,
  int? seed,
  double? presencePenalty,
  double? frequencyPenalty,
}) async {
  final native = options ?? thinking?.toMap();
  final callOptions = LanguageModelV4CallOptions(
    prompt: LanguageModelV4Prompt(
      messages: [...userPrompt('x').messages, ...messages],
    ),
    providerOptions: native == null ? null : {'anthropic': native},
    reasoning: reasoning,
    toolChoice: toolChoice,
    maxOutputTokens: maxOutputTokens,
    temperature: temperature,
    topP: topP,
    topK: topK,
    seed: seed,
    presencePenalty: presencePenalty,
    frequencyPenalty: frequencyPenalty,
  );
  final adapter = _Adapter();
  final model = _model(modelId, adapter);

  final generated = await model.doGenerate(callOptions);
  final body = adapter.body;
  final warnings = _describe(generated.warnings);

  final streamed = await model.doStream(callOptions);
  final start = (await streamed.stream.toList()).first as StreamPartStreamStart;
  expect(adapter.body, {...body, 'stream': true});
  expect(_describe(streamed.warnings), warnings);
  expect(_describe(start.warnings), warnings);

  return (body: body, warnings: warnings);
}

List<String> _describe(List<LanguageModelV4Warning> warnings) => [
  for (final warning in warnings)
    switch (warning) {
      LanguageModelV4UnsupportedWarning(:final feature) ||
      LanguageModelV4CompatibilityWarning(
        :final feature,
      ) => '${warning.type}:$feature',
      _ => warning.type,
    },
];

LanguageModelV4 _model(String modelId, _Adapter adapter) => AnthropicProvider(
  apiKey: 'test',
  client: Dio(BaseOptions(baseUrl: 'https://anthropic.test/v1'))
    ..httpClientAdapter = adapter,
).call(modelId);

/// Records the last request body and answers like the Messages API.
class _Adapter implements HttpClientAdapter {
  _Adapter({this.stopReason = 'end_turn', this.sse, this.sseStream});

  final String stopReason;
  final String? sse;
  final Stream<Uint8List>? sseStream;
  late Map<String, dynamic> body;

  static const _usage = {
    'input_tokens': 5,
    'output_tokens': 30,
    'output_tokens_details': {'thinking_tokens': 20},
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    body = (jsonDecode(await utf8.decoder.bind(requestStream!).join()) as Map)
        .cast<String, dynamic>();
    if (body['stream'] != true) {
      return _respond(
        'application/json',
        jsonEncode({
          'content': [
            {'type': 'text', 'text': '{}'},
          ],
          'stop_reason': stopReason,
          'usage': _usage,
        }),
      );
    }
    if (sseStream != null) {
      return ResponseBody(
        sseStream!,
        200,
        headers: {
          'content-type': ['text/event-stream'],
        },
      );
    }
    final events = [
      {
        'type': 'message_start',
        'message': {
          'id': 'msg_1',
          'usage': {'input_tokens': 5, 'output_tokens': 1},
        },
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': '{}'},
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': _usage,
      },
    ];
    return _respond(
      'text/event-stream',
      sse ?? events.map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
    );
  }

  ResponseBody _respond(String contentType, String text) =>
      ResponseBody.fromString(
        text,
        200,
        headers: {
          'content-type': [contentType],
        },
      );

  @override
  void close({bool force = false}) {}
}
