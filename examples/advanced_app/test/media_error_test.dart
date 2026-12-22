import 'dart:async';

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
}
