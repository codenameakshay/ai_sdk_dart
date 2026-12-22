import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

// The key that FakeGemini.provider() uses.
const _key = 'secret';

typedef _Call =
    Future<void> Function(
      GoogleGenerativeAIProvider google,
      Map<String, String>? headers,
    );

LanguageModelV4CallOptions _languageOptions(Map<String, String>? headers) =>
    LanguageModelV4CallOptions(
      prompt: const LanguageModelV4Prompt(
        messages: [
          LanguageModelV4Message(
            role: LanguageModelV4Role.user,
            content: [LanguageModelV4TextPart(text: 'hi')],
          ),
        ],
      ),
      headers: headers,
    );

final _text = candidate([
  {'text': 'ok'},
]);

/// Each call that sends the key, with a response that it accepts. A streamed
/// error is thrown, so all calls fail in the same way.
final Map<String, (Object, _Call)> _calls = {
  'generate': (
    _text,
    (google, headers) =>
        google('gemini-helium').doGenerate(_languageOptions(headers)),
  ),
  'stream': (
    _text,
    (google, headers) async {
      final result = await google(
        'gemini-helium',
      ).doStream(_languageOptions(headers));
      await for (final part in result.stream) {
        if (part is StreamPartError) throw part.error;
      }
    },
  ),
  'embedding': (
    {
      'embeddings': [
        {
          'values': [1],
        },
      ],
    },
    (google, headers) => google
        .embedding('gemini-embedding-2')
        .doEmbed(
          EmbeddingModelV2CallOptions(values: const ['hi'], headers: headers),
        ),
  ),
  'speech': (
    candidate([
      {
        'inlineData': {'mimeType': 'audio/wav', 'data': 'AAAA'},
      },
    ]),
    (google, headers) => google
        .speech('gemini-3.8-flash-lite-tts')
        .doGenerate(SpeechModelV1CallOptions(text: 'hi', headers: headers)),
  ),
};

void main() {
  for (final MapEntry(key: name, value: (response, call)) in _calls.entries) {
    group('the $name call', () {
      test('sends the API key in the header and not in the URL', () async {
        final gemini = FakeGemini([response]);
        await call(gemini.provider(), null);
        final request = gemini.requests.single;
        expect(request.headers['x-goog-api-key'], _key);
        expect(request.uri.queryParameters, isNot(contains('key')));
        expect(request.uri.toString(), isNot(contains(_key)));
      });

      test('keeps its own key when the caller sets that header', () async {
        for (final header in ['x-goog-api-key', 'X-Goog-Api-Key']) {
          final gemini = FakeGemini([response]);
          await call(gemini.provider(), {header: 'other', 'x-trace': '1'});
          final headers = gemini.requests.single.headers;
          expect(
            [
              for (final entry in headers.entries)
                if (entry.key.toLowerCase() == 'x-goog-api-key') entry.value,
            ],
            [_key],
          );
          expect(headers['x-trace'], '1');
        }
      });

      for (final MapEntry(key: failure, value: (statusCode, body)) in {
        'an HTTP error': (
          400,
          {
            'error': {'code': 400, 'message': 'Bad request.'},
          },
        ),
        'an unknown model': (
          404,
          {
            'error': {
              'code': 404,
              'message':
                  'gemini-helium gemini-embedding-2 '
                  'gemini-3.8-flash-lite-tts is not found.',
            },
          },
        ),
        'an invalid 2xx body': (200, {'candidates': 1, 'embeddings': 1}),
        if (name == 'stream') 'a stream that ends early': (200, <Object>[]),
        'a failed connection': (200, Exception('connection refused')),
      }.entries) {
        test('keeps the key out of the error after $failure', () async {
          final gemini = FakeGemini([body], statusCode: statusCode);
          await expectLater(
            call(gemini.provider(), null),
            throwsA(
              isA<AiApiCallError>()
                  .having((e) => e.url, 'url', isNotNull)
                  .having((e) => e.url, 'url', isNot(contains(_key)))
                  .having((e) => e.message, 'message', isNot(contains(_key)))
                  .having((e) => '$e', 'toString()', isNot(contains(_key))),
            ),
          );
        });
      }
    });
  }
}
