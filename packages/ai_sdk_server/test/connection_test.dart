import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';
import 'package:test/test.dart';

import 'support.dart';

/// A model that streams from [parts] and remembers its abort signal.
class _LiveModel extends ScriptedModel {
  _LiveModel(this.parts) : super(const []);

  final Stream<LanguageModelV4StreamPart> parts;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    calls.add(options);
    return LanguageModelV4StreamResult(stream: parts);
  }
}

final _question = {
  'messages': [userMessage('Hi')],
};

Future<Uri> _serve(ChatHandler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    request.response.headers.set('access-control-allow-origin', '*');
    handler.serve(request);
  });
  return Uri.parse('http://127.0.0.1:${server.port}/chat');
}

/// A provider that starts to answer and then stays silent.
class _SilentAnthropic {
  static Future<_SilentAnthropic> start() async {
    final provider = _SilentAnthropic._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    addTearDown(provider._server.close);
    return provider;
  }

  _SilentAnthropic._(this._server) {
    _server.listen((socket) {
      requests++;
      socket.done.ignore();
      var answered = false;
      socket.listen(
        (_) {
          if (answered) return;
          answered = true;
          socket.write(
            'HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\r\n'
            'data: {"type":"message_start","message":{"id":"m"}}\n\n'
            'data: {"type":"content_block_start","index":0,'
            '"content_block":{"type":"text","text":""}}\n\n'
            'data: {"type":"content_block_delta","index":0,'
            '"delta":{"type":"text_delta","text":"Hel"}}\n\n',
          );
        },
        onError: (Object _) {},
        onDone: () {
          socket.destroy();
          if (!ended.isCompleted) ended.complete();
        },
      );
    });
  }

  final ServerSocket _server;
  int requests = 0;

  /// Completes when the connection to the provider has ended.
  final ended = Completer<void>();

  LanguageModelV4 get model => AnthropicProvider(
    apiKey: 'unused',
    baseUrl: 'http://127.0.0.1:${_server.port}',
  )('claude-haiku-5-5');
}

