import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_azure/ai_sdk_azure.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

import '../../ai_sdk_provider/test/support/prompts.dart';

void main() {
  for (final version in [
    '2024-02-15-preview',
    '2024-10-21',
    '2024-12-01-preview',
  ]) {
    Future<Map<String, dynamic>> limits({
      int? maxOutputTokens,
      Map<String, dynamic>? azure,
    }) async {
      final (body, _) = await _chat(
        LanguageModelV4CallOptions(
          prompt: userPrompt('hi'),
          maxOutputTokens: maxOutputTokens,
          providerOptions: azure == null ? null : {'azure': azure},
        ),
        apiVersion: version,
      );
      return {
        for (final key in body.keys)
          if (key.startsWith('max')) key: body[key],
      };
    }

    test('$version sends maxOutputTokens as max_tokens', () async {
      expect(await limits(maxOutputTokens: 24), {'max_tokens': 24});
      expect(await limits(maxOutputTokens: 24, azure: {'user': 'u'}), {
        'max_tokens': 24,
      });
    });

    test('$version sends max_completion_tokens from provider options and '
        'never both limits', () async {
      const azure = {'max_completion_tokens': 50};
      expect(await limits(azure: azure), azure);
      expect(await limits(maxOutputTokens: 24, azure: azure), azure);
    });
  }

  test('streaming sends one output token limit', () async {
    late Map<String, dynamic> body;
    final result =
        await _provider((request) {
          body = request;
          return {
            'choices': [
              {'delta': <String, Object>{}, 'finish_reason': 'stop'},
            ],
          };
        }, stream: true)('deployment').doStream(
          LanguageModelV4CallOptions(
            prompt: userPrompt('hi'),
            maxOutputTokens: 24,
            providerOptions: const {
              'azure': {'max_completion_tokens': 50},
            },
          ),
        );
    await result.stream.drain<void>();
    expect(body['max_completion_tokens'], 50);
    expect(body, isNot(contains('max_tokens')));
  });

  test('null max_completion_tokens in provider options is omitted and keeps '
      'max_tokens', () async {
    final (withLimit, _) = await _chat(
      LanguageModelV4CallOptions(
        prompt: userPrompt('hi'),
        maxOutputTokens: 24,
        providerOptions: const {
          'azure': {'max_completion_tokens': null, 'user': 'u', 'seed': null},
        },
      ),
    );
    expect(withLimit['max_tokens'], 24);
    expect(withLimit, isNot(contains('max_completion_tokens')));
    expect(withLimit['user'], 'u');
    expect(withLimit.containsKey('seed'), isTrue);
    expect(withLimit['seed'], isNull);

    final (withoutLimit, _) = await _chat(
      LanguageModelV4CallOptions(
        prompt: userPrompt('hi'),
        providerOptions: const {
          'azure': {'max_completion_tokens': null},
        },
      ),
    );
    expect(withoutLimit, isNot(contains('max_tokens')));
    expect(withoutLimit, isNot(contains('max_completion_tokens')));

    late Map<String, dynamic> streamBody;
    final streamResult =
        await _provider((request) {
          streamBody = request;
          return {
            'choices': [
              {'delta': <String, Object>{}, 'finish_reason': 'stop'},
            ],
          };
        }, stream: true)('deployment').doStream(
          LanguageModelV4CallOptions(
            prompt: userPrompt('hi'),
            maxOutputTokens: 24,
            providerOptions: const {
              'azure': {'max_completion_tokens': null},
            },
          ),
        );
    await streamResult.stream.drain<void>();
    expect(streamBody['max_tokens'], 24);
    expect(streamBody, isNot(contains('max_completion_tokens')));
  });

  test(
    'max_completion_tokens in provider options drops max_tokens from provider '
    'options',
    () async {
      final (withBoth, _) = await _chat(
        LanguageModelV4CallOptions(
          prompt: userPrompt('hi'),
          maxOutputTokens: 24,
          providerOptions: const {
            'azure': {
              'max_completion_tokens': 50,
              'max_tokens': 100,
              'user': 'u',
            },
          },
        ),
      );
      expect(withBoth['max_completion_tokens'], 50);
      expect(withBoth, isNot(contains('max_tokens')));
      expect(withBoth['user'], 'u');

      final (withNullMaxTokens, _) = await _chat(
        LanguageModelV4CallOptions(
          prompt: userPrompt('hi'),
          providerOptions: const {
            'azure': {'max_completion_tokens': 50, 'max_tokens': null},
          },
        ),
      );
      expect(withNullMaxTokens['max_completion_tokens'], 50);
      expect(withNullMaxTokens, isNot(contains('max_tokens')));

      late Map<String, dynamic> streamBody;
      final streamResult =
          await _provider((request) {
            streamBody = request;
            return {
              'choices': [
                {'delta': <String, Object>{}, 'finish_reason': 'stop'},
              ],
            };
          }, stream: true)('deployment').doStream(
            LanguageModelV4CallOptions(
              prompt: userPrompt('hi'),
              providerOptions: const {
                'azure': {'max_completion_tokens': 50, 'max_tokens': 100},
              },
            ),
          );
      await streamResult.stream.drain<void>();
      expect(streamBody['max_completion_tokens'], 50);
      expect(streamBody, isNot(contains('max_tokens')));
    },
  );

  test(
    'a deployment named after a model gets every setting unchanged',
    () async {
      final options = LanguageModelV4CallOptions(
        prompt: userPrompt('hi'),
        temperature: 0.2,
        topP: 0.8,
        stopSequences: ['END'],
        presencePenalty: 0.1,
        frequencyPenalty: 0.3,
      );
      final (body, warnings) = await _chat(options, deployment: 'gpt-6.2-sol');
      expect(body['temperature'], 0.2);
      expect(body['top_p'], 0.8);
      expect(body['stop'], ['END']);
      expect(body['presence_penalty'], 0.1);
      expect(body['frequency_penalty'], 0.3);
      expect(warnings, isEmpty);

      late Map<String, dynamic> responsesBody;
      final result =
          await _provider((body) {
                responsesBody = body;
                return {'status': 'completed', 'output': <Object>[]};
              })
              .responses('gpt-6.2-sol')
              .doGenerate(
                LanguageModelV4CallOptions(
                  prompt: userPrompt('hi'),
                  temperature: 0.2,
                  reasoning: LanguageModelV4Reasoning.none,
                ),
              );
      expect(responsesBody['temperature'], 0.2);
      expect(responsesBody['reasoning'], {'effort': 'none'});
      expect(result.warnings, isEmpty);
    },
  );

  test('chat warns about settings that it does not send', () async {
    final options = LanguageModelV4CallOptions(
      prompt: userPrompt('hi'),
      reasoning: LanguageModelV4Reasoning.high,
      topK: 5,
    );
    final (body, warnings) = await _chat(options);
    expect(body.keys, isNot(contains('reasoning_effort')));
    expect(_features(warnings), ['reasoning', 'topK']);

    final stream = await _provider(
      (_) => {
        'choices': [
          {'delta': <String, Object>{}, 'finish_reason': 'stop'},
        ],
      },
      stream: true,
    )('deployment').doStream(options);
    final start = (await stream.stream.toList())
        .whereType<StreamPartStreamStart>()
        .single;
    expect(_features(start.warnings), ['reasoning', 'topK']);
  });

  test(
    'responses preserves call reasoning when provider options add other reasoning fields',
    () async {
      late Map<String, dynamic> body;
      await _provider((request) {
            body = request;
            return {'status': 'completed', 'output': <Object>[]};
          })
          .responses('my-deployment')
          .doGenerate(
            LanguageModelV4CallOptions(
              prompt: userPrompt('hi'),
              reasoning: LanguageModelV4Reasoning.high,
              providerOptions: const {
                'azure': {
                  'reasoning': {'summary': 'auto'},
                },
              },
            ),
          );
      expect(body['reasoning'], {'effort': 'high', 'summary': 'auto'});
    },
  );

  test('responses streaming exposes warnings on the stream result', () async {
    final stream =
        await _provider(
              (_) => {
                'type': 'response.completed',
                'response': {
                  'id': 'r1',
                  'status': 'completed',
                  'output': <Object>[],
                },
              },
              stream: true,
            )
            .responses('my-deployment')
            .doStream(
              LanguageModelV4CallOptions(prompt: userPrompt('hi'), topK: 5),
            );
    final start = (await stream.stream.toList())
        .whereType<StreamPartStreamStart>()
        .single;
    expect(_features(stream.warnings), ['topK']);
    expect(_features(start.warnings), ['topK']);
  });
}

