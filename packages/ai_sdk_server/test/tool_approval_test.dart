import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support.dart';

/// A chat whose model wants to delete a file, which needs approval.
class _Bench {
  _Bench({
    FutureOr<bool> Function(String id)? claimApproval,
    Duration approvalLifetime = const Duration(hours: 24),
    Object input = const {'path': 'a.txt'},
    FutureOr<Object?> Function(Map<String, dynamic> input)? delete,
  }) {
    model = ScriptedModel([
      [
        ...textParts('I need to delete it.'),
        ...callParts('c1', 'delete', input),
        finishTools,
      ],
      for (var i = 0; i < 5; i++) [...textParts('Answer $i.'), finishStop],
    ]);
    tools = {
      'delete': simpleTool((input) {
        deleted.add(input);
        return delete == null ? {'ok': true} : delete(input);
      }, approval: true),
    };
    handler = handlerWith(claimApproval, approvalLifetime);
  }

  late final ScriptedModel model;
  late final ToolSet tools;
  late final ChatHandler handler;
  final deleted = <Map<String, dynamic>>[];
  final turns = <ChatTurn>[];
  final errors = <Object>[];

  ChatHandler handlerWith([
    FutureOr<bool> Function(String id)? claimApproval,
    Duration approvalLifetime = const Duration(hours: 24),
    ToolSet? otherTools,
  ]) => handlerFor(
    model,
    tools: otherTools ?? tools,
    claimApproval: claimApproval,
    approvalLifetime: approvalLifetime,
    onTurn: turns.add,
    onError: (error, _) => errors.add(error),
  );

  Future<Conversation> send(
    Conversation conversation, {
    ChatHandler? to,
    void Function(Map<String, dynamic> body)? tamper,
  }) {
    final client = remoteClient(to ?? handler, tamper: tamper);
    addTearDown(client.dispose);
    return client.send(conversation).last;
  }

  Future<Conversation> ask() => send(conversation().ask('Delete a.txt'));

  /// The last result that the model read.
  Map<String, Object?> get lastResult =>
      ((describeMessages(turns.last.messages) as List).lastWhere(
                    (message) => (message as Map)['role'] == 'tool',
                  )
                  as Map)['parts']
              .last
          as Map<String, Object?>;
}

ToolResultPart _result(Conversation conversation) => conversation.messages
    .expand((message) => message.parts)
    .whereType<ToolResultPart>()
    .last;

final _refusedRequest = throwsA(
  isA<RemoteProtocolException>().having(
    (error) => error.message,
    'message',
    contains('400'),
  ),
);

Map<String, dynamic> _toolPart(Map<String, dynamic> body) =>
    ((body['messages'] as List).expand((m) => (m as Map)['parts'] as List))
        .cast<Map<String, dynamic>>()
        .firstWhere((part) => part['type'] == 'tool-delete');

