import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  for (final MapEntry(key: name, value: (pieces, input)) in _cases.entries) {
    test('a streamed tool call with $name has the input $input', () async {
      final model = _provider((_) => _toolUse(pieces)).call('claude-haiku-5-5');
      expect(await _streamedInput(model), input);
    });
    test('a call with $name that no block stop ends has that input', () async {
      final model = _provider(
        (_) => _toolUse(pieces, blockStop: false),
      ).call('claude-haiku-5-5');
      expect(await _streamedInput(model), input);
    });
  }

  test('streamText runs a tool without arguments and replays {}', () async {
    final requests = <Map<String, dynamic>>[];
    final provider = _provider((request) {
      requests.add(request.data as Map<String, dynamic>);
      return requests.length == 1 ? _toolUse(const ['']) : _text('It is noon.');
    });
    var runs = 0;

    final result = await streamText(
      model: provider('claude-haiku-5-5'),
      prompt: 'What time is it?',
      tools: {
        'now': tool<Map<String, dynamic>, String>(
          inputSchema: Schema(
            jsonSchema: const {'type': 'object', 'properties': {}},
            fromJson: (json) => json,
          ),
          execute: (input, _) async {
            runs++;
            return '12:00';
          },
        ),
      },
      maxSteps: 2,
    );

    expect(await result.text, 'It is noon.');
    expect(runs, 1);
    expect((await result.toolResults).single.isError, isFalse);
    final replayed = (requests[1]['messages'] as List)[1]['content'] as List;
    expect(replayed.single, {
      'type': 'tool_use',
      'id': 'call-1',
      'name': 'now',
      'input': <String, dynamic>{},
    });
  });

  test('a tool that needs arguments still fails without them', () async {
    var runs = 0;
    final result = await streamText(
      model: _provider((_) => _toolUse(const [''])).call('claude-haiku-5-5'),
      prompt: 'What time is it in Paris?',
      tools: {
        'now': tool<String, String>(
          inputSchema: Schema(
            jsonSchema: const {
              'type': 'object',
              'properties': {
                'city': {'type': 'string'},
              },
              'required': ['city'],
            },
            fromJson: (json) => json['city'] as String,
          ),
          execute: (city, _) async {
            runs++;
            return '12:00';
          },
        ),
      },
    );

    expect((await result.toolResults).single.isError, isTrue);
    expect(runs, 0);
  });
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

AnthropicProvider _provider(ResponseBody Function(RequestOptions) reply) =>
    AnthropicProvider(
      apiKey: 'test',
      client: Dio(BaseOptions(baseUrl: 'https://anthropic.test/v1'))
        ..httpClientAdapter = _Adapter(reply),
    );

ResponseBody _toolUse(List<String> pieces, {bool blockStop = true}) => _body(
  _sse([
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {
        'type': 'tool_use',
        'id': 'call-1',
        'name': 'now',
        'input': <String, Object?>{},
      },
    },
    for (final piece in pieces)
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'input_json_delta', 'partial_json': piece},
      },
    if (blockStop) {'type': 'content_block_stop', 'index': 0},
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'tool_use'},
    },
  ]),
  'text/event-stream',
);

ResponseBody _text(String text) => _body(
  _sse([
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
    },
  ]),
  'text/event-stream',
);

const _options = LanguageModelV4CallOptions(
  prompt: LanguageModelV4Prompt(messages: []),
);

Future<Object> _streamedInput(LanguageModelV4 model) async {
  final parts = await (await model.doStream(_options)).stream.toList();
  return parts.whereType<StreamPartToolCall>().single.toolCall.input;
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
