import 'dart:convert';

import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

import '../../ai_sdk_provider/test/support/prompts.dart';
import 'support/fake_adapter.dart';

void main() {
  group('sampling settings', () {
    for (final (model, reasoning, isSent) in [
      // Reasons by default, so sampling needs an explicit "none".
      ('gpt-6-luna', LanguageModelV4Reasoning.providerDefault, false),
      ('gpt-6-luna', LanguageModelV4Reasoning.none, true),
      ('gpt-6.1-terra', LanguageModelV4Reasoning.none, true),
      ('gpt-5.6-sol', LanguageModelV4Reasoning.providerDefault, false),
      // Does not reason by default.
      ('gpt-5.4-mini', LanguageModelV4Reasoning.providerDefault, true),
      ('gpt-5.2', LanguageModelV4Reasoning.providerDefault, true),
      ('gpt-5.4-mini', LanguageModelV4Reasoning.low, false),
      // Never samples, whatever the effort.
      ('gpt-6.2-sol', LanguageModelV4Reasoning.none, false),
      ('gpt-6.3-astra', LanguageModelV4Reasoning.providerDefault, false),
      ('gpt-5.4-pro', LanguageModelV4Reasoning.providerDefault, false),
      ('gpt-7.1-nova', LanguageModelV4Reasoning.none, false),
      // Not recognised as an OpenAI reasoning model.
      ('gpt-4.1', LanguageModelV4Reasoning.providerDefault, true),
      ('chat-latest', LanguageModelV4Reasoning.providerDefault, true),
      ('ft:gpt-4.1:acme', LanguageModelV4Reasoning.providerDefault, true),
      ('llama-3', LanguageModelV4Reasoning.high, true),
    ]) {
      test('$model with ${reasoning.name} reasoning '
          '${isSent ? 'sends' : 'drops'} temperature and topP', () async {
        for (final api in _Api.values) {
          final (body, warnings) = await _generate(
            api,
            model,
            temperature: 0.2,
            topP: 0.8,
            reasoning: reasoning,
          );
          expect(body['temperature'], isSent ? 0.2 : null, reason: api.name);
          expect(body['top_p'], isSent ? 0.8 : null, reason: api.name);
          expect(
            _unsupported(warnings),
            isSent ? isEmpty : ['temperature', 'topP'],
            reason: api.name,
          );
        }
      });
    }

    test('an effort in provider options decides what is accepted', () async {
      for (final options in [
        {'reasoning_effort': 'none'},
        {'reasoningEffort': 'none'},
        {
          'reasoning': {'effort': 'none'},
        },
      ]) {
        final (body, warnings) = await _generate(
          _Api.responses,
          'gpt-6-luna',
          temperature: 0.2,
          openai: options,
        );
        expect(body['temperature'], 0.2);
        expect(body['reasoning'], {'effort': 'none'});
        expect(warnings, isEmpty);
      }
    });

    test(
      'provider options are sent even if the model may reject them',
      () async {
        for (final api in _Api.values) {
          final (body, _) = await _generate(
            api,
            'gpt-6.2-sol',
            openai: {'temperature': 0.3},
          );
          expect(body['temperature'], 0.3);
        }
      },
    );

    test('streaming drops the same settings and warns', () async {
      for (final api in _Api.values) {
        late Map<String, dynamic> body;
        final model = _model(api, 'gpt-6.2-sol', (request) async {
          body = (request.data as Map).cast<String, dynamic>();
          return ResponseBody.fromString(
            'data: ${jsonEncode({
              'type': 'response.completed',
              'response': {'status': 'completed'},
              'choices': [
                {'delta': {}, 'finish_reason': 'stop'},
              ],
            })}\n\n',
            200,
          );
        });
        final result = await model.doStream(
          LanguageModelV4CallOptions(prompt: userPrompt('hi'), temperature: 1),
        );
        final start = (await result.stream.toList())
            .whereType<StreamPartStreamStart>()
            .single;
        expect(body, isNot(contains('temperature')));
        expect(_unsupported(start.warnings), ['temperature']);
      }
    });

    test('Chat Completions drops penalties and GPT-6 stop sequences', () async {
      Future<(Map<String, dynamic>, List<LanguageModelV4Warning>)> send(
        String model,
      ) => _generate(
        _Api.chat,
        model,
        presencePenalty: 0.1,
        frequencyPenalty: 0.2,
        stop: ['END'],
        topK: 5,
      );

      final (gpt6, gpt6Warnings) = await send('gpt-6-luna');
      expect(gpt6.keys, isNot(contains('stop')));
      expect(gpt6.keys, isNot(contains('presence_penalty')));
      expect(gpt6.keys, isNot(contains('frequency_penalty')));
      expect(_unsupported(gpt6Warnings), [
        'presencePenalty',
        'frequencyPenalty',
        'stopSequences',
        'topK',
      ]);

      final (gpt5, _) = await send('gpt-5.4');
      expect(gpt5['stop'], ['END']);

      final (gpt4, gpt4Warnings) = await send('gpt-4.1');
      expect(gpt4['presence_penalty'], 0.1);
      expect(gpt4['frequency_penalty'], 0.2);
      expect(_unsupported(gpt4Warnings), ['topK']);
    });

    test('Responses warns once for a setting it never sends', () async {
      final (_, warnings) = await _generate(
        _Api.responses,
        'gpt-6-luna',
        presencePenalty: 0.1,
        stop: ['END'],
      );
      expect(_unsupported(warnings), ['stopSequences', 'presencePenalty']);
    });
  });

  group('reasoning effort', () {
    for (final (model, requested, sent) in [
      ('gpt-6-luna', LanguageModelV4Reasoning.none, 'none'),
      ('gpt-6.2-sol', LanguageModelV4Reasoning.none, 'low'),
      ('gpt-6-astra', LanguageModelV4Reasoning.none, 'low'),
      ('gpt-6.3-astra', LanguageModelV4Reasoning.minimal, 'low'),
      ('gpt-5.4', LanguageModelV4Reasoning.minimal, 'low'),
      ('gpt-5.5-pro', LanguageModelV4Reasoning.low, 'medium'),
      ('gpt-5.1', LanguageModelV4Reasoning.xhigh, 'high'),
      ('gpt-5.3-codex', LanguageModelV4Reasoning.none, 'low'),
      ('gpt-6.3-astra', LanguageModelV4Reasoning.xhigh, 'xhigh'),
      ('gpt-7', LanguageModelV4Reasoning.none, 'low'),
      ('my-model', LanguageModelV4Reasoning.minimal, 'minimal'),
    ]) {
      test('${requested.name} is sent to $model as $sent', () async {
        for (final api in _Api.values) {
          final (body, warnings) = await _generate(
            api,
            model,
            reasoning: requested,
          );
          expect(_effort(api, body), sent, reason: api.name);
          expect(
            _reasoningWarnings(warnings),
            hasLength(requested.name == sent ? 0 : 1),
            reason: api.name,
          );
        }
      });
    }

    test('an effort in provider options is sent unchanged', () async {
      for (final api in _Api.values) {
        final (body, warnings) = await _generate(
          api,
          'gpt-6.3-astra',
          reasoning: LanguageModelV4Reasoning.none,
          openai: {'reasoningEffort': 'max'},
        );
        expect(_effort(api, body), 'max');
        expect(_reasoningWarnings(warnings), isEmpty);
      }
    });

    test('Responses folds camelCase options into reasoning', () async {
      final (body, _) = await _generate(
        _Api.responses,
        'gpt-6.2-sol',
        openai: {'reasoningEffort': 'high', 'reasoningSummary': 'auto'},
      );
      expect(body['reasoning'], {'effort': 'high', 'summary': 'auto'});
      expect(body.keys, isNot(contains('reasoningEffort')));
      expect(body.keys, isNot(contains('reasoningSummary')));
    });

    test('a summary is left out of Chat Completions on OpenAI only', () async {
      final options = const OpenAILanguageModelOptions(
        reasoningEffort: 'low',
        reasoningSummary: 'auto',
      ).toMap();
      final (body, warnings) = await _generate(
        _Api.chat,
        'gpt-5.4',
        openai: options,
      );
      expect(body.keys, isNot(contains('reasoning_summary')));
      expect(body['reasoning_effort'], 'low');
      expect(_unsupported(warnings), ['reasoningSummary']);

      final (gatewayBody, gatewayWarnings) = await _generate(
        _Api.chat,
        'gpt-5.4',
        openai: options,
        baseUrl: 'https://gateway.example/v1',
      );
      expect(gatewayBody['reasoning_summary'], 'auto');
      expect(gatewayWarnings, isEmpty);
    });
  });

  group('tools on Chat Completions', () {
    for (final (model, requested, sent) in [
      // Rejects tools unless the effort is "none", even when it is not sent.
      ('gpt-6-luna', LanguageModelV4Reasoning.providerDefault, 'none'),
      ('gpt-6-sol', LanguageModelV4Reasoning.high, 'none'),
      ('gpt-6.1-terra', LanguageModelV4Reasoning.providerDefault, 'none'),
      // Rejects tools only with an explicit effort.
      ('gpt-5.6-sol', LanguageModelV4Reasoning.providerDefault, null),
      ('gpt-5.4', LanguageModelV4Reasoning.medium, 'none'),
      // Accepts tools with reasoning.
      ('gpt-5.2', LanguageModelV4Reasoning.medium, 'medium'),
      // Has no "none" to fall back to, so the API's own error is shown.
      ('gpt-6.2-sol', LanguageModelV4Reasoning.providerDefault, null),
    ]) {
      test('$model with ${requested.name} reasoning sends '
          '${sent ?? 'no'} effort', () async {
        final (body, warnings) = await _generate(
          _Api.chat,
          model,
          reasoning: requested,
          tools: [_tool],
        );
        expect(body['reasoning_effort'], sent);
        expect(body['tools'], hasLength(1));
        final changed = sent == 'none';
        expect(_reasoningWarnings(warnings), hasLength(changed ? 1 : 0));
      });
    }

    test('Responses keeps reasoning with tools', () async {
      final (body, warnings) = await _generate(
        _Api.responses,
        'gpt-6-luna',
        reasoning: LanguageModelV4Reasoning.high,
        tools: [_tool],
      );
      expect(body['reasoning'], {'effort': 'high'});
      expect(warnings, isEmpty);
    });

    test('the API error names the Responses method to use', () async {
      const message =
          'Function tools with reasoning_effort are not supported for '
          'gpt-6.2-sol in /v1/chat/completions. To use function tools, use '
          "/v1/responses or set reasoning_effort to 'none'.";
      final error = await _failure(
        _model(_Api.chat, 'gpt-6.2-sol', _error(400, message)),
      );
      expect(error.message, startsWith('$message\n'));
      expect(error.message, contains("openai.responses('gpt-6.2-sol')"));
      expect(error.statusCode, 400);
    });
  });

  test('GPT-7 on Chat Completions gets the GPT-6 warning', () async {
    final (_, warnings) = await _generate(_Api.chat, 'gpt-7');
    expect(
      warnings.whereType<LanguageModelV4CompatibilityWarning>().map(
        (warning) => warning.feature,
      ),
      ['chat-completions'],
    );
  });

  group('a model that the API does not know', () {
    const message = 'The model `gpt-4o` does not exist.';

    test('points to the replacement list and keeps the API error', () async {
      for (final api in _Api.values) {
        final error = await _failure(
          _model(api, 'gpt-4o', _error(404, message, code: 'model_not_found')),
        );
        expect(error.message, startsWith('$message\n'));
        expect(error.message, contains('/docs/deprecations'));
        expect(error.code, 'model_not_found');
        expect(error.statusCode, 404);
        expect(error.responseBody, contains(message));
        expect(error.cause, isA<DioException>());
      }
    });

    test('other errors keep the API message as is', () async {
      for (final api in _Api.values) {
        final error = await _failure(
          _model(api, 'gpt-4o', _error(429, 'Slow down.')),
        );
        expect(error.message, 'Slow down.');
        expect(error.isRetryable, isTrue);
      }
    });

    test('a plain 404 from another server is not explained', () async {
      final error = await _failure(
        _model(
          _Api.chat,
          'llama-3',
          _error(404, 'No such route.'),
          baseUrl: 'https://gateway.example/v1',
        ),
      );
      expect(error.message, 'No such route.');
    });
  });
}