List<String> _features(List<LanguageModelV4Warning> warnings) => [
  for (final warning in warnings)
    (warning as LanguageModelV4UnsupportedWarning).feature,
];

Future<(Map<String, dynamic>, List<LanguageModelV4Warning>)> _chat(
  LanguageModelV4CallOptions options, {
  String deployment = 'deployment',
  String? apiVersion,
}) async {
  late Map<String, dynamic> body;
  final result = await _provider((request) {
    body = request;
    return {
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {'content': 'ok'},
        },
      ],
    };
  }, apiVersion: apiVersion)(deployment).doGenerate(options);
  return (body, result.warnings);
}

AzureOpenAIProvider _provider(
  Map<String, Object> Function(Map<String, dynamic> body) reply, {
  String? apiVersion,
  bool stream = false,
}) {
  const endpoint = 'https://example.openai.azure.com';
  final client = Dio()..httpClientAdapter = _Adapter(reply, stream: stream);
  return apiVersion == null
      ? AzureOpenAIProvider(endpoint: endpoint, apiKey: 'k', client: client)
      : AzureOpenAIProvider(
          endpoint: endpoint,
          apiKey: 'k',
          client: client,
          apiVersion: apiVersion,
        );
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply, {required this.stream});

  final Map<String, Object> Function(Map<String, dynamic> body) reply;
  final bool stream;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final json = jsonEncode(
      reply((options.data as Map).cast<String, dynamic>()),
    );
    return ResponseBody.fromString(
      stream ? 'data: $json\n\n' : json,
      200,
      headers: {
        'content-type': [stream ? 'text/event-stream' : 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
