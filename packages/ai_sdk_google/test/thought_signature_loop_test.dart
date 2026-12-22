import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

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
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(messages: []),
      ),
    );
    final calls = (await result.stream.toList())
        .whereType<StreamPartToolCall>();
    expect(calls.map((part) => part.toolCall.toolCallId), ['c1', 'c2', 'c3']);
  });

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
    }) async {
      final gemini = FakeGemini([
        candidate([
          {'text': 'ok'},
        ]),
      ]);
      final model = gemini.provider()(modelId);
      final options = LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(messages: history),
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
  });
}
