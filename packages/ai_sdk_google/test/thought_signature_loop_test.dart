import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

const _emptyOptions = LanguageModelV4CallOptions(
  prompt: LanguageModelV4Prompt(messages: []),
);

Object? _signature(Map<String, dynamic>? providerOptions) =>
    providerOptions?['google']?['thoughtSignature'];

Map<String, Object?> _call(String id, String city, {String? signature}) => {
  'functionCall': {
    'id': id,
    'name': 'weather',
    'args': {'city': city},
  },
  'thoughtSignature': ?signature,
};

final _tools = {
  'weather': tool<Map<String, dynamic>, String>(
    inputSchema: jsonSchema(const {'type': 'object'}),
    execute: (input, _) async => 'sunny in ${input['city']}',
  ),
};

/// Every part of the model turns in [body].
List<Map<String, dynamic>> _modelParts(Map<String, dynamic> body) => [
  for (final content in (body['contents'] as List).cast<Map>())
    if (content['role'] == 'model')
      for (final part in content['parts'] as List)
        (part as Map).cast<String, dynamic>(),
];

/// Runs a full loop with parallel calls, then a second call, then an answer.
Future<(FakeGemini, List<LanguageModelV4Message>)> _runLoop({
  required bool streaming,
}) async {
  final thought = {'text': 'Two cities.', 'thought': true};
  final gemini = FakeGemini([
    // A stream sends parallel calls in separate events.
    streaming
        ? [
            candidate([thought], finishReason: null),
            candidate([
              {'text': 'Checking.'},
            ], finishReason: null),
            candidate([
              _call('c1', 'Paris', signature: 'sig-1'),
            ], finishReason: null),
            candidate([_call('c2', 'Rome')], finishReason: null),
            candidate([]),
          ]
        : candidate([
            thought,
            {'text': 'Checking.'},
            _call('c1', 'Paris', signature: 'sig-1'),
            _call('c2', 'Rome'),
          ]),
    candidate([_call('c3', 'Oslo', signature: 'sig-2')]),
    candidate([
      {'text': 'All sunny.', 'thoughtSignature': 'sig-3'},
    ]),
  ]);
  final model = gemini.provider()('gemini-helium');
  final List<LanguageModelV4Message> messages;
  if (streaming) {
    final result = await streamText(
      model: model,
      prompt: 'weather?',
      tools: _tools,
      maxSteps: 3,
    );
    expect(await result.text, 'All sunny.');
    messages = [
      for (final step in await result.steps) ...step.responseMessages,
    ];
  } else {
    final result = await generateText(
      model: model,
      prompt: 'weather?',
      tools: _tools,
      maxSteps: 3,
    );
    expect(result.text, 'All sunny.');
    messages = result.responseMessages;
  }
  return (gemini, messages);
}

/// What an app does when it stores a conversation as JSON and loads it again.
LanguageModelV4Message _persisted(LanguageModelV4Message message) {
  Map<String, dynamic>? metadata(Map<String, dynamic>? value) =>
      (jsonDecode(jsonEncode(value)) as Map?)?.cast<String, dynamic>();
  return LanguageModelV4Message(
    role: message.role,
    content: [
      for (final part in message.content)
        switch (part) {
          LanguageModelV4TextPart() => LanguageModelV4TextPart(
            text: part.text,
            providerOptions: metadata(part.providerOptions),
          ),
          LanguageModelV4ReasoningPart() => LanguageModelV4ReasoningPart(
            text: part.text,
            providerOptions: metadata(part.providerOptions),
          ),
          LanguageModelV4ToolCallPart() => LanguageModelV4ToolCallPart(
            toolCallId: part.toolCallId,
            toolName: part.toolName,
            input: jsonDecode(jsonEncode(part.input)) as Object,
            providerOptions: metadata(part.providerOptions),
          ),
          _ => part,
        },
    ],
  );
}