void main() {
  test('the run waits, runs the approved call, and goes on', () async {
    final bench = _Bench();
    final asked = await bench.ask();
    expect(
      asked.messages.last.status,
      ConversationMessageStatus.pendingApproval,
    );
    expect(bench.deleted, isEmpty);
    expect(bench.model.calls, hasLength(1));

    final done = await bench.send(asked.answer(approved: true));
    expect(bench.deleted, [
      {'path': 'a.txt'},
    ]);
    expect(done.messages, hasLength(2), reason: 'one answer, continued');
    expect(done.messages.last.status, ConversationMessageStatus.complete);
    expect(_result(done).output, {'ok': true});
    expect(
      done.messages.last.parts.whereType<TextPart>().map((part) => part.text),
      ['I need to delete it.', 'Answer 0.'],
    );
    expect((describeMessages(bench.turns.last.messages) as List).skip(2), [
      {
        'role': 'tool',
        'parts': [
          {
            'result': 'c1',
            'name': 'delete',
            'isError': false,
            'output': ['text', '{"ok":true}'],
            'options': null,
          },
        ],
      },
    ]);

    // The next question carries the same history.
    final before = describeMessages(bench.model.calls.last.prompt.messages);
    await bench.send(done.ask('Thanks'));
    final after = describeMessages(bench.model.calls.last.prompt.messages);
    expect((after as List).take(3), before);
    expect(bench.errors, isEmpty);
  });

  test('a denial reaches the model and nothing runs', () async {
    final bench = _Bench();
    final done = await bench.send(
      (await bench.ask()).answer(approved: false, reason: 'Keep it'),
    );
    expect(bench.deleted, isEmpty);
    expect(done.messages.last.status, ConversationMessageStatus.complete);
    expect(_result(done).outputKind, 'execution_denied');
    const text = 'The user denied this tool call. Reason: Keep it';
    expect(bench.lastResult['output'], ['text', text]);
    expect(bench.lastResult['isError'], isTrue);

    await bench.send(done.ask('Fine'));
    expect(bench.lastResult['output'], ['text', text]);
  });

  test('the approved call runs with the exact input', () async {
    final bench = _Bench(input: {'id': 9007199254740993});
    final asked = await bench.ask();
    // What a JavaScript client sends back.
    await bench.send(
      asked.answer(approved: true),
      tamper: (body) => _toolPart(body)['input'] = {'id': 9007199254740992},
    );
    expect(bench.deleted, [
      {'id': 9007199254740993},
    ]);
  });

  group('a client cannot', () {
    late _Bench bench;
    late Conversation approved;

    setUp(() async {
      bench = _Bench();
      approved = (await bench.ask()).answer(approved: true);
    });

    tearDown(() {
      expect(bench.deleted, isEmpty);
      expect(bench.model.calls, hasLength(1), reason: 'no second model call');
    });

    for (final (what, change) in <(String, void Function(Map))>[
      ('change the input', (part) => part['input'] = {'path': '/'}),
      ('change the tool', (part) => part['type'] = 'tool-format'),
      ('change the call id', (part) => part['toolCallId'] = 'c2'),
      ('invent the approval id', (part) => part['approval']['id'] = 'yes'),
      (
        'invent the approval signature',
        (part) => part['approval']['id'] = '${part['approval']['id']}'
            .split('.')
            .take(2)
            .followedBy(['AAAA'])
            .join('.'),
      ),
      (
        'move the issue time',
        (part) => part['approval']['id'] =
            '9${'${part['approval']['id']}'.substring(1)}',
      ),
      (
        'use the call signature as an approval',
        (part) {
          final [issued, instance, _] = '${part['approval']['id']}'.split('.');
          final signature =
              part['callProviderMetadata']['aiSdkServer']['signature'];
          part['approval']['id'] = '$issued.$instance.$signature';
        },
      ),
      ('drop the answer', (part) => part['approval'].remove('approved')),
      ('leave it unanswered', (part) => part['state'] = 'approval-requested'),
      (
        'claim a result instead',
        (part) => part
          ..['state'] = 'output-available'
          ..['output'] = {'ok': true},
      ),
      (
        'claim a result with the call signature',
        (part) => part
          ..['state'] = 'output-available'
          ..['output'] = {'ok': true}
          ..['resultProviderMetadata'] = part['callProviderMetadata'],
      ),
      // Reaches the server as 1e999, which Dart reads as infinity.
      (
        'send a result out of range',
        (part) => part
          ..['state'] = 'output-available'
          ..['output'] = 'OUT_OF_RANGE'
          ..['resultProviderMetadata'] = part['callProviderMetadata'],
      ),
      ('invent a tool state', (part) => part['state'] = 'done'),
    ]) {
      test(what, () async {
        await expectLater(
          bench.send(approved, tamper: (body) => change(_toolPart(body))),
          _refusedRequest,
        );
      });
    }

    test('use an approval in another chat', () async {
      await expectLater(
        bench.send(approved, tamper: (body) => body['id'] = 'other-chat'),
        _refusedRequest,
      );
    });

    test('use the approval of another user', () async {
      final other = handlerFor(
        bench.model,
        tools: bench.tools,
        user: (_) => 'user-2',
      );
      await expectLater(bench.send(approved, to: other), _refusedRequest);
    });

    test(
      'skip an open approval by appending an input-streaming tool part',
      () async {
        await expectLater(
          bench.send(
            approved,
            tamper: (body) {
              _toolPart(body)['state'] = 'approval-requested';
              final parts =
                  ((body['messages'] as List).last as Map)['parts'] as List;
              parts.add({
                'type': 'tool-fake',
                'toolCallId': 'fake',
                'state': 'input-streaming',
              });
            },
          ),
          _refusedRequest,
        );
      },
    );
  });

  test('a call that needs no approval cannot be approved again', () async {
    var runs = 0;
    final model = ScriptedModel([
      [...callParts('c1', 'delete', {}), finishTools],
      [...textParts('Done.'), finishStop],
    ]);
    final handler = handlerFor(
      model,
      tools: {'delete': simpleTool((_) => ++runs)},
    );
    final bench = _Bench();
    final done = await bench.send(conversation().ask('Go'), to: handler);
    await expectLater(
      bench.send(
        done,
        to: handler,
        tamper: (body) => _toolPart(body)
          ..['state'] = 'approval-responded'
          ..['approval'] = {'id': 'approval_c1', 'approved': true},
      ),
      _refusedRequest,
    );
    expect(runs, 1);
  });

  group('an approval is used once', () {
    test('when the client sends the same request again', () async {
      final bench = _Bench();
      final approved = (await bench.ask()).answer(approved: true);
      await bench.send(approved);
      final again = await bench.send(approved);
      expect(bench.deleted, hasLength(1));
      expect(_result(again).isError, isTrue);
      expect(_result(again).output, contains('already used'));
      expect(again.messages.last.status, ConversationMessageStatus.complete);
    });

    for (final (name, reads) in [
      ('after the tool ran', true),
      ('before the server began to answer', false),
    ]) {
      test('when the response got lost $name', () async {
        final bench = _Bench();
        final asked = await bench.ask();
        final answered = asked.answer(approved: true);
        var requests = 0;
        final client = RemoteConversationTransport(
          endpoint: Uri.parse('https://chat.test'),
          client: MockClient.streaming((request, body) async {
            final response = await bench.handler.handle(
              ChatRequest(
                method: request.method,
                headers: request.headers,
                body: body,
              ),
            );
            if (requests++ == 0) {
              if (reads) await response.body.drain<void>();
              throw http.ClientException('The connection broke');
            }
            return http.StreamedResponse(
              response.body,
              response.statusCode,
              headers: response.headers,
            );
          }),
        );
        addTearDown(client.dispose);
        await expectLater(
          client.send(answered).last,
          throwsA(isA<http.ClientException>()),
        );
        expect(bench.deleted, hasLength(reads ? 1 : 0));

        // The app sends the same answer again.
        final done = await client.send(answered).last;
        expect(bench.deleted, hasLength(1));
        expect(done.messages.last.status, ConversationMessageStatus.complete);
      });
    }

    test('when two requests arrive together', () async {
      final bench = _Bench();
      final approved = (await bench.ask()).answer(approved: true);
      await Future.wait([bench.send(approved), bench.send(approved)]);
      expect(bench.deleted, hasLength(1));
    });

    test('when the call failed', () async {
      final bench = _Bench(delete: (_) => throw StateError('disk'));
      final approved = (await bench.ask()).answer(approved: true);
      expect(_result(await bench.send(approved)).output, 'An error occurred.');
      await bench.send(approved);
      expect(bench.deleted, hasLength(1));
    });

    test('and a denial uses it up', () async {
      final bench = _Bench();
      final asked = await bench.ask();
      await bench.send(asked.answer(approved: false));
      await bench.send(asked.answer(approved: true));
      expect(bench.deleted, isEmpty);
      expect(bench.lastResult['output'], ['text', contains('already used')]);
    });

    test('and a denial that is sent again stays one', () async {
      final bench = _Bench();
      final denied = (await bench.ask()).answer(approved: false);
      await bench.send(denied);
      final again = await bench.send(denied);
      expect(_result(again).outputKind, 'execution_denied');
      expect(bench.deleted, isEmpty);
    });

    test('and a denial after an approval says that the call may have '
        'run', () async {
      final bench = _Bench();
      final asked = await bench.ask();
      await bench.send(asked.answer(approved: true));
      final done = await bench.send(asked.answer(approved: false));
      expect(bench.deleted, hasLength(1));
      expect(_result(done).output, contains('It is not known how'));
      expect(bench.lastResult['output'], ['text', contains('already used')]);
      // The chat goes on after it.
      final next = await bench.send(done.ask('And now?'));
      expect(next.messages.last.status, ConversationMessageStatus.complete);
      // The model must not read later that the call was denied: it ran.
      expect(bench.lastResult['output'], ['text', contains('already used')]);
    });

    test('as the app records it', () async {
      final claimed = <String>{};
      final bench = _Bench(claimApproval: (id) async => claimed.add(id));
      final approved = (await bench.ask()).answer(approved: true);
      // Another instance of the app, with the same store.
      final other = bench.handlerWith(claimed.add);
      await bench.send(approved, to: other);
      await bench.send(approved);
      expect(bench.deleted, hasLength(1));
      expect(claimed, hasLength(1));
      expect(bench.errors, isEmpty);
    });
  });

  test('without a store, another instance does not run the call', () async {
    final bench = _Bench();
    final approved = (await bench.ask()).answer(approved: true);
    final done = await bench.send(approved, to: bench.handlerWith());
    expect(bench.deleted, isEmpty);
    expect(_result(done).output, 'This question is no longer open. Ask again.');
    expect('${bench.errors.single}', contains('claimApproval'));
  });

  test(
    'an instance with a store does not run an approval issued without one',
    () async {
      final bench = _Bench();
      final approved = (await bench.ask()).answer(approved: true);
      // The first instance runs the call and records it only in memory.
      await bench.send(approved);
      expect(bench.deleted, hasLength(1));

      // Another instance with a shared store cannot tell whether the first
      // instance already ran it, so it must refuse the instance-bound id.
      final claimed = <String>{};
      final done = await bench.send(
        approved,
        to: bench.handlerWith(claimed.add),
      );
      expect(bench.deleted, hasLength(1));
      expect(claimed, isEmpty);
      expect(_result(done).isError, isTrue);
      expect(
        _result(done).output,
        'This question is no longer open. Ask again.',
      );
    },
  );

  test('an old approval is too late', () async {
    final claimed = <String>[];
    final bench = _Bench(
      approvalLifetime: Duration.zero,
      claimApproval: (id) {
        claimed.add(id);
        return true;
      },
    );
    final done = await bench.send((await bench.ask()).answer(approved: true));
    expect(bench.deleted, isEmpty);
    expect(claimed, isEmpty);
    expect(_result(done).output, contains('too late'));
    expect(done.messages.last.status, ConversationMessageStatus.complete);
  });

  test('a denial after a restart or after approvalLifetime does not claim the '
      'call was denied', () async {
    final bench = _Bench();
    final asked = await bench.ask();
    await bench.send(asked.answer(approved: true));
    expect(bench.deleted, hasLength(1));

    final afterRestart = await bench.send(
      asked.answer(approved: false),
      to: bench.handlerWith(),
    );
    expect(_result(afterRestart).outputKind, isNot('execution_denied'));
    expect(
      _result(afterRestart).output,
      'This question is no longer open. Ask again.',
    );
    expect(bench.lastResult['output'], [
      'text',
      'This question is no longer open. Ask again.',
    ]);

    final expired = _Bench(approvalLifetime: Duration.zero);
    final old = await expired.ask();
    final tooLate = await expired.send(old.answer(approved: false));
    expect(_result(tooLate).outputKind, isNot('execution_denied'));
    expect(
      _result(tooLate).output,
      'The approval came too late. Ask for it again.',
    );
    expect(expired.lastResult['output'], [
      'text',
      'The approval came too late. Ask for it again.',
    ]);
  });

  test('a tool that the user has lost does not run', () async {
    final bench = _Bench();
    final approved = (await bench.ask()).answer(approved: true);
    final claimed = <String>{};
    final shared = _Bench(claimApproval: claimed.add);
    final asked = await shared.ask();
    final done = await shared.send(
      asked.answer(approved: true),
      to: shared.handlerWith(claimed.add, const Duration(hours: 1), const {}),
    );
    expect(shared.deleted, isEmpty);
    expect(_result(done).output, 'This tool is no longer available.');
    expect(approved.messages, hasLength(2));
  });

  test('the approved input is checked against the schema again', () async {
    final claimed = <String>{};
    final bench = _Bench(claimApproval: claimed.add);
    final asked = await bench.ask();
    var ran = false;
    final stricter = <String, Tool<dynamic, dynamic>>{
      'delete': tool<String, Object?>(
        inputSchema: Schema(
          jsonSchema: const {'type': 'object'},
          fromJson: (json) => json['newPath'] as String,
        ),
        approvalPolicy: ToolApprovalPolicy.always,
        execute: (_, _) async => ran = true,
      ),
    };
    final done = await bench.send(
      asked.answer(approved: true),
      to: bench.handlerWith(claimed.add, const Duration(hours: 1), stricter),
    );
    expect(ran, isFalse);
    expect(_result(done).output, 'The tool input was not valid.');
    expect(bench.errors.single, isA<InvalidToolInput>());
  });

  test('a new question instead of an answer leaves the call undone', () async {
    final bench = _Bench();
    final asked = await bench.ask();
    await bench.send(asked.ask('Never mind'));
    expect(bench.deleted, isEmpty);
    expect(bench.lastResult['output'], [
      'text',
      'The user did not answer the approval request.',
    ]);
  });

  test('an answer that got lost is not acted on later', () async {
    final bench = _Bench();
    final asked = await bench.ask();
    for (final (approved, text) in [
      (true, contains('interrupted')),
      (false, 'The user denied this tool call.'),
    ]) {
      await bench.send(asked.answer(approved: approved).ask('Hello?'));
      expect(bench.lastResult['output'], ['text', text]);
    }
    expect(bench.deleted, isEmpty);
  });

  test('parallel calls keep their order when one needs approval', () async {
    final turns = <ChatTurn>[];
    final handler = handlerFor(
      ScriptedModel([
        [
          ...callParts('c1', 'delete', {}),
          ...callParts('c2', 'now', {}),
          ...callParts('c3', 'delete', {}),
          finishTools,
        ],
        [...textParts('Done.'), finishStop],
        [...textParts('Bye.'), finishStop],
      ]),
      onTurn: turns.add,
      tools: {
        'delete': simpleTool((_) => 'deleted', approval: true),
        'now': simpleTool((_) => 'noon'),
      },
    );
    final bench = _Bench();
    final asked = await bench.send(conversation().ask('Go'), to: handler);
    expect(
      asked.messages.last.parts.whereType<ApprovalPart>().map((a) => a.callId),
      ['c1', 'c3'],
    );
    final done = await bench.send(asked.answer(approved: true), to: handler);
    await bench.send(done.ask('Bye'), to: handler);
    List<Object?> results(ChatTurn turn) => [
      for (final message in describeMessages(turn.messages) as List)
        if ((message as Map)['role'] == 'tool')
          for (final part in message['parts'] as List)
            '${(part as Map)['result']}: ${(part['output'] as List).last}',
    ];
    expect(results(turns[1]), ['c1: deleted', 'c2: noon', 'c3: deleted']);
    expect(results(turns[2]), results(turns[1]));
  });

  test('a provider may count its call ids from zero each time', () async {
    final turns = <ChatTurn>[];
    final errors = <Object>[];
    final deleted = <Object?>[];
    final model = ScriptedModel([
      [...callParts('call_0', 'now', {}), finishTools],
      [
        ...callParts('call_0', 'delete', {'n': 1}),
        finishTools,
      ],
      [...textParts('One.'), finishStop],
      [
        ...callParts('call_0', 'delete', {'n': 2}),
        finishTools,
      ],
      [...callParts('call_0', 'now', {}), finishTools],
      [...textParts('Two.'), finishStop],
      [...textParts('Bye.'), finishStop],
    ]);
    final handler = handlerFor(
      model,
      onTurn: turns.add,
      onError: (error, _) => errors.add(error),
      tools: {
        'delete': simpleTool((input) {
          deleted.add(input['n']);
          return 'deleted ${input['n']}';
        }, approval: true),
        'now': simpleTool((_) => 'noon'),
      },
    );
    final bench = _Bench();
    var chat = conversation();
    for (final question in ['First', 'Second']) {
      chat = await bench.send(chat.ask(question), to: handler);
      chat = await bench.send(chat.answer(approved: true), to: handler);
    }
    expect(deleted, [1, 2]);
    await bench.send(chat.ask('Bye'), to: handler);

    // The model reads its own ids, in the order in which it made the calls.
    final parts = [
      for (final message in describeMessages(turns.last.messages) as List)
        ...(message as Map)['parts'] as List,
    ].cast<Map<Object?, Object?>>();
    expect(parts.map((part) => part['call']).nonNulls, [
      for (var i = 0; i < 4; i++) 'call_0',
    ]);
    expect(
      [
        for (final part in parts)
          if (part['result'] == 'call_0') (part['output']! as List).last,
      ],
      ['noon', 'deleted 1', 'deleted 2', 'noon'],
    );
    expect(errors, isEmpty);
  });

  test('calls with one provider id keep their result and approval', () async {
    final deleted = <Object?>[];
    var clock = 0;
    final handler = handlerFor(
      ScriptedModel([
        for (var i = 0; i < 2; i++) ...[
          [...callParts('call_0', 'now', {}), finishTools],
          [
            ...callParts('call_0', 'delete', {'n': 1}),
            finishTools,
          ],
          [...textParts('Done.'), finishStop],
        ],
      ]),
      tools: {
        'delete': simpleTool((input) {
          deleted.add(input['n']);
          return 'deleted';
        }, approval: true),
        'now': simpleTool((_) => 'time ${++clock}'),
      },
    );
    final bench = _Bench();
    var chat = await bench.send(conversation().ask('First'), to: handler);
    chat = await bench.send(chat.answer(approved: true), to: handler);
    final asked = await bench.send(chat.ask('Second'), to: handler);
    // In order: now, delete, now, delete. Only the wire ids differ.
    List<Map<String, dynamic>> calls(Map<String, dynamic> body) => [
      for (final message in body['messages'] as List)
        for (final part in (message as Map)['parts'] as List)
          if ('${(part as Map)['type']}'.startsWith('tool-'))
            part as Map<String, dynamic>,
    ];
    await expectLater(
      bench.send(
        asked.answer(approved: true),
        to: handler,
        tamper: (body) {
          final [_, first, _, second] = calls(body);
          second['approval'] = first['approval'];
        },
      ),
      _refusedRequest,
      reason: 'the answer to the first request',
    );
    await expectLater(
      bench.send(
        asked.ask('Well?'),
        to: handler,
        tamper: (body) {
          final [first, _, second, _] = calls(body);
          for (final key in ['output', 'resultProviderMetadata']) {
            second[key] = first[key];
          }
        },
      ),
      _refusedRequest,
      reason: 'the result of the first call',
    );
    expect(deleted, [1]);
  });

  test('only a call with an approval request can be called denied', () async {
    final bench = _Bench();
    final done = await bench.send((await bench.ask()).answer(approved: true));
    for (final approval in [
      null,
      {'id': 'x.y.z', 'approved': false, 'reason': 'It failed'},
    ]) {
      await expectLater(
        bench.send(
          done.ask('Well?'),
          tamper: (body) => _toolPart(body)
            ..['state'] = 'output-denied'
            ..['approval'] = approval,
        ),
        _refusedRequest,
      );
    }
    await expectLater(
      bench.send(
        done.ask('Well?'),
        tamper: (body) => _toolPart(body)['state'] = 'output-denied',
      ),
      _refusedRequest,
      reason: 'the answer to this approval was yes',
    );
    // The answer itself is the client's word, as the ADR says.
    await bench.send(
      done.ask('Well?'),
      tamper: (body) => _toolPart(body)
        ..['state'] = 'output-denied'
        ..['approval']['approved'] = false,
    );
    expect(bench.lastResult['output'], ['text', contains('denied')]);
  });

  test('an approved tool gets its context, the history and a stream', () async {
    late ToolExecutionOptions seen;
    late Object context;
    final handler = handlerFor(
      ScriptedModel([
        [...callParts('c1', 'work', {}), finishTools],
        [...textParts('Done.'), finishStop],
      ]),
      tools: {
        'work': toolWithContext<Map<String, dynamic>, Object?, String>(
          inputSchema: jsonSchema({'type': 'object'}),
          context: 'user-db',
          approvalPolicy: ToolApprovalPolicy.always,
          execute: (_, value, options) async {
            context = value;
            seen = options;
            return Stream.fromIterable(['half', 'full']);
          },
        ),
      },
    );
    final bench = _Bench();
    final asked = await bench.send(conversation().ask('Go'), to: handler);
    final done = await bench.send(asked.answer(approved: true), to: handler);
    expect(context, 'user-db');
    expect(seen.toolCallId, 'c1');
    expect(seen.messages, hasLength(2));
    expect(_result(done).output, 'full');
  });

  test('approval of a call that the provider runs is an error', () async {
    final errors = <Object>[];
    final handler = handlerFor(
      ScriptedModel([providerApprovalParts]),
      onError: (error, _) => errors.add(error),
    );
    final frames = await framesOf(
      await handler.handle(
        jsonRequest({
          'messages': [userMessage('Hi')],
        }),
      ),
    );
    expect(errors.single, isUnsupportedError);
    expect(
      frames.map((frame) => frame['type']),
      isNot(contains('tool-approval-request')),
    );
    expect(frames.last, {'type': 'finish', 'finishReason': 'error'});
  });

  test('the approval id does not show the secret', () async {
    final bench = _Bench();
    final asked = await bench.ask();
    expect(
      jsonEncode(ConversationCodec.encode(asked)),
      isNot(contains(secret)),
    );
  });
}
