import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

const _model = 'gemini-3.8-flash-lite-tts';

Map<String, Object?> _audio(String mimeType, List<int> bytes) => {
  'inlineData': {'mimeType': mimeType, 'data': base64Encode(bytes)},
};

FakeGemini _answer(String mimeType, List<int> bytes) => FakeGemini([
  candidate([_audio(mimeType, bytes)]),
]);

void main() {
  test('sends the text and the default voice, and returns the WAV', () async {
    final wav = ascii.encode('RIFF....WAVE');
    final gemini = _answer('audio/wav', wav);
    final google = gemini.provider();

    final result = await generateSpeech(
      model: google.speech(_model),
      text: 'Hello!',
      headers: {'x-trace': '1', 'x-goog-api-key': 'ignored'},
    );

    expect(result.audio, wav);
    expect(result.mediaType, 'audio/wav');
    final request = gemini.requests.single;
    expect(
      request.uri.toString(),
      'https://gemini.test/v1beta/models/$_model:generateContent',
    );
    expect(request.headers['x-goog-api-key'], 'secret');
    expect(request.headers['x-trace'], '1');
    expect(gemini.body, {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': 'Hello!'},
          ],
        },
      ],
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        'speechConfig': {
          'voiceConfig': {'voice': 'Kore'},
        },
      },
    });
    final model = google.speech(_model);
    expect(
      [model.provider, model.modelId, model.specificationVersion],
      ['google', _model, 'v1'],
    );
  });

  test('puts a WAV header on raw PCM, with the rate of the response', () async {
    for (final (mimeType, rate, channels) in [
      ('audio/L16;codec=pcm;rate=24000', 24000, 1),
      ('audio/l16; rate=16000; channels=2', 16000, 2),
      ('audio/l16', 24000, 1),
    ]) {
      final pcm = [1, 2, 3, 4, 5, 6, 7, 8];
      final result = await generateSpeech(
        model: _answer(mimeType, pcm).provider().speech(_model),
        text: 'Hello!',
        format: 'wav',
      );

      expect(result.mediaType, 'audio/wav');
      final header = ByteData.sublistView(result.audio);
      String text(int offset) =>
          ascii.decode(result.audio.sublist(offset, offset + 4));
      int u16(int offset) => header.getUint16(offset, Endian.little);
      int u32(int offset) => header.getUint32(offset, Endian.little);
      expect(
        [text(0), text(8), text(12), text(36)],
        ['RIFF', 'WAVE', 'fmt ', 'data'],
      );
      expect(u32(4), result.audio.length - 8);
      expect(u32(16), 16);
      expect(u16(20), 1, reason: 'PCM');
      expect(u16(22), channels);
      expect(u32(24), rate);
      expect(u32(28), rate * channels * 2, reason: 'bytes per second');
      expect(u16(32), channels * 2, reason: 'bytes per frame');
      expect(u16(34), 16, reason: 'bits per sample');
      expect(u32(40), pcm.length);
      expect(result.audio.sublist(44), pcm);
    }
  });

  test('joins raw PCM that arrives in several parts', () async {
    final gemini = FakeGemini([
      candidate([
        _audio('audio/l16; rate=24000', [1, 2]),
        _audio('audio/l16; rate=24000', [3, 4]),
      ]),
    ]);
    final result = await generateSpeech(
      model: gemini.provider().speech(_model),
      text: 'Hello!',
    );
    expect(result.audio.sublist(44), [1, 2, 3, 4]);
  });

  for (final (format, sent, returned, mediaType) in [
    (
      'pcm',
      'AUDIO_L16',
      'audio/l16; rate=24000; channels=1',
      'audio/l16; rate=24000; channels=1',
    ),
    ('MP3', 'AUDIO_MP3', 'audio/mp3; rate=44100; channels=1', 'audio/mpeg'),
    (
      'mulaw',
      'AUDIO_MULAW',
      'audio/mulaw; rate=8000; channels=1',
      'audio/mulaw; rate=8000; channels=1',
    ),
    (
      'alaw',
      'AUDIO_ALAW',
      'audio/alaw; rate=8000; channels=1',
      'audio/alaw; rate=8000; channels=1',
    ),
  ]) {
    test('returns $format bytes unchanged with their media type', () async {
      final gemini = _answer(returned, [1, 2, 3, 4]);
      final result = await generateSpeech(
        model: gemini.provider().speech(_model),
        text: 'Hello!',
        voice: 'Puck',
        format: format,
        speed: 1,
      );
      expect(result.audio, [1, 2, 3, 4]);
      expect(result.mediaType, mediaType);
      expect(gemini.generationConfig['responseFormat'], {
        'audio': {'mimeType': sent},
      });
      expect(gemini.generationConfig['speechConfig'], {
        'voiceConfig': {'voice': 'Puck'},
      });
    });
  }

  test('sends the style, and merges a raw generationConfig', () async {
    final gemini = _answer('audio/wav', [1]);
    await generateSpeech(
      model: gemini.provider().speech(_model),
      text: 'Hello!',
      providerOptions: {
        'google': {
          'style': 'calm',
          'generationConfig': {'seed': 3},
          'labels': {'a': 'b'},
        },
      },
    );
    final contents = gemini.body['contents'] as List;
    expect((contents.single as Map)['parts'], [
      {
        'text': 'Hello!',
        'speechMetadata': {'style': 'calm'},
      },
    ]);
    expect(gemini.generationConfig['seed'], 3);
    expect(gemini.generationConfig['responseModalities'], ['AUDIO']);
    expect(gemini.body['labels'], {'a': 'b'});
    expect(gemini.body.containsKey('style'), isFalse);
  });

  test('rejects a speed or format that Gemini does not have', () async {
    final gemini = _answer('audio/wav', [1]);
    final model = gemini.provider().speech(_model);
    await expectLater(
      generateSpeech(model: model, text: 'Hello!', speed: 1.5),
      throwsA(
        isA<UnsupportedError>().having(
          (e) => e.message,
          'message',
          contains('speed'),
        ),
      ),
    );
    await expectLater(
      generateSpeech(model: model, text: 'Hello!', format: 'flac'),
      throwsA(
        isA<UnsupportedError>().having(
          (e) => e.message,
          'message',
          contains('"flac"'),
        ),
      ),
    );
    expect(gemini.requests, isEmpty);
  });

  test('says why a response has no audio', () async {
    for (final (response, reason) in [
      (candidate([], finishReason: 'OTHER'), ' (OTHER)'),
      (
        {
          'promptFeedback': {'blockReason': 'SAFETY'},
        },
        ' (SAFETY)',
      ),
      (<String, Object?>{}, ''),
      (
        candidate([
          {'text': 'no'},
          _audio('audio/wav', []),
        ], finishReason: null),
        '',
      ),
    ]) {
      await expectLater(
        generateSpeech(
          model: FakeGemini([response]).provider().speech(_model),
          text: 'Hello!',
        ),
        throwsA(
          isA<AiApiCallError>()
              .having(
                (e) => e.message,
                'message',
                'Google returned no audio$reason.',
              )
              .having((e) => e.url, 'url', isNot(contains('secret'))),
        ),
      );
    }
  });

  test('rejects a malformed response', () async {
    for (final response in <Object>[
      {'candidates': 'x'},
      candidate([
        {
          'inlineData': {'mimeType': 'audio/wav', 'data': '!'},
        },
      ]),
      candidate([
        {
          'inlineData': {'data': 'AAAA'},
        },
      ]),
      candidate([
        _audio('audio/wav', [1]),
        _audio('audio/wav', [2]),
      ]),
    ]) {
      await expectLater(
        generateSpeech(
          model: FakeGemini([response]).provider().speech(_model),
          text: 'Hello!',
        ),
        throwsA(
          isA<AiApiCallError>().having(
            (e) => e.message,
            'message',
            'Google returned an invalid 2xx response body.',
          ),
        ),
      );
    }
  });

  test('explains a retired model and keeps the API error', () async {
    const message = 'models/$_model is not found for API version v1beta.';
    final gemini = FakeGemini([
      {
        'error': {'code': 404, 'status': 'NOT_FOUND', 'message': message},
      },
    ], statusCode: 404);
    await expectLater(
      generateSpeech(model: gemini.provider().speech(_model), text: 'Hello!'),
      throwsA(
        isA<AiApiCallError>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.url, 'url', isNot(contains('secret')))
            .having(
              (e) => e.message,
              'message',
              allOf(startsWith(message), contains('docs/deprecations')),
            ),
      ),
    );
  });

  test('stops the HTTP request when the caller cancels', () async {
    final adapter = _HangingAdapter();
    final client = Dio(BaseOptions(baseUrl: 'https://gemini.test'))
      ..httpClientAdapter = adapter;
    addTearDown(() => client.close(force: true));
    final token = CancellationToken();
    final speech = generateSpeech(
      model: GoogleGenerativeAIProvider(
        apiKey: 'secret',
        client: client,
      ).speech(_model),
      text: 'Hello!',
      abortSignal: token,
    );
    final failure = expectLater(
      speech,
      throwsA(isA<AiOperationCancelledError>()),
    );
    await adapter.started.future;
    token.cancel();
    await failure;
    await adapter.cancelled.future;
  });
}

class _HangingAdapter implements HttpClientAdapter {
  final started = Completer<void>();
  final cancelled = Completer<void>();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    started.complete();
    cancelFuture!.whenComplete(cancelled.complete);
    return Completer<ResponseBody>().future;
  }

  @override
  void close({bool force = false}) {}
}