void main() {
  for (final streaming in [false, true]) {
    final mode = streaming ? 'streaming' : 'generating';

    test('$mode returns each signature on the part it came with', () async {
      final (gemini, _) = await _runLoop(streaming: streaming);
      expect(gemini.requests, hasLength(3));
      expect(_modelParts(gemini.body), [
        {'text': 'Two cities.', 'thought': true},
        {'text': 'Checking.'},
        _call('c1', 'Paris', signature: 'sig-1'),
        _call('c2', 'Rome'),
        _call('c3', 'Oslo', signature: 'sig-2'),
      ]);
    });

    test('$mode keeps signatures when a stored history is replayed', () async {
      final (_, messages) = await _runLoop(streaming: streaming);
      final gemini = FakeGemini([
        candidate([
          {'text': 'ok'},
        ]),
      ]);
      final result = await gemini.provider()('gemini-helium').doGenerate(
        LanguageModelV4CallOptions(
          prompt: LanguageModelV4Prompt(
            messages: messages.map(_persisted).toList(),
          ),
        ),
      );
      expect(_modelParts(gemini.body).map((part) => part['thoughtSignature']), [
        null,
        null,
        'sig-1',
        null,
        'sig-2',
        'sig-3',
      ]);
      expect(result.warnings, isEmpty);
    });

    test('$mode keeps the signature of a generated image', () async {
      final image = {
        'inlineData': {'mimeType': 'image/png', 'data': 'AAAA'},
        'thoughtSignature': 'image-sig',
      };
      final gemini = FakeGemini([
        candidate([image]),
      ]);
      final model = gemini.provider()('gemini-3.1-flash-image');
      final content = streaming
          ? await (await streamText(model: model, prompt: 'draw')).content
          : (await generateText(model: model, prompt: 'draw')).content;
      await model.doGenerate(
        LanguageModelV4CallOptions(
          prompt: LanguageModelV4Prompt(
            messages: [
              LanguageModelV4Message(
                role: LanguageModelV4Role.assistant,
                content: content,
              ),
            ],
          ),
        ),
      );
      expect(_modelParts(gemini.body), [image]);
    });
  }

  test('streaming keeps the order of calls that span events', () async {
    final gemini = FakeGemini([
      [
        candidate([
          _call('c1', 'Paris', signature: 'sig'),
          _call('c2', 'Rome'),
        ], finishReason: null),
        candidate([_call('c3', 'Oslo')]),
      ],
    ]);
    final result = await gemini.provider()('gemini-helium').doStream(
      _emptyOptions,
    );
    final calls = (await result.stream.toList())
        .whereType<StreamPartToolCall>();
    expect(calls.map((part) => part.toolCall.toolCallId), ['c1', 'c2', 'c3']);
  });

  test(
    'streaming distinguishes same-name tool calls without ids across events',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {
              'functionCall': {
                'name': 'weather',
                'args': {'city': 'Paris'},
              },
              'thoughtSignature': 'sig-1',
            },
          ], finishReason: null),
          candidate([
            {
              'functionCall': {
                'name': 'weather',
                'args': {'city': 'Rome'},
              },
            },
          ]),
        ],
      ]);
      final result = await gemini.provider()('gemini-helium').doStream(
        _emptyOptions,
      );
      final calls = (await result.stream.toList())
          .whereType<StreamPartToolCall>()
          .map((part) => part.toolCall)
          .toList();
      expect(calls, hasLength(2));
      expect(calls[0].toolCallId, isNot(calls[1].toolCallId));
      expect(calls[0].input, {'city': 'Paris'});
      expect(_signature(calls[0].providerOptions), 'sig-1');
      expect(calls[1].input, {'city': 'Rome'});
      expect(calls[1].providerOptions, isNull);
    },
  );

  test(
    'streaming emits duplicate zero-argument tool calls in a single event',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {
              'functionCall': {'name': 'ping', 'args': <String, Object?>{}},
            },
            {
              'functionCall': {'name': 'ping', 'args': <String, Object?>{}},
            },
          ]),
        ],
      ]);
      final result = await gemini.provider()('gemini-helium').doStream(
        _emptyOptions,
      );
      final calls = (await result.stream.toList())
          .whereType<StreamPartToolCall>()
          .map((part) => part.toolCall)
          .toList();
      expect(calls, hasLength(2));
      expect(calls[0].toolCallId, isNot(calls[1].toolCallId));
      expect(calls.map((call) => call.toolName), ['ping', 'ping']);
      expect(calls.map((call) => call.input), [isEmpty, isEmpty]);
    },
  );

  test(
    'streaming keeps tool call order when the first call follows a thought',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {'text': 'Thinking.', 'thought': true},
            _call('c1', 'Paris', signature: 'sig-1'),
          ], finishReason: null),
          candidate([_call('c2', 'Rome')], finishReason: null),
          candidate([_call('c3', 'Oslo')]),
        ],
      ]);
      final result = await gemini.provider()('gemini-helium').doStream(
        _emptyOptions,
      );
      final calls = (await result.stream.toList())
          .whereType<StreamPartToolCall>()
          .map((part) => part.toolCall)
          .toList();
      expect(calls.map((call) => call.toolCallId), ['c1', 'c2', 'c3']);
      expect(_signature(calls.first.providerOptions), 'sig-1');
    },
  );

  test(
    'streaming attaches a late signature when a tool call shifts part index',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {'text': 'Checking.'},
            _call('c1', 'Paris'),
          ], finishReason: null),
          candidate([_call('c1', 'Paris', signature: 'sig-1')]),
        ],
      ]);
      final result = await gemini.provider()('gemini-helium').doStream(
        _emptyOptions,
      );
      final calls = (await result.stream.toList())
          .whereType<StreamPartToolCall>()
          .map((part) => part.toolCall)
          .toList();
      expect(calls, hasLength(1));
      expect(calls.single.toolCallId, 'c1');
      expect(_signature(calls.single.providerOptions), 'sig-1');
    },
  );

  test(
    'streaming preserves part order across interleaved tool calls, thoughts, '
    'and text',
    () async {
      final streamGemini = FakeGemini([
        [
          candidate([
            _call('c1', 'Paris', signature: 'sig-1'),
          ], finishReason: null),
          candidate([
            {'text': 'Second thought.', 'thought': true},
          ], finishReason: null),
          candidate([
            {'text': 'After.'},
          ]),
        ],
      ]);
      final generateGemini = FakeGemini([
        candidate([
          _call('c1', 'Paris', signature: 'sig-1'),
          {'text': 'Second thought.', 'thought': true},
          {'text': 'After.'},
        ]),
      ]);
      final streamed = await streamText(
        model: streamGemini.provider()('gemini-helium'),
        prompt: 'weather?',
        tools: _tools,
      );
      final generated = await generateText(
        model: generateGemini.provider()('gemini-helium'),
        prompt: 'weather?',
        tools: _tools,
      );
      final streamedContent = (await streamed.response).messages.first.content;
      final generatedContent = generated.responseMessages.first.content;
      expect(streamedContent.map((part) => part.runtimeType).toList(), [
        LanguageModelV4ToolCallPart,
        LanguageModelV4ReasoningPart,
        LanguageModelV4TextPart,
      ]);
      expect(
        streamedContent.map((part) => part.runtimeType).toList(),
        generatedContent.map((part) => part.runtimeType).toList(),
      );
      expect(
        _signature(
          (streamedContent.first as LanguageModelV4ToolCallPart)
              .providerOptions,
        ),
        'sig-1',
      );
    },
  );

  test(
    'streaming preserves part order across a thought and an image',
    () async {
      final thought = {'text': 'Planning.', 'thought': true};
      final image = {
        'inlineData': {'mimeType': 'image/png', 'data': 'AAAA'},
        'thoughtSignature': 'img-sig',
      };
      final streamGemini = FakeGemini([
        [
          candidate([thought], finishReason: null),
          candidate([image]),
        ],
      ]);
      final generateGemini = FakeGemini([
        candidate([thought, image]),
      ]);
      final streamedContent = await (await streamText(
        model: streamGemini.provider()('gemini-3.1-flash-image'),
        prompt: 'draw',
      )).content;
      final generatedContent = (await generateText(
        model: generateGemini.provider()('gemini-3.1-flash-image'),
        prompt: 'draw',
      )).content;
      expect(streamedContent.map((part) => part.runtimeType).toList(), [
        LanguageModelV4ReasoningPart,
        LanguageModelV4FilePart,
      ]);
      expect(
        streamedContent.map((part) => part.runtimeType).toList(),
        generatedContent.map((part) => part.runtimeType).toList(),
      );
      expect(
        _signature(
          (streamedContent[1] as LanguageModelV4FilePart).providerOptions,
        ),
        'img-sig',
      );
    },
  );

  test(
    'streaming keeps separate signatures for text parts split by a thought',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {'text': 'First.', 'thoughtSignature': 'sig-1'},
          ], finishReason: null),
          candidate([
            {'text': 'Thinking.', 'thought': true, 'thoughtSignature': 'sig-t'},
          ], finishReason: null),
          candidate([
            {'text': 'Second.', 'thoughtSignature': 'sig-2'},
          ]),
        ],
      ]);
      final content = await (await streamText(
        model: gemini.provider()('gemini-helium'),
        prompt: 'hi',
      )).content;
      expect(content, hasLength(3));
      expect(
        content[0],
        isA<LanguageModelV4TextPart>()
            .having((part) => part.text, 'text', 'First.')
            .having(
              (part) => _signature(part.providerOptions),
              'thoughtSignature',
              'sig-1',
            ),
      );
      expect(
        content[1],
        isA<LanguageModelV4ReasoningPart>()
            .having((part) => part.text, 'text', 'Thinking.')
            .having(
              (part) => _signature(part.providerOptions),
              'thoughtSignature',
              'sig-t',
            ),
      );
      expect(
        content[2],
        isA<LanguageModelV4TextPart>()
            .having((part) => part.text, 'text', 'Second.')
            .having(
              (part) => _signature(part.providerOptions),
              'thoughtSignature',
              'sig-2',
            ),
      );
    },
  );

  test(
    'streaming keeps separate signatures for consecutive signed thoughts and text',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {
              'text': 'First thought.',
              'thought': true,
              'thoughtSignature': 'r1',
            },
            {
              'text': 'Second thought.',
              'thought': true,
              'thoughtSignature': 'r2',
            },
          ], finishReason: null),
          candidate([
            {'text': 'First.', 'thoughtSignature': 't1'},
            {'text': 'Second.', 'thoughtSignature': 't2'},
          ]),
        ],
      ]);
      final content = await (await streamText(
        model: gemini.provider()('gemini-helium'),
        prompt: 'hi',
      )).content;
      expect(content, hasLength(4));
      expect(
        content.whereType<LanguageModelV4ReasoningPart>().map(
          (part) => (part.text, _signature(part.providerOptions)),
        ),
        [('First thought.', 'r1'), ('Second thought.', 'r2')],
      );
      expect(
        content.whereType<LanguageModelV4TextPart>().map(
          (part) => (part.text, _signature(part.providerOptions)),
        ),
        [('First.', 't1'), ('Second.', 't2')],
      );
    },
  );

  test(
    'streaming keeps earlier text unsigned when a later text part is signed',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {'text': 'First.'},
          ], finishReason: null),
          candidate([
            {'text': 'Thinking.', 'thought': true, 'thoughtSignature': 'sig-t'},
          ], finishReason: null),
          candidate([
            {'text': 'Second.', 'thoughtSignature': 'sig-2'},
          ]),
        ],
      ]);
      final content = await (await streamText(
        model: gemini.provider()('gemini-helium'),
        prompt: 'hi',
      )).content;
      expect(content, hasLength(3));
      expect(
        content[0],
        isA<LanguageModelV4TextPart>()
            .having((part) => part.text, 'text', 'First.')
            .having((part) => part.providerOptions, 'providerOptions', isNull),
      );
      expect(
        content[1],
        isA<LanguageModelV4ReasoningPart>()
            .having((part) => part.text, 'text', 'Thinking.')
            .having(
              (part) => _signature(part.providerOptions),
              'thoughtSignature',
              'sig-t',
            ),
      );
      expect(
        content[2],
        isA<LanguageModelV4TextPart>()
            .having((part) => part.text, 'text', 'Second.')
            .having(
              (part) => _signature(part.providerOptions),
              'thoughtSignature',
              'sig-2',
            ),
      );
    },
  );

  test('streaming keeps a late thought signature when the thought shifts part '
      'index', () async {
    final gemini = FakeGemini([
      [
        candidate([
          {'text': 'Intro.'},
          {'text': 'Thinking...', 'thought': true},
        ], finishReason: null),
        candidate([
          {'text': '', 'thought': true, 'thoughtSignature': 'thought-sig'},
        ]),
      ],
    ]);
    final content = await (await streamText(
      model: gemini.provider()('gemini-helium'),
      prompt: 'hi',
    )).content;
    final reasoning = content
        .whereType<LanguageModelV4ReasoningPart>()
        .toList();
    expect(reasoning, hasLength(1));
    expect(reasoning.single.text, 'Thinking...');
    expect(_signature(reasoning.single.providerOptions), 'thought-sig');
  });

  group('signed empty parts, fileData, and image replay', () {
    test(
      'preserves a standalone empty signed text part in generate and stream',
      () async {
        final response = candidate([
          {'text': '', 'thoughtSignature': 'sig'},
        ]);
        final model = FakeGemini([response]).provider()('gemini-helium');

        final generated = await model.doGenerate(_emptyOptions);
        final generatedText = generated.content
            .whereType<LanguageModelV4TextPart>()
            .single;
        expect(generatedText.text, isEmpty);
        expect(_signature(generatedText.providerOptions), 'sig');

        final streamedParts = await (await model.doStream(
          _emptyOptions,
        )).stream.toList();
        final textEnd = streamedParts.whereType<StreamPartTextEnd>().single;
        expect(_signature(textEnd.providerMetadata), 'sig');

        final streamedContent = await (await streamText(
          model: model,
          prompt: 'hi',
        )).content;
        final streamedText = streamedContent
            .whereType<LanguageModelV4TextPart>()
            .single;
        expect(streamedText.text, isEmpty);
        expect(_signature(streamedText.providerOptions), 'sig');
      },
    );

    test('preserves a trailing empty signed text part in doGenerate', () async {
      final model = FakeGemini([
        candidate([
          {'text': 'answer'},
          {'text': '', 'thoughtSignature': 'sig'},
        ]),
      ]).provider()('gemini-helium');
      final result = await model.doGenerate(_emptyOptions);
      final textParts = result.content
          .whereType<LanguageModelV4TextPart>()
          .toList();
      expect(textParts.map((part) => part.text).join(), 'answer');
      expect(
        textParts.map((part) => _signature(part.providerOptions)),
        contains('sig'),
      );
    });

    for (final streaming in [false, true]) {
      final mode = streaming ? 'streaming' : 'generating';

      test('$mode preserves an empty signed thought part', () async {
        final model = FakeGemini([
          candidate([
            {'text': '', 'thought': true, 'thoughtSignature': 't-sig'},
          ]),
        ]).provider()('gemini-helium');
        final content = streaming
            ? await (await streamText(model: model, prompt: 'hi')).content
            : (await model.doGenerate(_emptyOptions)).content;
        final reasoning = content
            .whereType<LanguageModelV4ReasoningPart>()
            .single;
        expect(reasoning.text, isEmpty);
        expect(_signature(reasoning.providerOptions), 't-sig');
      });

      test('$mode preserves thoughtSignature on fileData parts', () async {
        final model = FakeGemini([
          candidate([
            {
              'fileData': {
                'fileUri': 'https://files.test/a.png',
                'mimeType': 'image/png',
              },
              'thoughtSignature': 'file-sig',
            },
          ]),
        ]).provider()('gemini-helium');
        final file = streaming
            ? (await (await model.doStream(
                _emptyOptions,
              )).stream.toList()).whereType<StreamPartFile>().single.file
            : (await model.doGenerate(
                _emptyOptions,
              )).content.whereType<LanguageModelV4FilePart>().single;
        expect(
          file.data,
          isA<DataContentUrl>().having(
            (data) => data.url,
            'url',
            Uri.parse('https://files.test/a.png'),
          ),
        );
        expect(file.mediaType, 'image/png');
        expect(_signature(file.providerOptions), 'file-sig');
      });

      test('$mode ignores fileData parts with an empty fileUri', () async {
        final model = FakeGemini([
          candidate([
            {
              'fileData': {'fileUri': '', 'mimeType': 'image/png'},
            },
          ]),
        ]).provider()('gemini-helium');
        final files = streaming
            ? (await (await model.doStream(
                _emptyOptions,
              )).stream.toList()).whereType<StreamPartFile>().toList()
            : (await model.doGenerate(
                _emptyOptions,
              )).content.whereType<LanguageModelV4FilePart>().toList();
        expect(files, isEmpty);
      });
    }

    test(
      'replaying an assistant image part includes its thoughtSignature',
      () async {
        final gemini = FakeGemini([
          candidate([
            {'text': 'ok'},
          ]),
        ]);
        await gemini.provider()('gemini-3.1-flash-image').doGenerate(
          const LanguageModelV4CallOptions(
            prompt: LanguageModelV4Prompt(
              messages: [
                LanguageModelV4Message(
                  role: LanguageModelV4Role.assistant,
                  content: [
                    LanguageModelV4ImagePart(
                      image: DataContentBase64('AAAA'),
                      mediaType: 'image/png',
                      providerOptions: {
                        'google': {'thoughtSignature': 'img-sig'},
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        expect(_modelParts(gemini.body), [
          {
            'inlineData': {'mimeType': 'image/png', 'data': 'AAAA'},
            'thoughtSignature': 'img-sig',
          },
        ]);
      },
    );
  });

  test(
    'streaming flushes partial reasoning, text, and tool calls on a mid-stream '
    'prompt block',
    () async {
      final gemini = FakeGemini([
        [
          candidate([
            {'text': 'Thinking.', 'thought': true, 'thoughtSignature': 'r-sig'},
            {'text': 'Partial', 'thoughtSignature': 't-sig'},
            _call('c1', 'Paris'),
          ], finishReason: null),
          {
            'candidates': <Object?>[],
            'promptFeedback': {'blockReason': 'SAFETY'},
          },
        ],
      ]);
      final result = await streamText(
        model: gemini.provider()('gemini-helium'),
        prompt: 'weather?',
        tools: _tools,
      );
      expect(await result.text, 'Partial');
      final content = await result.content;
      expect(
        _signature(
          content.whereType<LanguageModelV4TextPart>().single.providerOptions,
        ),
        't-sig',
      );
      expect(
        _signature(
          content
              .whereType<LanguageModelV4ReasoningPart>()
              .single
              .providerOptions,
        ),
        'r-sig',
      );
      expect(
        (await result.toolCalls).map((call) => call.toolCallId),
        contains('c1'),
      );
    },
  );

  test('streaming finishes once, with the content after an early finish '
      'reason', () async {
    final gemini = FakeGemini([
      [
        candidate([
          {'text': 'Hi'},
        ]),
        candidate([
          {'text': ' there', 'thoughtSignature': 'sig'},
        ]),
        {
          'usageMetadata': {'promptTokenCount': 3},
        },
      ],
    ]);
    final result = await gemini.provider()('gemini-helium').doStream(
      _emptyOptions,
    );
    final parts = await result.stream.toList();
    expect(parts.whereType<StreamPartTextDelta>().map((part) => part.delta), [
      'Hi',
      ' there',
    ]);
    final end = parts.whereType<StreamPartTextEnd>().single;
    expect(_signature(end.providerMetadata), 'sig');
    final finish = parts.last as StreamPartFinish;
    expect(finish.finishReason, LanguageModelV4FinishReason.stop);
    expect(finish.usage.inputTokens.total, 3);
    expect(parts.whereType<StreamPartFinish>(), hasLength(1));
  });

  for (final MapEntry(key: label, value: payload) in {
    'non-list candidates': {'candidates': 'not-a-list'},
    'non-object functionCall': {
      'candidates': [
        {
          'content': {
            'parts': [
              {'functionCall': 'invalid'},
            ],
          },
        },
      ],
    },
  }.entries) {
    test('streaming reports malformed SSE $label as AiApiCallError', () async {
      final gemini = FakeGemini([payload]);
      final result = await gemini.provider()('gemini-helium').doStream(
        _emptyOptions,
      );
      final errorPart = (await result.stream.toList())
          .whereType<StreamPartError>()
          .single;
      expect(
        errorPart.error,
        isA<AiApiCallError>().having(
          (error) => error.statusCode,
          'statusCode',
          200,
        ),
      );
    });
  }

  group('a history without signatures', () {
    const user = LanguageModelV4Message(
      role: LanguageModelV4Role.user,
      content: [LanguageModelV4TextPart(text: 'weather?')],
    );
    LanguageModelV4Message calls(List<String> ids) => LanguageModelV4Message(
      role: LanguageModelV4Role.assistant,
      content: [
        for (final id in ids)
          LanguageModelV4ToolCallPart(
            toolCallId: id,
            toolName: 'weather',
            input: const <String, dynamic>{},
          ),
      ],
    );
    LanguageModelV4Message results(List<String> ids) => LanguageModelV4Message(
      role: LanguageModelV4Role.tool,
      content: [
        for (final id in ids)
          LanguageModelV4ToolResultPart(
            toolCallId: id,
            toolName: 'weather',
            output: const ToolResultOutputText('sunny'),
          ),
      ],
    );
    final history = [
      user,
      calls(['old']),
      results(['old']),
      user,
      calls(['a', 'b']),
      results(['a', 'b']),
      calls(['c']),
      results(['c']),
    ];

    Future<(Map<String, Object?>, List<LanguageModelV4Warning>)> send(
      String modelId, {
      required bool streaming,
      List<LanguageModelV4Message>? messages,
    }) async {
      final gemini = FakeGemini([
        candidate([
          {'text': 'ok'},
        ]),
      ]);
      final model = gemini.provider()(modelId);
      final options = LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(messages: messages ?? history),
      );
      final List<LanguageModelV4Warning> warnings;
      if (streaming) {
        final result = await model.doStream(options);
        await result.stream.drain<void>();
        warnings = result.warnings;
      } else {
        warnings = (await model.doGenerate(options)).warnings;
      }
      return (
        {
          for (final part in _modelParts(gemini.body))
            (part['functionCall'] as Map)['id'] as String:
                part['thoughtSignature'],
        },
        warnings,
      );
    }

    for (final streaming in [false, true]) {
      test('still works on Gemini 3 and later, '
          '${streaming ? 'streaming' : 'generating'}', () async {
        final (signatures, warnings) = await send(
          'gemini-3.8-flash',
          streaming: streaming,
        );
        const placeholder = 'skip_thought_signature_validator';
        // Only the first call of each step in the current turn is checked.
        expect(signatures, {
          'old': null,
          'a': placeholder,
          'b': null,
          'c': placeholder,
        });
        expect(
          warnings.single,
          isA<LanguageModelV4CompatibilityWarning>()
              .having((w) => w.feature, 'feature', 'toolCalls')
              .having((w) => w.details, 'details', contains('signature')),
        );
      });
    }

    test('is sent unchanged to models that need no signature', () async {
      for (final modelId in ['gemini-2.5-flash-lite', 'gemma-4-31b-it']) {
        final (signatures, warnings) = await send(modelId, streaming: false);
        expect(signatures.values, everyElement(isNull));
        expect(warnings, isEmpty);
      }
    });

    test('is sent unchanged to custom non-Gemini models', () async {
      final (signatures, warnings) = await send(
        'my-own-model',
        streaming: false,
      );
      expect(signatures.values, everyElement(isNull));
      expect(warnings, isEmpty);
    });

    test(
      'signs an unsigned first parallel call when a later call is signed',
      () async {
        final (signatures, warnings) = await send(
          'gemini-3.8-flash',
          streaming: false,
          messages: [
            user,
            const LanguageModelV4Message(
              role: LanguageModelV4Role.assistant,
              content: [
                LanguageModelV4ToolCallPart(
                  toolCallId: 'a',
                  toolName: 'weather',
                  input: <String, dynamic>{},
                ),
                LanguageModelV4ToolCallPart(
                  toolCallId: 'b',
                  toolName: 'weather',
                  input: <String, dynamic>{},
                  providerOptions: {
                    'google': {'thoughtSignature': 'sig-2'},
                  },
                ),
              ],
            ),
            results(['a', 'b']),
          ],
        );
        expect(signatures, {
          'a': 'skip_thought_signature_validator',
          'b': 'sig-2',
        });
        expect(
          warnings.single,
          isA<LanguageModelV4CompatibilityWarning>()
              .having((w) => w.feature, 'feature', 'toolCalls')
              .having((w) => w.details, 'details', contains('signature')),
        );
      },
    );

    test('treats an empty thoughtSignature as missing', () async {
      final emptySignatureHistory = [
        user,
        const LanguageModelV4Message(
          role: LanguageModelV4Role.assistant,
          content: [
            LanguageModelV4ToolCallPart(
              toolCallId: 'a',
              toolName: 'weather',
              input: <String, dynamic>{},
              providerOptions: {
                'google': {'thoughtSignature': ''},
              },
            ),
          ],
        ),
        results(['a']),
      ];

      final (signatures, warnings) = await send(
        'gemini-3.8-flash',
        streaming: false,
        messages: emptySignatureHistory,
      );
      expect(signatures, {'a': 'skip_thought_signature_validator'});
      expect(
        warnings.single,
        isA<LanguageModelV4CompatibilityWarning>()
            .having((w) => w.feature, 'feature', 'toolCalls')
            .having((w) => w.details, 'details', contains('signature')),
      );

      final legacyGemini = FakeGemini([
        candidate([
          {'text': 'ok'},
        ]),
      ]);
      final legacyResult = await legacyGemini
          .provider()('gemini-2.5-flash-lite')
          .doGenerate(
            LanguageModelV4CallOptions(
              prompt: LanguageModelV4Prompt(messages: emptySignatureHistory),
            ),
          );
      final callPart = _modelParts(legacyGemini.body).single;
      expect(callPart.containsKey('thoughtSignature'), isFalse);
      expect(legacyResult.warnings, isEmpty);
    });

    test('signs an unsigned call followed by a mixed user message', () async {
      final (signatures, warnings) = await send(
        'gemini-3.8-flash',
        streaming: false,
        messages: [
          user,
          calls(['a']),
          const LanguageModelV4Message(
            role: LanguageModelV4Role.user,
            content: [
              LanguageModelV4ToolResultPart(
                toolCallId: 'a',
                toolName: 'weather',
                output: ToolResultOutputText('sunny'),
              ),
              LanguageModelV4TextPart(text: 'use metric'),
            ],
          ),
        ],
      );
      expect(signatures, {'a': 'skip_thought_signature_validator'});
      expect(
        warnings.single,
        isA<LanguageModelV4CompatibilityWarning>()
            .having((w) => w.feature, 'feature', 'toolCalls')
            .having((w) => w.details, 'details', contains('signature')),
      );
    });

    test('signs an unsigned call followed by an empty tool message', () async {
      final (signatures, warnings) = await send(
        'gemini-3.8-flash',
        streaming: false,
        messages: [
          user,
          calls(['a']),
          const LanguageModelV4Message(
            role: LanguageModelV4Role.tool,
            content: [],
          ),
        ],
      );
      expect(signatures, {'a': 'skip_thought_signature_validator'});
      expect(
        warnings.single,
        isA<LanguageModelV4CompatibilityWarning>()
            .having((w) => w.feature, 'feature', 'toolCalls')
            .having((w) => w.details, 'details', contains('signature')),
      );
    });
  });
}
