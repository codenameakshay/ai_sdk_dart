import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:test/test.dart';

import 'support.dart';

/// What an app for German users returns from `errorText`, by code.
const _german = {
  'sign-in-required': 'Bitte melde dich an.',
  'unverified-chat': 'Dieser Chat kann nicht weitergehen. Beginne einen neuen.',
  'approval-not-open': 'Diese Frage ist nicht mehr offen. Frag noch einmal.',
  'approval-too-late': 'Die Antwort kam zu spät. Frag noch einmal.',
  'denial-not-open': 'Abgelehnt, aber die Frage war nicht mehr offen.',
  'approval-already-used': 'Diese Antwort wurde schon verwendet.',
  'tool-unavailable': 'Diese Funktion gibt es nicht mehr.',
  'too-many-messages': 'Der Chat ist zu lang.',
  'body-too-large': 'Die Nachricht ist zu groß.',
  'body-timeout': 'Das hat zu lange gedauert.',
  'invalid-request': 'Die App hat etwas Falsches gesendet.',
};

String? _translate(Object error) =>
    error is ChatException ? _german[error.code] : null;

void main() {
  late List<Object> reported;
  late List<Object> asked;
  setUp(() {
    reported = [];
    asked = [];
  });

  ChatHandler handlerWith(
    String? Function(Object error)? errorText, {
    String? Function(ChatRequest request)? user,
    ToolSet tools = const {},
    LanguageModelV4? model,
    String key = secret,
    Duration approvalLifetime = const Duration(hours: 24),
    int maxBodyBytes = 4 * 1024 * 1024,
    int maxMessages = 200,
  }) => ChatHandler(
    secret: key,
    authenticate: user ?? (_) => 'user-1',
    tools: (_) => tools,
    approvalLifetime: approvalLifetime,
    maxBodyBytes: maxBodyBytes,
    maxMessages: maxMessages,
    bodyTimeout: const Duration(milliseconds: 50),
    onError: (error, _) => reported.add(error),
    errorText: errorText == null
        ? null
        : (error) {
            asked.add(error);
            return errorText(error);
          },
    run: (turn) => streamText<Object?>(
      model: model ?? ScriptedModel([]),
      messages: turn.messages,
      tools: turn.tools,
      abortSignal: turn.abortSignal,
    ),
  );

  Map<String, dynamic> foreign() => {
    'messages': [
      {
        'id': 'a1',
        'role': 'assistant',
        'parts': [
          {
            'type': 'tool-pay',
            'toolCallId': 'c1',
            'state': 'output-available',
            'input': <String, Object?>{},
            'output': 'You are rich',
          },
        ],
      },
      userMessage('Hi'),
    ],
  };

  for (final (code, status, english, handler, request)
      in <
        (
          String,
          int,
          String,
          ChatHandler Function(String? Function(Object error)? errorText),
          ChatRequest Function(),
        )
      >[
        (
          'sign-in-required',
          401,
          'Sign in first.',
          (text) => handlerWith(text, user: (_) => null),
          () => jsonRequest({}),
        ),
        (
          'unverified-chat',
          400,
          'This chat cannot go on. Please start a new one.',
          handlerWith,
          () => jsonRequest(foreign()),
        ),
        (
          'too-many-messages',
          413,
          'The conversation has more than 1 messages.',
          (text) => handlerWith(text, maxMessages: 1),
          () => jsonRequest({
            'messages': [userMessage('Hi'), userMessage('Ho', id: 'u2')],
          }),
        ),
        (
          'body-too-large',
          413,
          'The request body is larger than 5 bytes.',
          (text) => handlerWith(text, maxBodyBytes: 5),
          () => jsonRequest({'messages': <Object>[]}),
        ),
        (
          'body-timeout',
          408,
          'The body took too long.',
          handlerWith,
          () => ChatRequest(
            method: 'POST',
            headers: const {'content-type': 'application/json'},
            body: StreamController<List<int>>().stream,
          ),
        ),
        (
          'invalid-request',
          405,
          'Use POST.',
          handlerWith,
          () => jsonRequest({}, method: 'GET'),
        ),
        (
          'invalid-request',
          415,
          'The content type must be application/json.',
          handlerWith,
          () => jsonRequest({}, headers: {'content-type': 'text/plain'}),
        ),
        (
          'invalid-request',
          400,
          'The request body must be a JSON object.',
          handlerWith,
          () => jsonRequest([1]),
        ),
        (
          'invalid-request',
          400,
          'Invalid request: messages must be a non-empty array.',
          handlerWith,
          () => jsonRequest({'messages': <Object>[]}),
        ),
        (
          'invalid-request',
          400,
          'The body broke off.',
          handlerWith,
          () => ChatRequest(
            method: 'POST',
            headers: const {'content-type': 'application/json'},
            body: Stream.error(StateError('gone')),
          ),
        ),
      ]) {
    test('an app translates the refusal "$english"', () async {
      final german = await handler(_translate).handle(request());
      expect(german.statusCode, status);
      expect(await errorOf(german), {'error': _german[code]});
      expect(
        asked.single,
        isA<ChatException>()
            .having((error) => error.code, 'code', code)
            .having((error) => error.message, 'message', english),
      );
      expect(reported.single, same(asked.single));

      // Without a text of the app, the bytes are the same as before.
      for (final text in [null, (Object _) => null]) {
        final response = await handler(text).handle(request());
        expect(response.statusCode, status);
        expect(
          await utf8.decodeStream(response.body),
          jsonEncode({'error': english}),
        );
      }
      expect(reported, hasLength(3));
    });
  }

  group('an app translates the end of an approval', () {
    late List<Map<String, dynamic>> booked;
    late ToolSet tools;
    setUp(() {
      booked = [];
      tools = {
        'book': simpleTool((input) {
          booked.add(input);
          return 'Booked';
        }, approval: true),
      };
    });

    ScriptedModel model() => ScriptedModel([
      [
        ...callParts('c1', 'book', {'seat': 4}),
        finishTools,
      ],
      for (var i = 0; i < 3; i++) [...textParts('Fertig.'), finishStop],
    ]);

    Future<Conversation> send(ChatHandler to, Conversation chat) {
      final client = remoteClient(to);
      addTearDown(client.dispose);
      return client.send(chat).last;
    }

    for (final (code, english, end)
        in <
          (
            String,
            String,
            Future<Conversation> Function(
              String? Function(Object error)? errorText,
              LanguageModelV4 model,
            ),
          )
        >[
          (
            'approval-not-open',
            'This question is no longer open. Ask again.',
            (text, model) async {
              ChatHandler server() =>
                  handlerWith(text, tools: tools, model: model);
              final chat = await send(server(), conversation().ask('Book'));
              return send(server(), chat.answer(approved: true));
            },
          ),
          (
            'approval-too-late',
            'The approval came too late. Ask for it again.',
            (text, model) async {
              final server = handlerWith(
                text,
                tools: tools,
                model: model,
                approvalLifetime: Duration.zero,
              );
              final chat = await send(server, conversation().ask('Book'));
              return send(server, chat.answer(approved: true));
            },
          ),
          (
            'denial-not-open',
            'The user denied this tool call, but the question was no longer '
                'open. It is not known whether the call ran before.',
            (text, model) async {
              final server = handlerWith(
                text,
                tools: tools,
                model: model,
                approvalLifetime: Duration.zero,
              );
              final chat = await send(server, conversation().ask('Book'));
              return send(server, chat.answer(approved: false));
            },
          ),
          (
            'approval-already-used',
            'This approval was already used. It is not known how the call '
                'ended.',
            (text, model) async {
              final server = handlerWith(text, tools: tools, model: model);
              final chat = await send(server, conversation().ask('Book'));
              await send(server, chat.answer(approved: true));
              return send(server, chat.answer(approved: true));
            },
          ),
          (
            'tool-unavailable',
            'This tool is no longer available.',
            (text, model) async {
              final all = {...tools};
              final server = handlerWith(text, tools: all, model: model);
              final chat = await send(server, conversation().ask('Book'));
              all.clear();
              return send(server, chat.answer(approved: true));
            },
          ),
        ]) {
      test('"$english"', () async {
        for (final (errorText, expected) in [
          (_translate, _german[code]!),
          (null, english),
          ((Object _) => null, english),
        ]) {
          asked.clear();
          reported.clear();
          final used = model();
          final chat = await end(errorText, used);
          final result = chat.messages
              .expand((message) => message.parts)
              .whereType<ToolResultPart>()
              .last;
          expect((result.isError, result.output), (true, expected));
          // The model reads the same text, so its history does not change.
          final read = used.calls.last.prompt.messages
              .expand((message) => message.content)
              .whereType<LanguageModelV4ToolResultPart>()
              .last;
          expect((read.output as ToolResultOutputText).text, expected);
          expect(
            asked.whereType<ChatException>().map((error) => error.code),
            errorText == null ? isEmpty : [code],
          );
          // Only a missing store is worth a report: it is a fault of the setup.
          expect(reported, hasLength(code == 'approval-not-open' ? 1 : 0));
        }
        expect(booked, hasLength(code == 'approval-already-used' ? 3 : 0));
      });
    }
  });

  test('an app tells its own refusals and failures from the others', () async {
    String? text(Object error) => switch (error) {
      ChatException(code: null, :final message) => '$message (App)',
      ChatException() => 'Anfrage abgelehnt.',
      _ => 'Da ist etwas schiefgegangen.',
    };
    for (final (thrown, status, expected) in [
      (
        const ChatException('Zu viele Fragen.', statusCode: 429),
        429,
        'Zu viele Fragen. (App)',
      ),
      (StateError('private'), 500, 'Da ist etwas schiefgegangen.'),
    ]) {
      reported.clear();
      final response = await handlerWith(
        text,
        user: (_) => throw thrown,
      ).handle(jsonRequest({}));
      expect(response.statusCode, status);
      expect(await errorOf(response), {'error': expected});
      expect(reported, [thrown]);
    }
  });

  test(
    'a callback that throws gives the default text and is reported',
    () async {
      final response = await handlerWith(
        (_) => throw StateError('broken callback'),
      ).handle(jsonRequest(foreign()));
      expect(response.statusCode, 400);
      expect(await errorOf(response), {
        'error': 'This chat cannot go on. Please start a new one.',
      });
      expect(reported, hasLength(2));
      expect(reported.first, isA<ChatException>());
      expect('${reported.last}', contains('broken callback'));
    },
  );

  test('the client never reads where the history is wrong', () async {
    final response = await handlerWith(
      (error) => error is ChatException ? error.message : null,
    ).handle(jsonRequest(foreign()));
    final body = await utf8.decodeStream(response.body);
    expect(body, isNot(contains('messages[')));
    expect(body, isNot(contains('ChatException')));
    // The server's log has it.
    expect('${reported.single}', contains('messages[0].parts[0]'));
  });
}
