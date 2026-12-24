import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:test/test.dart';

import 'support.dart';

const _key = 'sk-ant-private-key';

const _providerError = AiApiCallError(
  'invalid x-api-key $_key',
  statusCode: 401,
  url: 'https://internal.test/v1',
  responseHeaders: {'x-request-id': 'req_private'},
  responseBody: '{"key":"$_key"}',
);

class _FailingModel extends ScriptedModel {
  _FailingModel() : super(const []);

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => throw _providerError;
}

Future<String> _answer(ChatHandler handler) async => utf8.decodeStream(
  (await handler.handle(
    jsonRequest({
      'messages': [userMessage('Hi')],
    }),
  )).body,
);

void _expectPrivate(String text) {
  for (final secret in [_key, 'internal.test', 'req_private', '#0', '.dart:']) {
    expect(text, isNot(contains(secret)));
  }
}

void main() {
  for (final (moment, model) in [
    ('before the first event', _FailingModel()),
    (
      'in the middle of the answer',
      ScriptedModel([
        [
          const StreamPartTextStart(id: '0'),
          const StreamPartTextDelta(id: '0', delta: 'Hel'),
          const StreamPartError(error: _providerError),
        ],
      ]),
    ),
  ]) {
    test('a provider error $moment stays on the server', () async {
      final errors = <(Object, StackTrace)>[];
      final body = await _answer(
        handlerFor(
          model,
          onError: (error, stack) => errors.add((error, stack)),
        ),
      );
      _expectPrivate(body);
      expect(
        body,
        endsWith(
          'data: {"type":"error","errorText":"An error occurred."}\n\n'
          'data: {"type":"finish-step"}\n\n'
          'data: {"type":"finish","finishReason":"error"}\n\n'
          'data: [DONE]\n\n',
        ),
      );
      expect(errors, hasLength(1));
      expect(errors.single.$1, isA<AiApiCallError>());
    });
  }

  test('the Flutter client sees a failed answer', () async {
    final client = remoteClient(handlerFor(_FailingModel()));
    addTearDown(client.dispose);
    final answer = (await client.send(conversation().ask('Hi')).last).messages;
    expect(answer.last.status, ConversationMessageStatus.failed);
    expect(answer.last.metadata['error'], 'An error occurred.');
  });

  test('the cause of a failed tool is for the log only', () async {
    final errors = <Object>[];
    final model = ScriptedModel([
      [...callParts('c1', 'book', {}), finishTools],
      [...textParts('Done.'), finishStop],
    ]);
    final body = await _answer(
      handlerFor(
        model,
        tools: {
          'book': simpleTool(
            (_) => throw const AiRetryError(
              message: 'Retry attempts exhausted.',
              attempts: 3,
              lastError: AiApiCallError('no room in private-host'),
            ),
          ),
        },
        onError: (error, _) => errors.add(error),
      ),
    );
    expect(body, isNot(contains('private-host')));
    expect(
      '${model.calls.last.prompt.messages.last.content.single}',
      isNot(contains('private-host')),
    );
    expect(errors.join(), contains('3 attempts, last error: AiApiCallError'));
    expect(errors.join(), contains('private-host'));
  });

  test('errorText chooses what the client sees', () async {
    final body = await _answer(
      handlerFor(
        _FailingModel(),
        errorText: (error) => switch (error) {
          AiApiCallError(statusCode: 401) => 'The assistant is not set up.',
          _ => null,
        },
      ),
    );
    expect(body, contains('"errorText":"The assistant is not set up."'));
    _expectPrivate(body);
  });

  test('broken error hooks do not break the answer', () async {
    final body = await _answer(
      handlerFor(
        _FailingModel(),
        errorText: (_) => throw StateError(_key),
        onError: (_, _) => throw StateError(_key),
      ),
    );
    expect(body, contains('"errorText":"An error occurred."'));
    _expectPrivate(body);
  });

  test('an error hook that fails later does not stop the server', () async {
    // Any client can cause a refusal, so it must not reach the zone.
    final handler = handlerFor(
      ScriptedModel([]),
      onError: (_, _) async => throw StateError(_key),
    );
    final response = await handler.handle(jsonRequest({}, method: 'GET'));
    expect(response.statusCode, 405);
    await Future<void>.delayed(Duration.zero);
  });

  test('a failure in the app gives a 500 without detail', () async {
    for (final handler in [
      handlerFor(ScriptedModel([]), user: (_) => throw StateError(_key)),
      ChatHandler(
        secret: secret,
        authenticate: (_) => 'user-1',
        tools: (_) => throw StateError(_key),
        run: (_) => throw UnimplementedError(),
      ),
    ]) {
      final response = await handler.handle(
        jsonRequest({
          'messages': [userMessage('Hi')],
        }),
      );
      expect(response.statusCode, 500);
      expect(await errorOf(response), {'error': 'An error occurred.'});
    }
  });

  test('a ChatException from the run shows its text', () async {
    final errors = <Object>[];
    final body = await _answer(
      ChatHandler(
        secret: secret,
        authenticate: (_) => 'user-1',
        onError: (error, _) => errors.add(error),
        run: (_) => throw const ChatException('Your plan has no chats left.'),
      ),
    );
    expect(body, contains('"errorText":"Your plan has no chats left."'));
    expect(errors, isEmpty);
  });

  group('a failed tool', () {
    /// Runs one failing [tool] and returns what the model and the client got.
    Future<(String model, String client, List<Object> errors)> run(
      Tool<dynamic, dynamic> tool, {
      bool unguarded = false,
      String? Function(Object error)? errorText,
    }) async {
      final model = ScriptedModel([
        [...callParts('c1', 'query', {}), finishTools],
        [...textParts('Sorry.'), finishStop],
      ]);
      final errors = <Object>[];
      final handler = ChatHandler(
        secret: secret,
        authenticate: (_) => 'user-1',
        tools: (_) => {'query': tool},
        errorText: errorText,
        onError: (error, _) => errors.add(error),
        run: (turn) => streamText<Object?>(
          model: model,
          messages: turn.messages,
          tools: unguarded ? {'query': tool} : turn.tools,
          maxSteps: 2,
          abortSignal: turn.abortSignal,
        ),
      );
      final body = await _answer(handler);
      final result =
          model.calls.last.prompt.messages.last.content.single
              as LanguageModelV4ToolResultPart;
      return (
        (result.output as ToolResultOutputText).text,
        RegExp('"errorText":"(.*?)"').firstMatch(body)![1]!,
        errors,
      );
    }

    test('tells neither the model nor the client why', () async {
      for (final failing in [
        simpleTool((_) => throw StateError(_key)),
        simpleTool((_) => Stream<Object?>.error(StateError(_key))),
        simpleTool((_) => throw TimeoutException(_key)),
        tool<Map<String, dynamic>, Object?>(
          inputSchema: jsonSchema({'type': 'object'}),
          needsApproval: (_, _) => throw StateError(_key),
          execute: (_, _) async => 'ok',
        ),
      ]) {
        final (model, client, errors) = await run(failing);
        expect(model, 'An error occurred.');
        expect(client, model);
        expect('${errors.single}', contains(_key));
      }
    });

    test('with input that does not fit tells both that', () async {
      final (model, client, errors) = await run(
        tool<String, Object?>(
          inputSchema: Schema(
            jsonSchema: const {'type': 'object'},
            fromJson: (json) => json['missing'] as String,
          ),
          execute: (input, _) async => input,
        ),
      );
      expect(model, 'The tool input was not valid.');
      expect(client, model);
      expect(errors.single, isA<InvalidToolInput>());
      expect('${errors.single}', startsWith('Invalid tool input: '));
    });

    test('can choose words for both', () async {
      final (model, client, _) = await run(
        simpleTool((_) => throw StateError(_key)),
        errorText: (error) => error is StateError ? 'Try again later.' : null,
      );
      expect((model, client), ('Try again later.', 'Try again later.'));
      final (own, _, errors) = await run(
        simpleTool((_) => throw const ChatException('No such order.')),
      );
      expect(own, 'No such order.');
      expect(errors, isEmpty);
    });

    test('stays masked for the client when the app skips turn.tools', () async {
      final (_, client, errors) = await run(
        simpleTool((_) => throw StateError(_key)),
        unguarded: true,
      );
      expect(client, 'An error occurred.');
      expect(errors, hasLength(1));
    });

    test('without an executor says so', () async {
      final (model, client, _) = await run(
        tool<Map<String, dynamic>, Object?>(
          inputSchema: jsonSchema({'type': 'object'}),
        ),
      );
      expect((model, client), ('Tool has no executor.', model));
    });

    test(
      'keeps cancellation from needsApproval and from a tool stream',
      () async {
        late CancellationToken turnSignal;
        for (final cancelling in [
          tool<Map<String, dynamic>, Object?>(
            inputSchema: jsonSchema({'type': 'object'}),
            needsApproval: (_, _) {
              turnSignal.cancel();
              throw const AiOperationCancelledError();
            },
            execute: (_, _) async => 'ok',
          ),
          tool<Map<String, dynamic>, Object?>(
            inputSchema: jsonSchema({'type': 'object'}),
            execute: (_, _) async => Stream<Object?>.fromFuture(
              Future<Object?>.sync(() {
                turnSignal.cancel();
                throw const AiOperationCancelledError();
              }),
            ),
          ),
        ]) {
          final model = ScriptedModel([
            [...callParts('c1', 'query', {}), finishTools],
            [...textParts('Should not run.'), finishStop],
          ]);
          final errors = <Object>[];
          final body = await _answer(
            handlerFor(
              model,
              tools: {'query': cancelling},
              onTurn: (turn) => turnSignal = turn.abortSignal,
              onError: (error, _) => errors.add(error),
            ),
          );
          expect(model.calls, hasLength(1));
          expect(errors, isEmpty);
          expect(body, contains('"type":"abort"'));
          expect(body, isNot(contains('An error occurred.')));
        }
      },
    );
  });

  test('output that no client could read ends the run with an error', () async {
    final errors = <Object>[];
    final body = await _answer(
      handlerFor(
        ScriptedModel([
          [
            ...callParts('c1', 'x', {'n': 1}),
            StreamPartToolCall(
              toolCall: LanguageModelV4ToolCallPart(
                toolCallId: 'c2',
                toolName: 'x',
                input: jsonDecode('{"__proto__":{"a":1}}') as Object,
              ),
            ),
            finishTools,
          ],
        ]),
        tools: {'x': simpleTool((_) => 'ok')},
        onError: (error, _) => errors.add(error),
      ),
    );
    expect(errors.single, isUnsupportedError);
    expect(body, endsWith('data: [DONE]\n\n'));
  });
}
