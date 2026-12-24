import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

const _busy = AiApiCallError(
  'Overloaded',
  statusCode: 529,
  url: 'https://api.test/v1?key=SECRET',
  responseBody: '{"error":{"message":"Overloaded"},"echo":"SECRET"}',
  responseHeaders: {'x-key': 'SECRET'},
  cause: 'SECRET',
);

AiNoObjectGeneratedError _noObject(Object? cause, {String text = 'SECRET'}) =>
    AiNoObjectGeneratedError(
      message: 'No object.',
      text: text,
      response: null,
      usage: null,
      cause: cause,
    );

AiRetryError _retry(Object lastError, {int attempts = 3}) => AiRetryError(
  message: 'Retry attempts exhausted.',
  attempts: attempts,
  lastError: lastError,
);

Object _thrown(Object? Function() run) {
  try {
    run();
  } catch (error) {
    return error;
  }
  throw StateError('Nothing was thrown.');
}

class _Response {
  @override
  String toString() => 'SECRET';
}

void main() {
  test('a retry error names the attempts, the last error and its status', () {
    expect(
      '${_retry(_busy)}',
      'AiRetryError: Retry attempts exhausted. (3 attempts, last error: '
          'AiApiCallError: Overloaded (status 529))',
    );
    expect('${_retry('boom', attempts: 1)}', contains('(1 attempt, last'));
    expect(_retry(_busy).message, 'Retry attempts exhausted.');
  });

  test('an API error names the status once', () {
    expect('$_busy', 'AiApiCallError: Overloaded (status 529)');
    final noBody = AiApiCallError.fromResponse(
      statusCode: 503,
      provider: 'openai',
    );
    expect('$noBody', 'AiApiCallError: openai API error (503)');
  });

  test('an API error without a status names the cause', () async {
    final error = await apiErrorFromDioException(
      DioException.connectionError(
        requestOptions: RequestOptions(path: 'https://api.test/v1?key=SECRET'),
        reason: 'no route',
        error: Exception(
          'closed, uri = https://me:SECRET@api.test/v1?key=SECRET',
        ),
      ),
      provider: 'openai',
    );
    expect(
      '$error',
      '${error.runtimeType}: ${error.message} '
          '(cause: Error: Exception: closed, uri = https://api.test/v1)',
    );
  });

  test('an API error does not print a whole page', () {
    final error = AiApiCallError.fromResponse(
      statusCode: 502,
      body: '<html>\n${'<p>x</p>\n' * 5000}</html>',
    );
    expect('$error'.length, lessThan(300));
    expect('$error', isNot(contains('\n')));
    expect('$error', endsWith('… (status 502)'));
    expect(error.message.length, greaterThan(5000));

    final statusPastCut = AiApiCallError.fromResponse(
      statusCode: 502,
      body: '<html>${'x' * 300} 502 </html>',
    );
    expect('$statusPastCut', endsWith('… (status 502)'));

    final shortHtml = AiApiCallError.fromResponse(
      statusCode: 502,
      body: '<html>\n<body>Bad Gateway</body>\n</html>',
    );
    expect('$shortHtml', isNot(contains('\n')));
    expect('$shortHtml', endsWith('(status 502)'));
  });

  test('an API error strips URL credentials and query from message', () {
    for (final error in const [
      AiApiCallError(
        'Failed to reach https://me:SECRET@api.test/v1?key=SECRET',
      ),
      AiApiCallError(
        'Bad request for https://me:SECRET@api.test/v1?key=SECRET',
        statusCode: 400,
      ),
    ]) {
      expect('$error', isNot(contains('SECRET')));
      expect('$error', contains('https://api.test/v1'));
    }
  });

  test('each error with a cause names it', () {
    for (final error in const <AiSdkError>[
      AiNoImageGeneratedError(message: 'None.', cause: 'timeout'),
      AiNoSpeechGeneratedError(message: 'None.', cause: 'timeout'),
      AiNoTranscriptGeneratedError(message: 'None.', cause: 'timeout'),
      AiApiCallError('None.', cause: 'timeout'),
    ]) {
      expect('$error', '${error.runtimeType}: None. (cause: timeout)');
    }
    expect('${_noObject(null)}', 'AiNoObjectGeneratedError: No object.');
    expect(
      '${_noObject(StateError('No object.'))}',
      'AiNoObjectGeneratedError: No object.',
    );
  });

  group('the text does not have what the model wrote:', () {
    for (final (name, cause, expected) in [
      (
        'an SDK error',
        const AiInvalidToolInputError('Model did not return JSON: SECRET'),
        'AiInvalidToolInputError: Model did not return JSON',
      ),
      (
        'JSON',
        _thrown(() => jsonDecode('Not JSON SECRET')),
        'FormatException: ',
      ),
      (
        'JSON on the web',
        const FormatException(
          'SyntaxError: Unexpected token, "a "SECRET" b" is not valid JSON',
        ),
        'FormatException: SyntaxError: Unexpected token, "…" is not valid JSON',
      ),
      ('a number', _thrown(() => int.parse('SECRET')), 'FormatException'),
      (
        'a number on the web',
        const FormatException('SECRET', 'SECRET', 0),
        'FormatException (at character 1)',
      ),
      (
        'an enum',
        _thrown(() => ResponseType.values.byName('SECRET')),
        'ArgumentError: name: No enum value with that name',
      ),
      (
        'a type',
        _thrown(() => ('SECRET' as dynamic) as int),
        "TypeError: type 'String' is not a subtype of type 'int'",
      ),
      (
        'a missing method',
        _thrown(() => ('SECRET' as dynamic).missing('SECRET')),
        'NoSuchMethodError: ',
      ),
      ('a response', _Response(), '_Response'),
    ]) {
      test(name, () {
        final text = '${_noObject(cause)}';
        expect(text, isNot(contains('SECRET')));
        expect(text, contains('(cause: $expected'));
        expect('${_retry(_noObject(cause))}', isNot(contains('SECRET')));
      });
    }
  });

  test('the text is one line of limited length when causes are nested', () {
    Object error = StateError('x\n' * 9000);
    for (var i = 0; i < 50; i++) {
      error = _retry(_noObject(error));
      expect('$error'.length, lessThan(600));
      expect('$error', isNot(contains('\n')));
    }
  });

  test('a cut does not split a character', () {
    for (final start in ['', 'x']) {
      final text = '${_retry('$start${'😀' * 900}')}';
      expect(text.runes.where((r) => r >= 0xD800 && r <= 0xDFFF), isEmpty);
    }
  });
}
