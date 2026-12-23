import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The answer in [frames] as a client stores it.
Map<String, dynamic> _stored(List<Map<String, dynamic>> frames) {
  final texts = <String, StringBuffer>{};
  return {
    'id': 'a1',
    'role': 'assistant',
    'parts': [
      for (final frame in frames)
        if (frame case {'type': 'text-delta' || 'reasoning-delta'})
          ...() {
            texts
                .putIfAbsent(frame['id'] as String, StringBuffer.new)
                .write(frame['delta']);
            return const <Object?>[];
          }()
        else if (frame case {'type': 'text-end' || 'reasoning-end'})
          {
            'type': (frame['type'] as String).split('-').first,
            'text': '${texts[frame['id']] ?? ''}',
            'providerMetadata': frame['providerMetadata'],
          },
    ],
  };
}

void main() {
  test('run reads the headers and the extra fields of a request', () async {
    ChatTurn? seen;
    final handler = handlerFor(
      ScriptedModel([
        [...textParts('Hi.'), finishStop],
      ]),
      onTurn: (turn) => seen = turn,
    );
    await framesOf(
      await handler.handle(
        jsonRequest(
          {
            'id': 'chat-1',
            'quality': 'best',
            'messages': [userMessage('go')],
          },
          headers: {'X-App-Version': '4.0.0'},
        ),
      ),
    );
    expect(seen!.body['quality'], 'best');
    expect(seen!.headers['x-app-version'], '4.0.0');
    expect(() => seen!.headers['x'] = 'y', throwsUnsupportedError);
  });

  test('a turn that a test creates has no headers', () {
    final turn = ChatTurn(
      userId: 'user-1',
      messages: const [],
      tools: const {},
      abortSignal: CancellationToken(),
      body: const {},
    );
    expect(turn.headers, isEmpty);
  });

  // A client that never saw the call would offer to ask the question again.
  test('a call is on its way before its tool starts', () async {
    final received = StringBuffer();
    final atStart = <String>[];
    final handler = handlerFor(
      ScriptedModel([
        [
          // The barest call that a provider can send, without input events.
          StreamPartToolCall(
            toolCall: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'book',
              input: const {'n': 1},
            ),
          ),
          finishTools,
        ],
        [
          ...callParts('c2', 'book', {'n': 2}),
          finishTools,
        ],
        [...textParts('Booked.'), finishStop],
      ]),
      tools: {
        'book': simpleTool((_) {
          atStart.add('$received');
          return 'ok';
        }),
      },
    );
    final response = await handler.handle(
      jsonRequest({
        'messages': [userMessage('go')],
      }),
    );
    await for (final chunk in response.body) {
      received.write(utf8.decode(chunk));
    }
    expect(atStart, hasLength(2));
    for (final (index, text) in atStart.indexed) {
      expect(
        text,
        contains('"type":"tool-input-available","toolCallId":"c${index + 1}"'),
      );
    }
  });

  test('an edited answer keeps the signature of its thinking', () async {
    final model = ScriptedModel([
      [
        const StreamPartReasoningStart(id: 'r'),
        const StreamPartReasoningDelta(id: 'r', delta: 'Hmm.'),
        const StreamPartReasoningEnd(
          id: 'r',
          signature: 'thought',
          providerMetadata: {
            'anthropic': {'signature': 'thought'},
          },
        ),
        ...textParts('slider = 1'),
        finishStop,
      ],
      [...textParts('Fine.'), finishStop],
    ]);
    final handler = handlerFor(model);
    final answer = _stored(
      await framesOf(
        await handler.handle(
          jsonRequest({
            'messages': [userMessage('go')],
          }),
        ),
      ),
    );
    Future<ChatResponse> next(Map<String, dynamic> edited) => handler.handle(
      jsonRequest({
        'messages': [
          userMessage('go'),
          {
            ...answer,
            'parts': [(answer['parts'] as List).first, edited],
          },
          userMessage('next', id: 'u2'),
        ],
      }),
    );
    final signed = (answer['parts'] as List).last as Map<String, dynamic>;

    // This is why the client has to drop the signature of the old text.
    final refused = await next({...signed, 'text': 'slider = 2'});
    expect(refused.statusCode, 400);

    await framesOf(await next({'type': 'text', 'text': 'slider = 2'}));
    final sent = model.calls.last.prompt.messages[1].content;
    expect((sent.first as LanguageModelV4ReasoningPart).signature, 'thought');
    expect((sent.last as LanguageModelV4TextPart).text, 'slider = 2');
  });
}
