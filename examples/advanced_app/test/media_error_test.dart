import 'dart:async';

import 'package:advanced_app/config.dart';
import 'package:advanced_app/media_error.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String message(Object error) => mediaErrorMessage(
    error,
    modelId: 'old-model',
    unavailableAdvice: 'Pick another.',
  );

  test('names the model and gives advice when the model is gone', () {
    for (final error in const [
      AiApiCallError('gone', statusCode: 404),
      AiApiCallError('gone', statusCode: 410),
      AiApiCallError('no access', statusCode: 403, code: 'model_not_found'),
    ]) {
      expect(
        message(error),
        allOf(
          contains('"old-model" is not available'),
          endsWith('Pick another.'),
        ),
      );
    }
  });

  test('keeps other failures apart from a missing model', () {
    expect(
      message(const AiApiCallError('Incorrect API key.', statusCode: 401)),
      'The provider rejected the request (401): Incorrect API key.',
    );
    expect(
      message(
        const AiApiCallError(
          'Busy.',
          statusCode: 503,
          code: 'model_overloaded',
          isRetryable: true,
        ),
      ),
      'The provider rejected the request (503): Busy.',
    );
    expect(
      message(const AiApiCallError('refused')),
      contains('Could not reach the provider'),
    );
    expect(
      message(TimeoutException('late')),
      contains('did not answer in time'),
    );
  });

  test(
    'formats empty media outputs and retries without raw exception names',
    () {
      final noSpeech = message(
        const AiNoSpeechGeneratedError(message: 'No speech was generated.'),
      );
      expect(noSpeech, contains('no audio'));
      expect(noSpeech, isNot(contains('AiNoSpeechGeneratedError')));

      final noTranscript = message(
        const AiNoTranscriptGeneratedError(
          message: 'No transcript was generated.',
        ),
      );
      expect(noTranscript, contains('No speech was heard'));
      expect(noTranscript, isNot(contains('AiNoTranscriptGeneratedError')));

      final retriedMissingModel = message(
        const AiRetryError(
          message: 'failed after 2 attempts',
          attempts: 2,
          lastError: AiApiCallError('gone', statusCode: 404),
        ),
      );
      expect(retriedMissingModel, contains('"old-model" is not available'));
      expect(retriedMissingModel, isNot(contains('AiRetryError')));

      final unknown = message(Exception('raw internal detail'));
      expect(unknown, isNot(contains('Exception')));
      expect(unknown, isNot(contains('raw internal detail')));
    },
  );

  test('speech server config keeps each API key on its own server', () {
    expect(
      resolveSpeechServerConfig(
        baseUrl: 'https://api.groq.com/openai/v1',
        apiKey: '',
        openAiKey: 'sk-openai',
      ),
      (apiKey: '', baseUrl: 'https://api.groq.com/openai/v1'),
    );
    expect(
      resolveSpeechServerConfig(
        baseUrl: 'https://api.groq.com/openai/v1',
        apiKey: 'gsk-speech',
        openAiKey: 'sk-openai',
      ),
      (apiKey: 'gsk-speech', baseUrl: 'https://api.groq.com/openai/v1'),
    );
    expect(
      resolveSpeechServerConfig(
        baseUrl: '',
        apiKey: 'gsk-speech',
        openAiKey: 'sk-openai',
      ),
      (apiKey: 'sk-openai', baseUrl: null),
    );
    expect(
      resolveSpeechServerConfig(
        baseUrl: '   ',
        apiKey: 'gsk-speech',
        openAiKey: '',
      ),
      (apiKey: '', baseUrl: null),
    );
  });
}
