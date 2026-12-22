import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

import 'support/fake_adapter.dart';

const _openAi = 'https://api.openai.com/v1';
const _otherServer = 'https://images.example/v1';

void main() {
  group('image', () {
    Future<(Map<String, dynamic>, ImageModelV3GenerateResult)> generate(
      String modelId, {
      String baseUrl = _openAi,
      ImageModelV3CallOptions options = const ImageModelV3CallOptions(
        prompt: 'a cat',
      ),
      String? reportedFormat,
    }) async {
      late Map<String, dynamic> body;
      final provider = _provider(baseUrl, (request) async {
        body = (request.data as Map).cast<String, dynamic>();
        return _json({
          'output_format': ?reportedFormat,
          'data': [
            {
              'b64_json': base64Encode([1, 2, 3]),
            },
          ],
        });
      });
      final result = await provider.image(modelId).doGenerate(options);
      return (body, result);
    }

    test('OpenAI never gets response_format, whatever the model id', () async {
      for (final model in ['gpt-image-2.6-flare', 'chatgpt-image', 'new-one']) {
        for (final host in [_openAi, 'https://eu.api.openai.com/v1']) {
          final (body, _) = await generate(model, baseUrl: host);
          expect(body, {'model': model, 'prompt': 'a cat'});
        }
      }
    });

    test(
      'another server still gets b64_json unless it is turned off',
      () async {
        final (body, _) = await generate('flux', baseUrl: _otherServer);
        expect(body['response_format'], 'b64_json');

        final (without, _) = await generate(
          'flux',
          baseUrl: _otherServer,
          options: const ImageModelV3CallOptions(
            prompt: 'a cat',
            providerOptions: {
              'openai': {'response_format': null},
            },
          ),
        );
        expect(without.keys, isNot(contains('response_format')));

        final (gptImage, _) = await generate(
          'gpt-image-2.6-flare',
          baseUrl: _otherServer,
        );
        expect(gptImage.keys, isNot(contains('response_format')));
      },
    );

    test('the media type follows the format of the image', () async {
      for (final (format, mediaType) in [
        ('png', 'image/png'),
        ('jpeg', 'image/jpeg'),
        ('webp', 'image/webp'),
        ('gif', 'image/gif'),
        ('svg', 'image/svg+xml'),
      ]) {
        final (_, reported) = await generate(
          'gpt-image-2.6-flare',
          reportedFormat: format,
        );
        expect(reported.images.single.mediaType, mediaType);

        final (body, requested) = await generate(
          'gpt-image-2.6-flare',
          options: ImageModelV3CallOptions(
            prompt: 'a cat',
            providerOptions: {
              'openai': {'output_format': format},
            },
          ),
        );
        expect(body['output_format'], format);
        expect(requested.images.single.mediaType, mediaType);
      }
    });

    test('settings that are not sent add warnings', () async {
      final (_, plain) = await generate('gpt-image-2.6-flare');
      expect(plain.warnings, isEmpty);

      final (body, result) = await generate(
        'gpt-image-2.6-flare',
        options: ImageModelV3CallOptions(
          promptObject: GenerateImagePrompt(
            text: 'a cat',
            images: [DataContentBytes(Uint8List(1))],
          ),
          aspectRatio: '16:9',
          seed: 7,
        ),
      );
      expect(body, {'model': 'gpt-image-2.6-flare', 'prompt': 'a cat'});
      expect(result.warnings, [
        contains('aspectRatio'),
        contains('seed'),
        contains('Input images'),
      ]);
    });

    test('a retired model points to a current one', () async {
      final error = await _failure(
        _provider(_openAi, _modelNotFound)
            .image('gpt-image-1')
            .doGenerate(const ImageModelV3CallOptions(prompt: 'a cat')),
      );
      _expectApiErrorIsKept(error);
      expect(error.message, contains('gpt-image-2.6-flare'));
    });

    test(
      'an error that blames the model value points to a current one',
      () async {
        final error = await _failure(
          _provider(
                _openAi,
                (_) async => _json({
                  'error': {
                    'message': "Invalid value: 'dall-e-3'.",
                    'param': 'model',
                    'code': 'invalid_value',
                  },
                }, 400),
              )
              .image('dall-e-3')
              .doGenerate(const ImageModelV3CallOptions(prompt: 'a cat')),
        );
        expect(error.message, startsWith("Invalid value: 'dall-e-3'.\n"));
        expect(error.message, contains('gpt-image-2.6-flare'));
      },
    );
  });

  group('speech', () {
    Future<Map<String, dynamic>> speak(String baseUrl, {String? voice}) async {
      late Map<String, dynamic> body;
      final provider = _provider(baseUrl, (request) async {
        body = (request.data as Map).cast<String, dynamic>();
        return ResponseBody.fromBytes([1], 200);
      });
      await provider
          .speech('gpt-4o-mini-tts')
          .doGenerate(SpeechModelV1CallOptions(text: 'hi', voice: voice));
      return body;
    }

    test('OpenAI gets a voice, because it requires one', () async {
      expect((await speak(_openAi))['voice'], 'alloy');
      expect((await speak(_openAi, voice: 'coral'))['voice'], 'coral');
      expect((await speak(_otherServer)).keys, isNot(contains('voice')));
    });

    test(
      'a retired model explains that the endpoint has no replacement',
      () async {
        final error = await _failure(
          _provider(_openAi, _modelNotFound)
              .speech('tts-1')
              .doGenerate(const SpeechModelV1CallOptions(text: 'hi')),
        );
        _expectApiErrorIsKept(error);
        expect(error.message, contains('Realtime API'));
        expect(error.message, contains("another provider's speech model"));
      },
    );

    test('a removed endpoint gets the same explanation', () async {
      final error = await _failure(
        _provider(
              _openAi,
              (_) async => _json({
                'error': {'message': 'Gone.'},
              }, 410),
            )
            .speech('tts-1')
            .doGenerate(const SpeechModelV1CallOptions(text: 'hi')),
      );
      expect(error.message, startsWith('Gone.\n'));
      expect(error.message, contains('Realtime API'));
    });
  });

  group('transcription', () {
    Future<List<(String, String)>> transcribe(
      String modelId, {
      String baseUrl = _openAi,
      String? language,
      Map<String, dynamic>? openai,
    }) async {
      late FormData form;
      final provider = _provider(baseUrl, (request) async {
        form = request.data as FormData;
        return _json({
          'text': 'hello',
          'languages': [
            {'code': 'en'},
          ],
          'usage': {'type': 'tokens', 'input_tokens': 14},
        });
      });
      final result = await provider
          .transcription(modelId)
          .doGenerate(
            TranscriptionModelV1CallOptions(
              audio: Uint8List(1),
              language: language,
              providerOptions: openai == null ? null : {'openai': openai},
            ),
          );
      expect(result.text, 'hello');
      return [
        for (final MapEntry(:key, :value) in form.fields)
          if (key != 'model') (key, value),
      ];
    }

    test('sends the language in the field that the model takes', () async {
      for (final (model, baseUrl, field) in [
        ('gpt-transcribe', _openAi, 'languages[]'),
        ('gpt-transcribe', _otherServer, 'languages[]'),
        ('a-later-model', _openAi, 'languages[]'),
        ('whisper-1', _openAi, 'language'),
        ('gpt-4o-mini-transcribe', _openAi, 'language'),
        ('whisper-large-v3', _otherServer, 'language'),
      ]) {
        expect(
          await transcribe(model, baseUrl: baseUrl, language: 'en'),
          [('response_format', 'json'), (field, 'en')],
          reason: '$model at $baseUrl',
        );
      }
    });

    test('never sends language and languages together', () async {
      expect(
        await transcribe(
          'gpt-transcribe',
          language: 'en',
          openai: {
            'languages': ['en', 'fr'],
          },
        ),
        [
          ('languages[]', 'en'),
          ('languages[]', 'fr'),
          ('response_format', 'json'),
        ],
      );
      expect(
        await transcribe(
          'gpt-transcribe',
          language: 'en',
          openai: {'language': 'fr'},
        ),
        [('response_format', 'json'), ('languages[]', 'en')],
      );
    });

    test('sends list options as repeated array fields', () async {
      expect(
        await transcribe(
          'gpt-transcribe',
          openai: {
            'keywords': ['AC-42', 'billing'],
            'include[]': ['logprobs'],
          },
        ),
        [
          ('keywords[]', 'AC-42'),
          ('keywords[]', 'billing'),
          ('include[]', 'logprobs'),
          ('response_format', 'json'),
        ],
      );
    });

    test('a retired model points to gpt-transcribe', () async {
      final error = await _failure(
        _provider(_openAi, _modelNotFound)
            .transcription('whisper-1')
            .doGenerate(TranscriptionModelV1CallOptions(audio: Uint8List(1))),
      );
      _expectApiErrorIsKept(error);
      expect(error.message, contains('use gpt-transcribe'));
    });

    test(
      'empty languages list in provider options falls back to call language',
      () async {
        expect(
          await transcribe(
            'gpt-transcribe',
            language: 'en',
            openai: {'languages': <String>[]},
          ),
          [('response_format', 'json'), ('languages[]', 'en')],
        );
      },
    );

    test('null provider options are omitted and conflicting language with '
        'languages is skipped', () async {
      expect(
        await transcribe(
          'gpt-transcribe',
          language: 'en',
          openai: {'languages': null, 'keywords': null},
        ),
        [('response_format', 'json'), ('languages[]', 'en')],
      );
      expect(
        await transcribe(
          'gpt-transcribe',
          openai: {
            'languages': ['en', 'fr'],
            'language': 'de',
          },
        ),
        [
          ('languages[]', 'en'),
          ('languages[]', 'fr'),
          ('response_format', 'json'),
        ],
      );
    });
  });

  test('provider baseUrl controls OpenAI host detection even with an '
      'unconfigured Dio client', () async {
    for (final (baseUrl, expectedHost) in [
      (null, 'api.openai.com'),
      ('https://eu.api.openai.com/v1', 'eu.api.openai.com'),
    ]) {
      late RequestOptions request;
      final provider = OpenAIProvider(
        apiKey: 'test',
        baseUrl: baseUrl,
        client: Dio()
          ..httpClientAdapter = FakeHttpAdapter((incoming) async {
            request = incoming;
            if (incoming.uri.path.endsWith('/audio/speech')) {
              return ResponseBody.fromBytes([1], 200);
            }
            if (incoming.uri.path.endsWith('/audio/transcriptions')) {
              return _json({'text': 'hello'});
            }
            return _json({
              'data': [
                {
                  'b64_json': base64Encode([1, 2, 3]),
                },
              ],
            });
          }),
      );

      await provider
          .image('chatgpt-image')
          .doGenerate(const ImageModelV3CallOptions(prompt: 'a cat'));
      expect(request.uri.host, expectedHost);
      expect(
        (request.data as Map).cast<String, dynamic>(),
        isNot(contains('response_format')),
      );

      await provider
          .speech('gpt-4o-mini-tts')
          .doGenerate(const SpeechModelV1CallOptions(text: 'hi'));
      expect(request.uri.host, expectedHost);
      expect((request.data as Map)['voice'], 'alloy');

      await provider
          .transcription('a-later-model')
          .doGenerate(
            TranscriptionModelV1CallOptions(
              audio: Uint8List(1),
              language: 'en',
            ),
          );
      expect(request.uri.host, expectedHost);
      expect(
        [
          for (final MapEntry(:key, :value)
              in (request.data as FormData).fields)
            if (key != 'model') (key, value),
        ],
        [('response_format', 'json'), ('languages[]', 'en')],
      );
    }

    late RequestOptions otherRequest;
    final otherProvider = OpenAIProvider(
      apiKey: 'test',
      baseUrl: _otherServer,
      client: Dio(BaseOptions(baseUrl: _openAi))
        ..httpClientAdapter = FakeHttpAdapter((incoming) async {
          otherRequest = incoming;
          if (incoming.uri.path.endsWith('/audio/speech')) {
            return ResponseBody.fromBytes([1], 200);
          }
          return _json({
            'data': [
              {
                'b64_json': base64Encode([1, 2, 3]),
              },
            ],
          });
        }),
    );

    await otherProvider
        .image('flux')
        .doGenerate(const ImageModelV3CallOptions(prompt: 'a cat'));
    expect(otherRequest.uri.host, 'images.example');
    expect((otherRequest.data as Map)['response_format'], 'b64_json');

    await otherProvider
        .speech('tts-1')
        .doGenerate(const SpeechModelV1CallOptions(text: 'hi'));
    expect(otherRequest.uri.host, 'images.example');
    expect((otherRequest.data as Map).keys, isNot(contains('voice')));
  });
}

const _notFoundMessage = 'The model does not exist.';

Future<ResponseBody> _modelNotFound(RequestOptions _) async => _json({
  'error': {
    'message': _notFoundMessage,
    'type': 'invalid_request_error',
    'code': 'model_not_found',
  },
}, 404);

void _expectApiErrorIsKept(AiApiCallError error) {
  expect(error.message, startsWith('$_notFoundMessage\n'));
  expect(error.statusCode, 404);
  expect(error.code, 'model_not_found');
  expect(error.type, 'invalid_request_error');
  expect(error.responseBody, contains(_notFoundMessage));
}

OpenAIProvider _provider(
  String baseUrl,
  Future<ResponseBody> Function(RequestOptions) handler,
) => OpenAIProvider(
  apiKey: 'test',
  baseUrl: baseUrl,
  client: Dio(BaseOptions(baseUrl: baseUrl))
    ..httpClientAdapter = FakeHttpAdapter(handler),
);

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    'content-type': ['application/json'],
  },
);

Future<AiApiCallError> _failure(Future<Object> call) async {
  try {
    await call;
  } on AiApiCallError catch (error) {
    return error;
  }
  throw StateError('The call did not fail.');
}
