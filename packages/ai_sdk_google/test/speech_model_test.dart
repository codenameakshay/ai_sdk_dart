import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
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

  test(
    'parses case-insensitive, quoted and non-substring PCM MIME parameters',
    () async {
      for (final (mimeType, rate, channels) in [
        ('audio/l16; bitrate=128000; rate=16000', 16000, 1),
        ('audio/L16; RATE=16000; CHANNELS=2', 16000, 2),
        ('audio/l16; rate="16000"; channels="2"', 16000, 2),
      ]) {
        final pcm = [1, 2, 3, 4, 5, 6, 7, 8];
        final result = await generateSpeech(
          model: _answer(mimeType, pcm).provider().speech(_model),
          text: 'Hello!',
          format: 'wav',
        );

        expect(result.mediaType, 'audio/wav');
        final header = ByteData.sublistView(result.audio);
        expect(header.getUint16(22, Endian.little), channels);
        expect(header.getUint32(24, Endian.little), rate);
        expect(header.getUint32(28, Endian.little), rate * channels * 2);
        expect(header.getUint16(32, Endian.little), channels * 2);
        expect(result.audio.sublist(44), pcm);
      }
    },
  );

  test('rejects non-numeric or overflowing PCM MIME parameters', () async {
    for (final mimeType in [
      'audio/l16; rate=99999999999999999999',
      'audio/l16; rate=bad',
    ]) {
      await expectLater(
        generateSpeech(
          model: _answer(mimeType, [1, 2, 3, 4]).provider().speech(_model),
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

  test(
    'rejects out-of-bounds WAV parameters and unaligned PCM frames',
    () async {
      for (final (mimeType, pcm) in <(String, List<int>)>[
        ('audio/l16; rate=0', [1, 2, 3, 4]),
        ('audio/l16; rate=24000; channels=0', [1, 2, 3, 4]),
        ('audio/l16; rate=24000; channels=32768', Uint8List(65536)),
        ('audio/l16; rate=3000000000; channels=1', [1, 2, 3, 4]),
        ('audio/l16; rate=24000; channels=1', [1, 2, 3]),
        ('audio/l16; rate=24000; channels=2', [1, 2]),
      ]) {
        await expectLater(
          generateSpeech(
            model: _answer(mimeType, pcm).provider().speech(_model),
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
    },
  );

  test('rejects mixed or inconsistent audio MIME types across parts', () async {
    for (final parts in [
      [
        _audio('audio/wav', [1, 2]),
        _audio('audio/l16; rate=24000', [3, 4]),
      ],
      [
        _audio('audio/l16; rate=24000', [1, 2]),
        _audio('audio/l16; rate=16000', [3, 4]),
      ],
    ]) {
      await expectLater(
        generateSpeech(
          model: FakeGemini([candidate(parts)]).provider().speech(_model),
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

  test('ignores trailing empty audio part after a valid WAV part', () async {
    final wav = ascii.encode('RIFF....WAVE');
    final gemini = FakeGemini([
      candidate([_audio('audio/wav', wav), _audio('audio/wav', [])]),
    ]);
    final result = await generateSpeech(
      model: gemini.provider().speech(_model),
      text: 'Hello!',
    );
    expect(result.audio, wav);
    expect(result.mediaType, 'audio/wav');
  });

  test('rejects empty or non-audio MIME types', () async {
    for (final mimeType in ['', 'image/png']) {
      await expectLater(
        generateSpeech(
          model: _answer(mimeType, [1, 2, 3, 4]).provider().speech(_model),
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

  test('joins multi-part headerless mulaw and alaw audio', () async {
    for (final (format, mimeType) in [
      ('mulaw', 'audio/mulaw; rate=8000'),
      ('alaw', 'audio/alaw; rate=8000'),
    ]) {
      final gemini = FakeGemini([
        candidate([
          _audio(mimeType, [1, 2]),
          _audio(mimeType, [3, 4]),
        ]),
      ]);
      final result = await generateSpeech(
        model: gemini.provider().speech(_model),
        text: 'Hello!',
        format: format,
      );
      expect(result.audio, [1, 2, 3, 4]);
      expect(result.mediaType, mimeType);
    }
  });

  test(
    'returns raw PCM unchanged when a non-WAV format was requested',
    () async {
      final gemini = _answer('audio/l16; rate=24000', [1, 2, 3, 4]);
      final result = await generateSpeech(
        model: gemini.provider().speech(_model),
        text: 'Hello!',
        format: 'mp3',
      );
      expect(result.audio, [1, 2, 3, 4]);
      expect(result.mediaType, 'audio/l16; rate=24000');
    },
  );

  test('normalizes mpeg and wav media type aliases', () async {
    for (final (returned, expected) in [
      ('audio/mpeg; rate=44100; channels=1', 'audio/mpeg'),
      ('audio/x-wav', 'audio/wav'),
      ('audio/wave', 'audio/wav'),
    ]) {
      final result = await generateSpeech(
        model: _answer(returned, [1, 2, 3, 4]).provider().speech(_model),
        text: 'Hello!',
      );
      expect(result.audio, [1, 2, 3, 4]);
      expect(result.mediaType, expected);
    }
  });

  test('omits empty finishReason from no-audio errors', () async {
    await expectLater(
      generateSpeech(
        model: FakeGemini([
          candidate([], finishReason: ''),
        ]).provider().speech(_model),
        text: 'Hello!',
      ),
      throwsA(
        isA<AiApiCallError>().having(
          (e) => e.message,
          'message',
          'Google returned no audio.',
        ),
      ),
    );
  });

  test('rejects null and empty 200 response bodies', () async {
    for (final body in ['', 'null']) {
      final client = Dio(BaseOptions(baseUrl: 'https://gemini.test/v1beta'))
        ..httpClientAdapter = _RawBodyAdapter(body);
      addTearDown(() => client.close(force: true));
      await expectLater(
        generateSpeech(
          model: GoogleGenerativeAIProvider(
            apiKey: 'secret',
            client: client,
          ).speech(_model),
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

  test('overrides caller x-goog-api-key headers case-insensitively', () async {
    final wav = ascii.encode('RIFF....WAVE');
    for (final headers in [
      {'x-goog-api-key': 'a', 'X-Goog-Api-Key': 'b', 'x-trace': '1'},
      {'X-Goog-Api-Key': 'b', 'x-trace': '1'},
    ]) {
      final gemini = _answer('audio/wav', wav);
      await generateSpeech(
        model: gemini.provider().speech(_model),
        text: 'Hello!',
        headers: headers,
      );
      final request = gemini.requests.single;
      expect(request.headers['x-goog-api-key'], 'secret');
      expect(request.headers['x-trace'], '1');
      expect(request.headers.keys.toList(), isNot(contains('X-Goog-Api-Key')));
    }
  });

  test(
    'detaches cancellation listener on request construction failure',
    () async {
      for (final generationConfig in <Object>[
        {1: 'bad'},
        _ThrowingMap(),
      ]) {
        final signal = _ObservableSignal();
        addTearDown(signal.events.close);
        final model = _answer('audio/wav', [1]).provider().speech(_model);
        await expectLater(
          model.doGenerate(
            SpeechModelV1CallOptions(
              text: 'Hello!',
              abortSignal: signal,
              providerOptions: {
                'google': {'generationConfig': generationConfig},
              },
            ),
          ),
          throwsA(anything),
        );
        expect(signal.active, 0);
      }
    },
  );
}

class _ThrowingMap extends MapBase<String, Object?> {
  @override
  Object? operator [](Object? key) => null;

  @override
  void operator []=(String key, Object? value) {}

  @override
  void clear() {}

  @override
  Iterable<String> get keys => throw StateError('bad generationConfig');

  @override
  Object? remove(Object? key) => null;
}

class _RawBodyAdapter implements HttpClientAdapter {
  _RawBodyAdapter(this.body);

  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body,
    200,
    headers: {
      'content-type': ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _ObservableSignal implements ObservableAbortSignal {
  final events = StreamController<void>.broadcast();
  final _cancelled = Completer<void>();
  int active = 0;

  @override
  bool get isCancelled => false;

  @override
  Future<void> get onCancelled => _cancelled.future;

  @override
  Stream<void> get cancellationEvents => Stream.multi((controller) {
    active++;
    final subscription = events.stream.listen(controller.addSync);
    controller.onCancel = () async {
      active--;
      await subscription.cancel();
    };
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
