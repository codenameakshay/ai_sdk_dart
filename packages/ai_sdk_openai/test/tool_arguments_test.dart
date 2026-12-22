import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  for (final MapEntry(key: name, value: (pieces, input)) in _cases.entries) {
    test('a streamed tool call with $name has the input $input', () async {
      expect(await _streamedInput(_model(pieces)), input);
    });
    test('a streamed call with $name that has no item end has it', () async {
      expect(await _streamedInput(_model(pieces, itemDone: false)), input);
    });
    test('a streamed call with $name ended only by output_item.done without '
        'arguments keeps buffered deltas', () async {
      expect(
        await _streamedInput(
          _model(pieces, argumentsDone: false, omitDoneArguments: true),
        ),
        input,
      );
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

LanguageModelV4 _model(
  List<String> pieces, {
  bool itemDone = true,
  bool argumentsDone = true,
  bool omitDoneArguments = false,
}) {
  final call = {
    'type': 'function_call',
    'id': 'item-1',
    'call_id': 'call-1',
    'name': 'now',
    'arguments': pieces.join(),
  };
  final doneCall = omitDoneArguments
      ? (Map<String, Object?>.from(call)..remove('arguments'))
      : call;
  final response = {
    'id': 'response-1',
    'status': 'completed',
    'output': [call],
  };
  return OpenAIProvider(
    apiKey: 'test',
    baseUrl: 'https://openai.test/v1',
    client: Dio()
      ..httpClientAdapter = _Adapter(
        (request) => (request.data as Map)['stream'] == true
            ? _body(
                _sse([
                  {
                    'type': 'response.output_item.added',
                    'item': {...call, 'arguments': ''},
                  },
                  for (final piece in pieces)
                    {
                      'type': 'response.function_call_arguments.delta',
                      'item_id': 'item-1',
                      'delta': piece,
                    },
                  if (argumentsDone)
                    {
                      'type': 'response.function_call_arguments.done',
                      'item_id': 'item-1',
                      'arguments': pieces.join(),
                    },
                  if (itemDone)
                    {'type': 'response.output_item.done', 'item': doneCall},
                  {
                    'type': 'response.completed',
                    'response': {...response, 'output': <Object>[]},
                  },
                ]),
                'text/event-stream',
              )
            : _body(jsonEncode(response), 'application/json'),
      ),
  ).responses('gpt-6-luna');
}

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

String _sse(List<Map<String, Object?>> events) =>
    events.map((event) => 'data: ${jsonEncode(event)}\n\n').join();
