import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_cohere/ai_sdk_cohere.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  for (final MapEntry(key: name, value: (pieces, input)) in _cases.entries) {
    test('a streamed tool call with $name has the input $input', () async {
      expect(await _streamedInput(_model(pieces)), input);
    });
    test('a generated tool call with $name has the input $input', () async {
      expect(await _generatedInput(_model(pieces)), input);
    });
  }
}

/// The argument text that the provider sends in pieces, and the tool input.
const _cases = <String, (List<String>, Object)>{
  'no text at all': ([], <String, dynamic>{}),
  'empty text': ([''], <String, dynamic>{}),
  'only whitespace': ([' ', '\n'], <String, dynamic>{}),
  'an empty object': (['{}'], <String, dynamic>{}),
  'an object in pieces': (['{"city":', '"Paris"}'], {'city': 'Paris'}),
  'broken JSON': (['{city}'], '{city}'),
  'a cut object': (['{"city":"Par'], '{"city":"Par'),
};

LanguageModelV4 _model(List<String> pieces) => CohereProvider(
  apiKey: 'test',
  baseUrl: 'https://cohere.test/v2',
  client: Dio(BaseOptions(baseUrl: 'https://cohere.test/v2'))
    ..httpClientAdapter = _Adapter(
      (request) => (request.data as Map)['stream'] == true
          ? _body(
              [
                _toolEvent('tool-call-start', {
                  'id': 'call-1',
                  'function': {'name': 'now'},
                }),
                for (final piece in pieces)
                  _toolEvent('tool-call-delta', {
                    'function': {'arguments': piece},
                  }),
                {'type': 'tool-call-end', 'index': 0},
                {
                  'type': 'message-end',
                  'delta': {'finish_reason': 'TOOL_CALL'},
                },
              ].map((event) => '${jsonEncode(event)}\n').join(),
              'application/json',
            )
          : _body(
              jsonEncode({
                'message': {
                  'tool_calls': [
                    {
                      'id': 'call-1',
                      'function': {'name': 'now', 'arguments': pieces.join()},
                    },
                  ],
                },
                'finish_reason': 'TOOL_CALL',
              }),
              'application/json',
            ),
    ),
).call('command-a-plus-05-2026');

Map<String, Object?> _toolEvent(String type, Map<String, Object?> call) => {
  'type': type,
  'index': 0,
  'delta': {
    'message': {'tool_calls': call},
  },
};

const _options = LanguageModelV4CallOptions(
  prompt: LanguageModelV4Prompt(messages: []),
);

Future<Object> _streamedInput(LanguageModelV4 model) async {
  final parts = await (await model.doStream(_options)).stream.toList();
  return parts.whereType<StreamPartToolCall>().single.toolCall.input;
}

Future<Object> _generatedInput(LanguageModelV4 model) async {
  final result = await model.doGenerate(_options);
  return result.content.whereType<LanguageModelV4ToolCallPart>().single.input;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);

  final ResponseBody Function(RequestOptions request) reply;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => reply(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _body(String text, String contentType) => ResponseBody.fromString(
  text,
  200,
  headers: {
    Headers.contentTypeHeader: [contentType],
  },
);