enum _Api { chat, responses }

const _tool = LanguageModelV4FunctionTool(
  name: 'weather',
  inputSchema: {'type': 'object'},
);

LanguageModelV4 _model(
  _Api api,
  String modelId,
  Future<ResponseBody> Function(RequestOptions) handler, {
  String? baseUrl,
}) {
  final provider = OpenAIProvider(
    apiKey: 'test',
    baseUrl: baseUrl,
    client: Dio()..httpClientAdapter = FakeHttpAdapter(handler),
  );
  return switch (api) {
    _Api.chat => provider(modelId),
    _Api.responses => provider.responses(modelId),
  };
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    'content-type': ['application/json'],
  },
);

Future<ResponseBody> Function(RequestOptions) _error(
  int status,
  String message, {
  String? code,
}) =>
    (_) async => _json({
      'error': {'message': message, 'code': code},
    }, status);

Future<AiApiCallError> _failure(LanguageModelV4 model) async {
  try {
    await model.doGenerate(
      LanguageModelV4CallOptions(prompt: userPrompt('hi')),
    );
  } on AiApiCallError catch (error) {
    return error;
  }
  throw StateError('The call did not fail.');
}

/// Sends one call and returns the request body and the result's warnings.
Future<(Map<String, dynamic>, List<LanguageModelV4Warning>)> _generate(
  _Api api,
  String modelId, {
  double? temperature,
  double? topP,
  int? topK,
  double? presencePenalty,
  double? frequencyPenalty,
  List<String> stop = const [],
  LanguageModelV4Reasoning reasoning = LanguageModelV4Reasoning.providerDefault,
  List<LanguageModelV4Tool> tools = const [],
  Map<String, dynamic>? openai,
  String? baseUrl,
}) async {
  late Map<String, dynamic> body;
  final model = _model(api, modelId, (request) async {
    body = (request.data as Map).cast<String, dynamic>();
    return _json({
      'status': 'completed',
      'output': <Object>[],
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {'content': 'ok'},
        },
      ],
    });
  }, baseUrl: baseUrl);
  final result = await model.doGenerate(
    LanguageModelV4CallOptions(
      prompt: userPrompt('hi'),
      temperature: temperature,
      topP: topP,
      topK: topK,
      presencePenalty: presencePenalty,
      frequencyPenalty: frequencyPenalty,
      stopSequences: stop,
      reasoning: reasoning,
      tools: tools,
      providerOptions: openai == null ? null : {'openai': openai},
    ),
  );
  return (body, result.warnings);
}

Object? _effort(_Api api, Map<String, dynamic> body) => switch (api) {
  _Api.chat => body['reasoning_effort'],
  _Api.responses => (body['reasoning'] as Map?)?['effort'],
};

List<String> _unsupported(List<LanguageModelV4Warning> warnings) => [
  for (final warning in warnings)
    if (warning is LanguageModelV4UnsupportedWarning) warning.feature,
];

Iterable<LanguageModelV4Warning> _reasoningWarnings(
  List<LanguageModelV4Warning> warnings,
) => warnings.where(
  (warning) =>
      warning is LanguageModelV4CompatibilityWarning &&
      warning.feature == 'reasoning',
);