void main() {
  test('when the client leaves, the provider request ends', () async {
    final provider = await _SilentAnthropic.start();
    final errors = <Object>[];
    final url = await _serve(
      ChatHandler(
        secret: secret,
        authenticate: (_) => 'user-1',
        // The model is silent, so only a comment can notice the lost client.
        keepAlive: const Duration(milliseconds: 50),
        onError: (error, _) => errors.add(error),
        run: (turn) => streamText<Object?>(
          model: provider.model,
          messages: turn.messages,
          abortSignal: turn.abortSignal,
        ),
      ),
    );
    final client = RemoteConversationTransport(endpoint: url);
    await for (final snapshot in client.send(conversation().ask('Hi'))) {
      final parts = snapshot.messages.last.parts;
      if (parts.whereType<TextPart>().any((part) => part.text == 'Hel')) break;
    }
    client.dispose();
    await provider.ended.future.timeout(const Duration(seconds: 5));
    expect(provider.requests, 1);
    expect(errors, isEmpty, reason: 'a client that leaves is not an error');
  });

  test('when the client leaves, a running approved tool is told', () async {
    final started = Completer<ToolExecutionOptions>();
    final handler = handlerFor(
      ScriptedModel([
        [...callParts('c1', 'work', {}), finishTools],
      ]),
      tools: {
        'work': tool<Map<String, dynamic>, Object?>(
          inputSchema: jsonSchema({'type': 'object'}),
          approvalPolicy: ToolApprovalPolicy.always,
          execute: (_, options) {
            started.complete(options);
            return Completer<Object?>().future;
          },
        ),
      },
      keepAlive: const Duration(milliseconds: 50),
    );
    final client = RemoteConversationTransport(endpoint: await _serve(handler));
    addTearDown(client.dispose);
    final asked = await client.send(conversation().ask('Go')).last;
    final running = client.send(asked.answer(approved: true)).listen((_) {});
    final options = await started.future;
    await running.cancel();
    await options.abortSignal!.onCancelled.timeout(const Duration(seconds: 5));
  });

  test('the abort signal stays silent when the answer is complete', () async {
    late CancellationToken signal;
    final handler = handlerFor(
      ScriptedModel([
        [...textParts('Hello'), finishStop],
      ]),
      onTurn: (turn) => signal = turn.abortSignal,
    );
    await framesOf(await handler.handle(jsonRequest(_question)));
    await pumpEventQueue();
    expect(signal.isCancelled, isFalse);
  });

  test('the app can stop a run, and the client sees it aborted', () async {
    late CancellationToken token;
    final model = _LiveModel(
      StreamController<LanguageModelV4StreamPart>().stream,
    );
    final handler = handlerFor(model, onTurn: (t) => token = t.abortSignal);
    final client = remoteClient(handler);
    addTearDown(client.dispose);
    final answer = client.send(conversation().ask('Hi')).last;
    while (model.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    token.cancel();
    expect(
      (await answer).messages.last.status,
      ConversationMessageStatus.interrupted,
    );
  });

  test('the model call starts only when someone reads the answer', () async {
    final model = ScriptedModel([
      [...textParts('Hi'), finishStop],
    ]);
    final response = await handlerFor(model).handle(jsonRequest(_question));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(model.calls, isEmpty);
    await framesOf(response);
    expect(model.calls, hasLength(1));
  });

  test('a run that ignores the abort signal fails', () async {
    final errors = <Object>[];
    final handler = ChatHandler(
      secret: secret,
      authenticate: (_) => 'user-1',
      onError: (error, _) => errors.add(error),
      run: (turn) => streamText<Object?>(
        model: ScriptedModel([
          [...textParts('Hi'), finishStop],
        ]),
        messages: turn.messages,
      ),
    );
    final frames = await framesOf(await handler.handle(jsonRequest(_question)));
    expect(frames[1]['type'], 'error');
    expect('${errors.single}', contains('turn.abortSignal'));
  });

  test('a run that is returned too late fails', () async {
    final errors = <Object>[];
    final handler = ChatHandler(
      secret: secret,
      authenticate: (_) => 'user-1',
      onError: (error, _) => errors.add(error),
      run: (turn) async {
        final result = await streamText<Object?>(
          model: ScriptedModel([
            [...textParts('Hi'), finishStop],
          ]),
          messages: turn.messages,
          abortSignal: turn.abortSignal,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return result;
      },
    );
    await framesOf(await handler.handle(jsonRequest(_question)));
    expect('${errors.single}', contains('right away'));
  });

  test('a silent run sends comments, and a busy one does not', () async {
    final parts = StreamController<LanguageModelV4StreamPart>();
    final handler = ChatHandler(
      secret: secret,
      authenticate: (_) => 'user-1',
      keepAlive: const Duration(milliseconds: 20),
      run: (turn) => streamText<Object?>(
        model: _LiveModel(parts.stream),
        messages: turn.messages,
        abortSignal: turn.abortSignal,
      ),
    );
    final response = await handler.handle(jsonRequest(_question));
    final text = StringBuffer();
    final done = response.body
        .transform(utf8.decoder)
        .listen(text.write)
        .asFuture<void>();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(
      ': keep-alive\n\n'.allMatches('$text').length,
      inInclusiveRange(2, 8),
    );
    parts.add(finishStop);
    await parts.close();
    await done;
    expect('$text', endsWith('data: [DONE]\n\n'));
  });

  group('a slow client', () {
    ChatHandler handler(
      _LiveModel model, {
      required void Function(Object error) onError,
    }) => ChatHandler(
      secret: secret,
      authenticate: (_) => 'user-1',
      maxBufferedBytes: 10000,
      keepAlive: const Duration(milliseconds: 5),
      onError: (error, _) => onError(error),
      run: (turn) => streamText<Object?>(
        model: model,
        messages: turn.messages,
        abortSignal: turn.abortSignal,
      ),
    );

    test('stops the run instead of filling the memory', () async {
      var produced = 0;
      final stopped = Completer<void>();
      Stream<LanguageModelV4StreamPart> endless() async* {
        try {
          while (true) {
            produced++;
            yield StreamPartTextDelta(id: '0', delta: 'x' * 500);
            await Future<void>.delayed(Duration.zero);
          }
        } finally {
          stopped.complete();
        }
      }

      final errors = <Object>[];
      final response = await handler(
        _LiveModel(endless()),
        onError: errors.add,
      ).handle(jsonRequest(_question));
      final received = <int>[];
      final done = Completer<void>();
      late final StreamSubscription<List<int>> reading;
      reading = response.body.listen((chunk) {
        received.addAll(chunk);
        if (received.length == chunk.length) reading.pause();
      }, onDone: done.complete);
      await stopped.future.timeout(const Duration(seconds: 5));
      expect(produced, lessThan(60));
      expect('${errors.single}', contains('too slowly'));

      reading.resume();
      await done.future;
      final text = utf8.decode(received);
      expect(text.length, lessThan(12000));
      expect(
        text,
        endsWith(
          'data: {"type":"error","errorText":"An error occurred."}\n\n'
          'data: {"type":"finish","finishReason":"error"}\n\n'
          'data: [DONE]\n\n',
        ),
      );
    });

    test('that pauses and catches up misses nothing', () async {
      final response = await handler(
        _LiveModel(
          Stream.fromIterable([
            const StreamPartTextStart(id: '0'),
            for (var i = 0; i < 40; i++)
              StreamPartTextDelta(id: '0', delta: '$i,'),
            const StreamPartTextEnd(id: '0'),
            finishStop,
          ]),
        ),
        onError: (error) => fail('$error'),
      ).handle(jsonRequest(_question));
      final received = <int>[];
      final done = Completer<void>();
      late final StreamSubscription<List<int>> reading;
      reading = response.body.listen((chunk) {
        received.addAll(chunk);
        reading.pause(Future<void>.delayed(const Duration(milliseconds: 1)));
      }, onDone: done.complete);
      await done.future;
      final deltas = RegExp(
        '"delta":"(.*?)"',
      ).allMatches(utf8.decode(received)).map((match) => match[1]);
      expect(deltas.join(), [for (var i = 0; i < 40; i++) '$i,'].join());
    });
  });

  group('over dart:io', () {
    test('a chat works and keeps headers that the app has set', () async {
      final url = await _serve(
        handlerFor(
          ScriptedModel([
            [...textParts('Hello'), finishStop],
          ]),
        ),
      );
      final http = HttpClient();
      addTearDown(http.close);
      final request = await http.postUrl(url);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(_question));
      final response = await request.close();
      expect(response.statusCode, 200);
      expect(response.headers.value('access-control-allow-origin'), '*');
      expect(response.headers.value('content-type'), 'text/event-stream');
      expect(await utf8.decodeStream(response), contains('Hello'));
    });

    test('a refused client reads the reason', () async {
      final url = await _serve(
        ChatHandler(
          secret: secret,
          authenticate: (request) => request.headers['authorization'],
          maxBodyBytes: 100000,
          run: (_) => throw UnimplementedError(),
        ),
      );
      final http = HttpClient();
      addTearDown(http.close);
      for (final (user, status) in [(null, 401), ('user-1', 413)]) {
        final request = await http.postUrl(url);
        request.headers.contentType = ContentType.json;
        if (user != null) request.headers.set('authorization', user);
        request.contentLength = 200000;
        request.add(List.filled(200000, 32));
        final response = await request.close();
        expect(response.statusCode, status);
        expect(await utf8.decodeStream(response), contains('error'));
      }
    });

    test('a refused client that never ends its body is cut off', () async {
      final url = await _serve(
        ChatHandler(
          secret: secret,
          authenticate: (_) => null,
          bodyTimeout: const Duration(milliseconds: 200),
          run: (_) => throw UnimplementedError(),
        ),
      );
      final socket = await Socket.connect(url.host, url.port);
      addTearDown(socket.destroy);
      socket.write(
        'POST /chat HTTP/1.1\r\nhost: chat.test\r\n'
        'content-type: application/json\r\ncontent-length: 100\r\n\r\n{',
      );
      // dart:io holds the 401 back until the body is complete, so the stream
      // ends only when the server gives up.
      await socket.drain<void>().timeout(const Duration(seconds: 5));
    });
  });
}
