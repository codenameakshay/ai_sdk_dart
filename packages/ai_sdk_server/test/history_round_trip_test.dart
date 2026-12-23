import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Runs [steps] through the Flutter client, asks again, and returns what the
/// first run produced and what the second one received.
Future<(Object produced, Object received)> _roundTrip(
  List<List<LanguageModelV4StreamPart>> steps, {
  ToolSet tools = const {},
}) async {
  final model = ScriptedModel([...steps, textParts('Second.')]);
  final produced = <LanguageModelV4Message>[];
  final turns = <ChatTurn>[];
  final errors = <Object>[];
  final client = remoteClient(
    handlerFor(
      model,
      tools: tools,
      onTurn: turns.add,
      onError: (error, _) => errors.add(error),
      onEnd: (event) {
        if (produced.isEmpty) produced.addAll(event.responseMessages);
      },
    ),
  );
  addTearDown(client.dispose);
  final first = await client.send(conversation().ask('One')).last;
  await client.send(first.ask('Two')).last;
  expect(errors, isEmpty);
  final received = turns.last.messages;
  return (
    describeMessages(produced),
    describeMessages(received.sublist(1, received.length - 1)),
  );
}

void main() {
  test('Anthropic thinking and its signature come back in order', () async {
    List<LanguageModelV4StreamPart> thinking(String text, String signature) => [
      const StreamPartReasoningStart(id: 'r'),
      StreamPartReasoningDelta(id: 'r', delta: text),
      StreamPartReasoningEnd(
        id: 'r',
        signature: signature,
        providerMetadata: {
          'anthropic': {'signature': signature},
        },
      ),
    ];
    final (produced, received) = await _roundTrip(
      [
        [
          ...thinking('Look it up.', 'sig-1'),
          // The adapter keeps one text id open across content blocks.
          const StreamPartTextStart(id: 'text-0'),
          const StreamPartTextDelta(id: 'text-0', delta: 'Let me see.'),
          ...thinking('Both cities.', 'sig-2'),
          const StreamPartTextDelta(id: 'text-0', delta: 'Two calls.'),
          ...callParts('c1', 'weather', {'city': 'Paris'}),
          ...callParts('c2', 'weather', {'city': 'Rome'}),
          const StreamPartTextEnd(id: 'text-0'),
          finishTools,
        ],
        // No text between the steps: only the step number tells them apart.
        [
          ...callParts('c3', 'weather', {'city': 'Oslo'}),
          finishTools,
        ],
        [
          ...thinking('', 'sig-3'),
          ...textParts('Sunny.', id: 'text-0'),
          finishStop,
        ],
      ],
      tools: {
        'weather': simpleTool((input) => {'city': input['city'], 'sky': 'sun'}),
      },
    );
    expect(received, produced);
    expect(jsonEncode(received), contains('sig-3'));
    expect(received as List, hasLength(5));
  });

  test('Gemini thought signatures come back on text and calls', () async {
    Map<String, Map<String, dynamic>> google(String signature) => {
      'google': {'thoughtSignature': signature},
    };
    final (produced, received) = await _roundTrip(
      [
        [
          const StreamPartTextStart(id: 't'),
          const StreamPartTextDelta(id: 't', delta: 'Hm.'),
          StreamPartTextEnd(id: 't', providerMetadata: google('on-text')),
          ...callParts('c1', 'now', {}, providerOptions: google('on-call')),
          finishTools,
        ],
        // Gemini can end with a signature on an empty text.
        [
          ...textParts('Done.'),
          const StreamPartTextStart(id: 'e'),
          StreamPartTextEnd(id: 'e', providerMetadata: google('on-empty')),
          finishStop,
        ],
      ],
      tools: {'now': simpleTool((_) => 'noon')},
    );
    expect(received, produced);
    for (final signature in ['on-text', 'on-call', 'on-empty']) {
      expect(jsonEncode(received), contains(signature));
    }
  });

  test('OpenAI item ids and opaque items come back', () async {
    final (produced, received) = await _roundTrip(
      [
        [
          const StreamPartReasoningStart(id: 'r'),
          const StreamPartReasoningEnd(
            id: 'r',
            providerMetadata: {
              'openai': {
                'raw': {'type': 'reasoning', 'encrypted_content': 'xyz'},
              },
            },
          ),
          const StreamPartOpaque(
            opaque: LanguageModelV4OpaquePart(
              provider: 'openai',
              raw: {'type': 'compaction', 'id': 'cmp_1'},
            ),
          ),
          // Not an object under a provider name, unlike the protocol wants.
          ...callParts('c1', 'now', {}, providerOptions: {'item_id': 'fc_1'}),
          finishTools,
        ],
        [...textParts('Done.'), finishStop],
      ],
      tools: {'now': simpleTool((_) => 'noon')},
    );
    expect(received, produced);
  });

  test('results of tools that the provider runs come back', () async {
    const call = LanguageModelV4ToolCallPart(
      toolCallId: 'ws_1',
      toolName: 'web_search',
      input: {'query': 'dart'},
      providerExecuted: true,
      providerOptions: {
        'openai': {
          'raw': {'id': 'ws_1'},
        },
      },
    );
    final (produced, received) = await _roundTrip([
      [
        const StreamPartToolCall(toolCall: call),
        const StreamPartToolResult(
          toolResult: LanguageModelV4ToolResultPart(
            toolCallId: 'ws_1',
            toolName: 'web_search',
            output: ToolResultOutputJson({
              'hits': [1.0, 2],
            }),
          ),
        ),
        const StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'ws_2',
            toolName: 'web_search',
            input: {},
            providerExecuted: true,
          ),
        ),
        const StreamPartToolResult(
          toolResult: LanguageModelV4ToolResultPart(
            toolCallId: 'ws_2',
            toolName: 'web_search',
            output: ToolResultOutputErrorJson({'code': 'max_uses_exceeded'}),
          ),
        ),
        const StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'ws_3',
            toolName: 'web_search',
            input: {},
            providerExecuted: true,
          ),
        ),
        // Marked as failed, with an ordinary JSON value.
        const StreamPartToolResult(
          toolResult: LanguageModelV4ToolResultPart(
            toolCallId: 'ws_3',
            toolName: 'web_search',
            isError: true,
            output: ToolResultOutputJson({'status': 'failed'}),
          ),
        ),
        ...textParts('Found it.'),
        finishStop,
      ],
    ]);
    expect(received, produced);
  });

  test('sources and files keep the history usable', () async {
    final (produced, received) = await _roundTrip([
      [
        const StreamPartSource(
          source: LanguageModelV4SourcePart(
            id: 's1',
            url: 'https://a.test',
            title: 'A',
            providerMetadata: {'type': 'citation', 'cited_text': 'x'},
          ),
        ),
        const StreamPartDocumentSource(
          source: LanguageModelV4DocumentSourcePart(
            id: 's2',
            mediaType: 'application/pdf',
            title: 'B',
            filename: 'b.pdf',
            providerMetadata: {
              'p': {'page': 2},
            },
          ),
        ),
        const StreamPartFile(
          file: LanguageModelV4FilePart(
            data: DataContentBase64('AAEC'),
            mediaType: 'image/png',
            providerOptions: {
              'google': {'thoughtSignature': 'on-file'},
            },
          ),
        ),
        StreamPartFile(
          file: LanguageModelV4FilePart(
            data: DataContentUrl(Uri.parse('gs://bucket/b')),
            mediaType: 'video/mp4',
          ),
        ),
        ...textParts('Here.'),
        finishStop,
      ],
    ]);
    expect(received, produced);
  });

  test('a tool result keeps its exact text', () async {
    // Each of these reads differently after a JavaScript client: 1.0 becomes 1,
    // integer-like keys move, and big integers lose digits.
    final values = <Object?>[
      {'price': 1.0, 'id': 9007199254740993, '2': 'b', '1': 'a'},
      'plain text',
      '{"pretty": true}',
      '[not json',
      '{"a":1e999}',
      jsonDecode('{"__proto__":{"x":1}}'),
      42,
      null,
      [1, 2.5],
      DateTime.utc(2026),
    ];
    var next = 0;
    final (produced, received) = await _roundTrip(
      [
        [
          for (var j = 0; j < values.length; j++)
            ...callParts('c$j', 'value', {}),
          finishTools,
        ],
        [...textParts('Done.'), finishStop],
      ],
      tools: {'value': simpleTool((_) => values[next++])},
    );
    expect(received, produced);
  });

  test('a tool input keeps its exact value', () async {
    final (produced, received) = await _roundTrip(
      [
        [
          ...callParts('c1', 'pay', {'amount': 5.0, 'to': 9007199254740993}),
          finishTools,
        ],
        [...textParts('Paid.'), finishStop],
      ],
      tools: {'pay': simpleTool((_) => 'ok')},
    );
    expect(received, produced);
    expect(jsonEncode(received), contains('9007199254740993'));
  });

  test('input that is not a JSON object still gives a valid history', () async {
    final (produced, received) = await _roundTrip(
      [
        [
          const StreamPartToolInputStart(id: 'c1', toolName: 'pay'),
          const StreamPartToolInputDelta(id: 'c1', delta: '{"amount":'),
          const StreamPartToolInputEnd(id: 'c1'),
          const StreamPartToolCall(
            toolCall: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'pay',
              input: '{"amount":',
            ),
          ),
          finishTools,
        ],
        [...textParts('Sorry.'), finishStop],
      ],
      tools: {'pay': simpleTool((_) => 'ok')},
    );
    expect(received, produced);
    expect(jsonEncode(received), contains('not a JSON object'));
  });

  test('metadata from every part of a thought is kept', () async {
    final (produced, received) = await _roundTrip([
      [
        const StreamPartReasoningStart(
          id: 'r',
          providerMetadata: {
            'p': {'start': 1},
          },
        ),
        const StreamPartReasoningDelta(id: 'r', delta: 'Hm.'),
        const StreamPartReasoningEnd(
          id: 'r',
          providerMetadata: {
            'p': {'end': 2},
          },
        ),
        const StreamPartReasoningFile(
          file: LanguageModelV4ReasoningFilePart(
            data: DataContentBase64('AAEC'),
            mediaType: 'image/png',
          ),
        ),
        ...textParts('Hi.'),
        finishStop,
      ],
    ]);
    expect(received, produced);
    expect(jsonEncode(received), contains('"start":1,"end":2'));
  });

  test('a signature without provider metadata is kept', () async {
    final (_, received) = await _roundTrip([
      [
        const StreamPartReasoningStart(id: 'r'),
        const StreamPartReasoningEnd(id: 'r', signature: 'only-here'),
        ...textParts('Hi.'),
        finishStop,
      ],
    ]);
    expect(jsonEncode(received), contains('"signature":"only-here"'));
  });

  test('other kinds of provider results come back as text', () async {
    const outputs = <LanguageModelV4ToolResultOutput>[
      ToolResultOutputErrorText('no luck'),
      ToolResultOutputExecutionDenied('not allowed'),
      ToolResultOutputContent([LanguageModelV4TextPart(text: 'page')]),
      ToolResultOutputJson('a string'),
    ];
    final (_, received) = await _roundTrip([
      [
        for (final (index, output) in outputs.indexed) ...[
          StreamPartToolCall(
            toolCall: LanguageModelV4ToolCallPart(
              toolCallId: 'p$index',
              toolName: 'hosted',
              input: const <String, dynamic>{},
              providerExecuted: true,
            ),
          ),
          StreamPartToolResult(
            toolResult: LanguageModelV4ToolResultPart(
              toolCallId: 'p$index',
              toolName: 'hosted',
              output: output,
            ),
          ),
        ],
        ...textParts('Hi.'),
        finishStop,
      ],
    ]);
    final parts = ((received as List).first as Map)['parts'] as List;
    expect(parts.map((part) => (part as Map)['output']).nonNulls, [
      ['error-text', 'no luck'],
      ['error-text', 'not allowed'],
      ['text', 'page'],
      ['json', 'a string'],
    ]);
  });

  group('a call that was cut off', () {
    /// Cuts the tool part of a finished answer back with [cut].
    Future<List<Object?>> after(
      void Function(Map<String, dynamic> part) cut, {
      bool hosted = false,
    }) async {
      final turns = <ChatTurn>[];
      final handler = handlerFor(
        ScriptedModel([
          [
            ...textParts('Wait.'),
            if (hosted)
              const StreamPartToolCall(
                toolCall: LanguageModelV4ToolCallPart(
                  toolCallId: 'c1',
                  toolName: 'work',
                  input: <String, dynamic>{},
                  providerExecuted: true,
                ),
              )
            else
              ...callParts('c1', 'work', {}),
            finishTools,
          ],
          [...textParts('Done.'), finishStop],
          [...textParts('Again.'), finishStop],
        ]),
        tools: {'work': simpleTool((_) => 'ok')},
        onTurn: turns.add,
      );
      final client = remoteClient(handler);
      addTearDown(client.dispose);
      final first = await client.send(conversation().ask('Go')).last;
      final second = remoteClient(
        handler,
        tamper: (body) {
          final parts = (body['messages'] as List)[1]['parts'] as List;
          final index = parts.indexWhere((p) => '${p['type']}' == 'tool-work');
          cut(parts[index] as Map<String, dynamic>);
          parts.removeRange(index + 1, parts.length);
        },
      );
      addTearDown(second.dispose);
      await second.send(first.ask('Well?')).last;
      return (describeMessages(turns.last.messages) as List).sublist(1);
    }

    for (final (name, cut) in <(String, void Function(Map))>[
      (
        'before its result',
        (part) => part
          ..['state'] = 'input-available'
          ..remove('output'),
      ),
      ('at an earlier value', (part) => part['preliminary'] = true),
    ]) {
      test('$name counts as interrupted', () async {
        final [assistant, results, ...] = await after(cut);
        expect((assistant! as Map)['parts'], hasLength(2));
        expect(jsonEncode(results), contains('was interrupted'));
      });
    }

    test('while the provider ran it is left out', () async {
      final [assistant, next, ...] = await after((part) {}, hosted: true);
      expect((assistant! as Map)['parts'], hasLength(1));
      expect((next! as Map)['role'], 'user');
    });
  });
}
