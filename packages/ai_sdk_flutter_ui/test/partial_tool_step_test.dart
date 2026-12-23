import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

const _interrupted =
    'This tool call was interrupted. It is not known whether it ran.';
const _unanswered = 'The user did not answer the approval request.';

LanguageModelV4ToolCallPart _call(String id, [Object input = const {}]) =>
    LanguageModelV4ToolCallPart(
      toolCallId: id,
      toolName: id,
      input: input,
      providerOptions: {
        'mock': {'signature': 'sig-$id'},
      },
    );

Tool<Map<String, dynamic>, Object?> _tool(
  FutureOr<Object?> Function() execute, {
  bool asks = false,
}) => tool(
  inputSchema: jsonSchema({'type': 'object'}),
  approvalPolicy: asks ? ToolApprovalPolicy.always : ToolApprovalPolicy.never,
  execute: (_, _) async => execute(),
);

/// What a request sent, one entry for each part.
List<String> _parts(LanguageModelV4CallOptions request) => [
  for (final message in request.prompt.messages)
    for (final part in message.content)
      switch (part) {
        LanguageModelV4TextPart(:final text) => '${message.role.name}: $text',
        LanguageModelV4ToolCallPart(:final toolCallId) => 'call $toolCallId',
        LanguageModelV4ToolResultPart(:final toolCallId, :final output) =>
          'result $toolCallId: ${(output as ToolResultOutputText).text}',
        _ => '${part.runtimeType}',
      },
];

/// Counts how often each tool ran.
class _Runs {
  final counts = <String, int>{};
  int add(String name) => counts[name] = (counts[name] ?? 0) + 1;
}

typedef _Start = ChatController Function(ToolLoopAgent agent);

void main() {
  final kinds = <String, _Start>{
    'ChatController': (_) => ChatController(),
    'LocalConversationBackend': (agent) => ConversationChatController(
      ConversationController(
        LocalConversationBackend(
          agent: agent,
          initial: Conversation(id: 'chat', messages: const []),
        ),
      ),
    ),
  };

  for (final MapEntry(key: kind, value: start) in kinds.entries) {
    group('$kind:', () {
      late MockLanguageModelV4 model;
      late ToolLoopAgent agent;
      late ChatController chat;

      void setUpChat(
        List<List<LanguageModelV4ContentPart>> responses,
        ToolSet tools, {
        int maxToolConcurrency = 1,
        bool stopOnToolWithoutExecute = false,
      }) {
        model = MockLanguageModelV4(responses: responses);
        agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          maxToolConcurrency: maxToolConcurrency,
          stopOnToolWithoutExecute: stopOnToolWithoutExecute,
          tools: tools,
        );
        chat = start(agent);
        addTearDown(chat.dispose);
      }

      Future<void> send(String text) async {
        unawaited(chat.sendMessage(agent: agent, text: text));
        await Future<void>.delayed(Duration.zero);
      }

      void answer(String callId, {required bool approved, String? reason}) =>
          chat.addToolApprovalResponse(
            approvalId: chat.pendingApprovalRequests
                .firstWhere((r) => r.toolCall.toolCallId == callId)
                .approvalId,
            approved: approved,
            reason: reason,
          );

      Future<void> until(ChatStatus status) async {
        await pumpUntil(() => chat.status == status);
        expect(chat.status, status);
      }

      test('a stop keeps the finished tools of a step', () async {
        final started = Completer<void>();
        final late = Completer<String>();
        final runs = _Runs();
        setUpChat(
          [
            [mockText('Booking.'), _call('a'), _call('b'), _call('c')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() => 'A${runs.add('a')}'),
            'b': _tool(() {
              started.complete();
              return late.future;
            }),
            'c': _tool(() => 'C${runs.add('c')}'),
          },
        );
        await send('go');
        await started.future;
        await chat.stop();

        await send('next');
        await until(ChatStatus.ready);
        final request = _parts(model.streamCalls.last);
        expect(request, [
          'user: go',
          'assistant: Booking.',
          'call a',
          'call b',
          'call c',
          'result a: A1',
          'result b: $_interrupted',
          'result c: $_interrupted',
          'user: next',
        ]);
        expect(runs.counts, {'a': 1});

        // The stopped tool ignores the cancellation and finishes now.
        late.complete('too late');
        await send('again');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last).take(request.length), request);
        expect(
          _parts(model.streamCalls.last).where((p) => p.startsWith('result b')),
          hasLength(1),
        );
      });

      test('a stop keeps a tool that overtook an earlier one', () async {
        setUpChat(
          [
            [_call('a'), _call('b')],
            [mockText('ok')],
          ],
          {'a': _tool(() => Completer<String>().future), 'b': _tool(() => 'B')},
          maxToolConcurrency: 2,
        );
        await send('go');
        await pumpUntil(() => false, tries: 10);
        await chat.stop();
        await send('next');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'call a',
          'call b',
          'result a: $_interrupted',
          'result b: B',
          'user: next',
        ]);
      });

      test('a stopped call keeps the data that its provider sent', () async {
        final started = Completer<void>();
        setUpChat(
          [
            [_call('a')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() {
              started.complete();
              return Completer<String>().future;
            }),
          },
        );
        await send('go');
        await started.future;
        await chat.stop();
        await send('next');
        await until(ChatStatus.ready);
        final call = model.streamCalls.last.prompt.messages
            .expand((m) => m.content)
            .whereType<LanguageModelV4ToolCallPart>()
            .single;
        expect(call.providerOptions, {
          'mock': {'signature': 'sig-a'},
        });
      });

      test('an error keeps the finished tools of a step', () async {
        setUpChat(
          [
            [_call('a'), _call('bad', 'no object'), _call('b')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() => 'A'),
            'bad': _tool(() => 'never'),
            'b': _tool(() => throw TimeoutException('slow')),
          },
        );
        await send('go');
        await until(ChatStatus.error);
        await send('next');
        await pumpUntil(() => model.streamCalls.length == 2);
        final request = _parts(model.streamCalls.last);
        expect(request.sublist(0, 5), [
          'user: go',
          'call a',
          'call bad',
          'call b',
          'result a: A',
        ]);
        expect(request[5], contains('not a JSON object'));
        expect(request.sublist(6), ['result b: $_interrupted', 'user: next']);
      });

      test('a tool that throws does not end the turn', () async {
        setUpChat(
          [
            [_call('a'), _call('b')],
            [mockText('sorry')],
            [mockText('ok')],
          ],
          {'a': _tool(() => throw StateError('full')), 'b': _tool(() => 'B')},
        );
        await send('go');
        await until(ChatStatus.ready);
        expect(chat.messages.last.text, 'sorry');
        final results = kind == 'ChatController'
            ? chat.lastToolResults
            : [
                for (final message in chat.messages)
                  ...?message.parts?.whereType<LanguageModelV4ToolResultPart>(),
              ];
        expect(results.map((r) => r.toolCallId), ['a', 'b']);
        expect(
          (results.first.output as ToolResultOutputText).text,
          contains('full'),
        );
      });

      test('a new message answers an approval that nobody gave', () async {
        final runs = _Runs();
        setUpChat(
          [
            [_call('a'), _call('b')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() => 'A${runs.add('a')}'),
            'b': _tool(() => runs.add('b'), asks: true),
          },
        );
        await send('go');
        await until(ChatStatus.awaitingApproval);
        await send('next');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'call a',
          'call b',
          'result a: A1',
          'result b: $_unanswered',
          'user: next',
        ]);
        expect(runs.counts, {'a': 1});
      });

      test('a new message keeps a refusal next to an open approval', () async {
        setUpChat(
          [
            [_call('a'), _call('b')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() => 'A', asks: true),
            'b': _tool(() => 'B', asks: true),
          },
        );
        await send('go');
        await until(ChatStatus.awaitingApproval);
        answer('a', approved: false, reason: 'too expensive');
        await send('next');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'call a',
          'call b',
          'result a: The user denied this tool call. Reason: too expensive',
          'result b: $_unanswered',
          'user: next',
        ]);
      });

      test('a stop between approved tools keeps the first result', () async {
        final started = Completer<void>();
        final runs = _Runs();
        setUpChat(
          [
            [_call('x'), _call('a'), _call('b'), _call('c')],
            [mockText('ok')],
          ],
          {
            'x': _tool(() => 'X', asks: true),
            'a': _tool(() => 'A${runs.add('a')}', asks: true),
            'b': _tool(() {
              started.complete();
              return Completer<String>().future;
            }, asks: true),
            'c': _tool(() => 'C'),
          },
        );
        await send('go');
        await until(ChatStatus.awaitingApproval);
        answer('x', approved: false);
        answer('a', approved: true);
        answer('b', approved: true);
        await started.future;
        await chat.stop();
        await send('next');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'call x',
          'call a',
          'call b',
          'call c',
          'result x: The user denied this tool call.',
          'result a: A1',
          'result b: $_interrupted',
          'result c: C',
          'user: next',
        ]);
        expect(runs.counts, {'a': 1});
      });

      test('a call left to the app is in the next request, once', () async {
        setUpChat(
          [
            [mockText('Pick.'), _call('a'), _call('pick')],
            [mockText('ok')],
          ],
          {
            'a': _tool(() => 'A'),
            'pick': tool<Map<String, dynamic>, String>(
              inputSchema: jsonSchema({'type': 'object'}),
            ),
          },
          stopOnToolWithoutExecute: true,
        );
        await send('go');
        await until(ChatStatus.ready);
        expect(model.streamCalls, hasLength(1));
        await send('next');
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'assistant: Pick.',
          'call a',
          'call pick',
          'result a: A',
          'result pick: $_interrupted',
          'user: next',
        ]);
      });

      test('an approval next to a call left to the app can resume', () async {
        setUpChat(
          [
            [_call('pick'), _call('b')],
            [mockText('ok')],
          ],
          {
            'pick': tool<Map<String, dynamic>, String>(
              inputSchema: jsonSchema({'type': 'object'}),
            ),
            'b': _tool(() => 'B', asks: true),
          },
          stopOnToolWithoutExecute: true,
        );
        await send('go');
        await until(ChatStatus.awaitingApproval);
        answer('b', approved: true);
        await until(ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'call pick',
          'call b',
          'result pick: $_interrupted',
          'result b: B',
        ]);
      });

      test('callbacks of the app fire once for each tool', () async {
        final fired = <String>[];
        model = MockLanguageModelV4(
          responses: [
            [_call('a'), _call('b')],
            [mockText('ok')],
          ],
        );
        agent = _ObservedAgent(
          fired,
          model: model,
          tools: {'a': _tool(() => 'A'), 'b': _tool(() => 'B', asks: true)},
        );
        chat = start(agent);
        addTearDown(chat.dispose);
        await send('go');
        await until(ChatStatus.awaitingApproval);
        answer('b', approved: true);
        await until(ChatStatus.ready);
        expect(fired, ['start a', 'end a', 'start b', 'end b']);
      });
    });
  }

  group('ChatController:', () {
    test('text that a kept step has is not sent again', () async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = _TalkingModel();
      final agent = ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {'a': _tool(() => 'A')},
      );
      await chat.sendMessage(agent: agent, text: 'go');
      await pumpUntil(() => chat.streamingContent == 'Booking. Nearly');
      await chat.stop();
      expect(chat.messages.last.text, 'Booking. Nearly');
      await chat.sendMessage(agent: agent, text: 'next');
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'assistant: Booking. ',
        'call a',
        'result a: A',
        'assistant: Nearly',
        'user: next',
      ]);
    });

    test('text after an approval is sent whole when it starts like the step '
        'before', () async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = _TalkingModel(first: 'OK.', second: 'OK. Paid');
      final agent = ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {'a': _tool(() => 'A', asks: true)},
      );
      await chat.sendMessage(agent: agent, text: 'go');
      await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(
        approvalId: chat.pendingApprovalRequests.single.approvalId,
        approved: true,
      );
      await pumpUntil(() => chat.streamingContent == 'OK. Paid');
      await chat.stop();
      await chat.sendMessage(agent: agent, text: 'next');
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'assistant: OK.',
        'call a',
        'result a: A',
        'assistant: OK. Paid',
        'user: next',
      ]);
    });

    test('text after a reload is sent whole when it starts like the step '
        'before', () async {
      final started = Completer<void>();
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = _TalkingModel(first: 'OK.', second: 'OK. Paid');
      final agent = ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {
          'a': _tool(() {
            started.complete();
            return Completer<String>().future;
          }),
        },
      );
      await chat.sendMessage(agent: agent, text: 'go');
      await started.future;
      await chat.stop();
      unawaited(chat.reload());
      await pumpUntil(() => chat.streamingContent == 'OK. Paid');
      await chat.stop();
      await chat.sendMessage(agent: agent, text: 'next');
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'assistant: OK.',
        'call a',
        'result a: $_interrupted',
        'assistant: OK. Paid',
        'user: next',
      ]);
    });

    test('a reload asks again when no tool of the step ran', () async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = MockLanguageModelV4(
        responses: [
          [_call('a')],
          [mockText('ok')],
        ],
      );
      final agent = ToolLoopAgent(
        model: model,
        maxSteps: 5,
        tools: {'a': _tool(() => 'A', asks: true)},
      );
      await chat.sendMessage(agent: agent, text: 'go');
      await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
      await chat.reload();
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(_parts(model.streamCalls.last), ['user: go']);
    });

    test(
      'an edit that keeps the text of a stopped answer sends it once',
      () async {
        final started = Completer<void>();
        final chat = ChatController();
        addTearDown(chat.dispose);
        final model = MockLanguageModelV4(
          responses: [
            [mockText('Booking.'), _call('a')],
            [mockText('ok')],
          ],
        );
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'a': _tool(() {
              started.complete();
              return Completer<String>().future;
            }),
          },
        );
        unawaited(chat.sendMessage(agent: agent, text: 'go'));
        await started.future;
        await chat.stop();

        // The app stores its own data in the message and adds a note.
        ModelMessage edited(String text) => ModelMessage.parts(
          role: ModelMessageRole.assistant,
          parts: [
            LanguageModelV4TextPart(
              text: text,
              providerOptions: const {
                'app': {'pinned': true},
              },
            ),
          ],
        );
        final id = chat.chatMessages.last.id;
        expect(chat.updateMessage(id, edited('Booking.')), isTrue);
        expect(chat.updateMessage(id, edited('Booking. (stopped)')), isTrue);
        await chat.sendMessage(agent: agent, text: 'next');
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(_parts(model.streamCalls.last), [
          'user: go',
          'assistant: Booking.',
          'call a',
          'result a: $_interrupted',
          'assistant:  (stopped)',
          'user: next',
        ]);
      },
    );

    test('the app can append the result of a call left to it', () async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = MockLanguageModelV4(
        responses: [
          [_call('pick')],
          [mockText('Red it is.')],
        ],
      );
      final agent = ToolLoopAgent(
        model: model,
        stopOnToolWithoutExecute: true,
        tools: {
          'pick': tool<Map<String, dynamic>, String>(
            inputSchema: jsonSchema({'type': 'object'}),
          ),
        },
      );
      await chat.sendMessage(agent: agent, text: 'go');
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(chat.lastToolCalls.single.toolCallId, 'pick');
      expect(chat.lastToolResults, isEmpty);
      chat.append(
        const ModelMessage.parts(
          role: ModelMessageRole.tool,
          parts: [
            LanguageModelV4ToolResultPart(
              toolCallId: 'pick',
              toolName: 'pick',
              output: ToolResultOutputText('red'),
            ),
          ],
        ),
      );
      await chat.reload();
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'call pick',
        'result pick: red',
      ]);
      expect(chat.messages.last.text, 'Red it is.');
    });

    test('a result that the app appends late answers its call', () async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final model = MockLanguageModelV4(
        responses: [
          [_call('pick')],
          [mockText('ok')],
        ],
      );
      final agent = ToolLoopAgent(
        model: model,
        stopOnToolWithoutExecute: true,
        tools: {
          'pick': tool<Map<String, dynamic>, String>(
            inputSchema: jsonSchema({'type': 'object'}),
          ),
        },
      );
      Future<void> send(String text) async {
        await chat.sendMessage(agent: agent, text: text);
        await pumpUntil(() => chat.status == ChatStatus.ready);
      }

      await send('go');
      await send('next');
      chat.append(
        const ModelMessage.parts(
          role: ModelMessageRole.tool,
          parts: [
            LanguageModelV4ToolResultPart(
              toolCallId: 'pick',
              toolName: 'pick',
              output: ToolResultOutputText('red'),
            ),
          ],
        ),
      );
      await send('last');
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'call pick',
        'result pick: red',
        'user: next',
        'assistant: ok',
        'user: last',
      ]);
    });
  });

  group('LocalConversationBackend:', () {
    Conversation stored(
      List<ConversationPart> parts, {
      ConversationMessageStatus status = ConversationMessageStatus.interrupted,
    }) => Conversation(
      id: 'chat',
      messages: [
        ConversationMessage(
          id: 'm1',
          role: ConversationRole.user,
          parts: [TextPart(id: 'p1', text: 'go')],
        ),
        ConversationMessage(
          id: 'm2',
          role: ConversationRole.assistant,
          status: status,
          parts: parts,
        ),
      ],
    );
    ToolCallPart storedCall(String id) =>
        ToolCallPart(id: 'tool-$id', callId: id, name: id, arguments: const {});
    ApprovalPart waiting(String id) => ApprovalPart(
      id: 'approval-$id',
      approvalId: 'approval_$id',
      callId: id,
      toolName: id,
      argumentsFingerprint: '{}',
      policyVersion: 'default',
      status: ApprovalStatus.pending,
    );

    (LocalConversationBackend, MockLanguageModelV4) backendWith(
      Conversation initial,
    ) {
      final model = MockLanguageModelV4(response: [mockText('ok')]);
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          tools: {'a': _tool(() => 'A', asks: true)},
        ),
        initial: initial,
      );
      addTearDown(backend.dispose);
      return (backend, model);
    }

    test('a stored call without a result gets one in the request', () async {
      final (backend, model) = backendWith(
        Conversation(id: 'chat', messages: const []),
      );
      final snapshot = stored([storedCall('a'), waiting('b'), storedCall('b')]);
      await backend.restore(ConversationCodec.encode(snapshot));
      await backend.send('next');
      expect(_parts(model.streamCalls.single), [
        'user: go',
        'call a',
        'call b',
        'result a: $_interrupted',
        'result b: $_unanswered',
        'user: next',
      ]);
      // The stored conversation gets no result that no tool gave.
      expect(
        backend.conversation.messages.expand((m) => m.parts),
        isNot(contains(isA<ToolResultPart>())),
      );
    });

    test('a restored approval is answered by a new message', () async {
      final (backend, model) = backendWith(
        Conversation(id: 'chat', messages: const []),
      );
      await backend.restore(
        ConversationCodec.encode(
          stored([
            storedCall('a'),
            waiting('a'),
          ], status: ConversationMessageStatus.pendingApproval),
        ),
      );
      await backend.send('next');
      expect(_parts(model.streamCalls.single), [
        'user: go',
        'call a',
        'result a: $_unanswered',
        'user: next',
      ]);
    });

    test('a result that was stored twice is sent once', () async {
      ToolResultPart result(String id, String kind) => ToolResultPart(
        id: id,
        callId: 'a',
        toolName: 'a',
        output: 'full',
        isError: true,
        outputKind: kind,
      );
      final (backend, model) = backendWith(
        stored([
          storedCall('a'),
          result('r1', 'text'),
          result('r2', 'error_text'),
          TextPart(id: 't', text: 'sorry'),
        ], status: ConversationMessageStatus.complete),
      );
      await backend.send('next');
      expect(_parts(model.streamCalls.single), [
        'user: go',
        'call a',
        'result a: full',
        'assistant: sorry',
        'user: next',
      ]);
    });

    test('a result in a separate tool message answers its call', () async {
      final base = stored([storedCall('a')]);
      final (backend, model) = backendWith(
        Conversation(
          id: 'chat',
          messages: [
            ...base.messages,
            ConversationMessage(
              id: 'm3',
              role: ConversationRole.tool,
              parts: [
                ToolResultPart(
                  id: 'r1',
                  callId: 'a',
                  toolName: 'a',
                  output: 'A',
                  outputKind: 'text',
                ),
              ],
            ),
          ],
        ),
      );
      await backend.send('next');
      expect(_parts(model.streamCalls.single), [
        'user: go',
        'call a',
        'result a: A',
        'user: next',
      ]);
    });

    test('an edit of a stopped message survives the next message', () async {
      final started = Completer<void>();
      final model = MockLanguageModelV4(
        responses: [
          [mockText('Booking.'), _call('a')],
          [mockText('ok')],
        ],
      );
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'a': _tool(() {
              started.complete();
              return Completer<String>().future;
            }),
          },
        ),
        initial: Conversation(id: 'chat', messages: const []),
      );
      final chat = ConversationChatController(ConversationController(backend));
      addTearDown(chat.dispose);
      unawaited(chat.sendText('go'));
      await started.future;
      await chat.stop();
      chat.updateMessage(
        chat.chatMessages.last.id,
        const ModelMessage(
          role: ModelMessageRole.assistant,
          content: 'Edited.',
        ),
      );
      await chat.sendText('next');
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'assistant: Edited.',
        'call a',
        'result a: $_interrupted',
        'user: next',
      ]);
    });

    test(
      'a stored refusal with a reason that is no text gets a result',
      () async {
        final (backend, model) = backendWith(
          Conversation(id: 'chat', messages: const []),
        );
        final refused = ApprovalPart(
          id: 'approval-a',
          approvalId: 'approval_a',
          callId: 'a',
          toolName: 'a',
          status: ApprovalStatus.rejected,
          extra: const {
            'reason': {'code': 7},
          },
        );
        await backend.restore(
          ConversationCodec.encode(stored([storedCall('a'), refused])),
        );
        await backend.send('next');
        expect(_parts(model.streamCalls.single), [
          'user: go',
          'call a',
          'result a: The user denied this tool call.',
          'user: next',
        ]);
      },
    );

    test('data that an edit adds to a stopped message survives', () async {
      final started = Completer<void>();
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: MockLanguageModelV4(
            responses: [
              [_call('a')],
              [mockText('ok')],
            ],
          ),
          maxSteps: 5,
          tools: {
            'a': _tool(() {
              started.complete();
              return Completer<String>().future;
            }),
          },
        ),
        initial: Conversation(id: 'chat', messages: const []),
      );
      addTearDown(backend.dispose);
      unawaited(backend.send('go'));
      await started.future;
      await backend.interrupt();
      final stopped = backend.conversation.messages.last;
      await backend.updateMessage(
        ConversationMessage(
          id: stopped.id,
          role: stopped.role,
          status: stopped.status,
          parts: stopped.parts,
          metadata: const {'pinned': true},
          extra: const {'app': 1},
        ),
      );
      await backend.send('next');
      final kept = backend.conversation.messages.firstWhere(
        (message) => message.id == stopped.id,
      );
      expect(kept.metadata, {'pinned': true});
      expect(kept.extra, {'app': 1});
    });

    test('a turn that cannot be stored stops before its tool runs', () async {
      // A conversation takes each call id once. This provider uses the same id
      // in each turn.
      LanguageModelV4ToolCallPart pay() => const LanguageModelV4ToolCallPart(
        toolCallId: 'call-0',
        toolName: 'a',
        input: {},
      );
      var payments = 0;
      final model = MockLanguageModelV4(
        responses: [
          [pay()],
          [mockText('paid')],
          [pay()],
          [mockText('paid again')],
        ],
      );
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {'a': _tool(() => ++payments)},
        ),
        initial: Conversation(id: 'chat', messages: const []),
      );
      addTearDown(backend.dispose);
      await backend.send('go');
      await backend.send('again');
      await pumpUntil(() => false, tries: 10);
      expect(payments, 1);
      expect(model.streamCalls, hasLength(3));
      final failed = backend.conversation.messages.last;
      expect(failed.status, ConversationMessageStatus.failed);
      expect(failed.parts, isEmpty);
    });

    test('a value that a tool reports early makes way for the last', () async {
      final model = MockLanguageModelV4(
        responses: [
          [_call('a')],
          [mockText('ok')],
        ],
      );
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'a': _tool(() => Stream.fromIterable(['10%', '50%', 'A'])),
          },
        ),
        initial: Conversation(id: 'chat', messages: const []),
      );
      addTearDown(backend.dispose);
      await backend.send('go');
      final results = backend.conversation.messages.last.parts
          .whereType<ToolResultPart>();
      expect(results.map((r) => (r.output, r.preliminary)), [('A', false)]);
      await backend.send('next');
      expect(_parts(model.streamCalls.last), [
        'user: go',
        'call a',
        'result a: A',
        'assistant: ok',
        'user: next',
      ]);
    });
  });
}

/// Says [first] and calls `a`, then stays silent after [second].
class _TalkingModel extends MockLanguageModelV4 {
  _TalkingModel({String first = 'Booking. ', this.second = 'Nearly'})
    : super(
        responses: [
          [mockText(first), _call('a')],
          [mockText('ok')],
        ],
      );

  final String second;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final result = await super.doStream(options);
    if (streamCalls.length != 2) return result;
    return LanguageModelV4StreamResult(
      stream: () async* {
        yield const StreamPartTextStart(id: 't');
        yield StreamPartTextDelta(id: 't', delta: second);
        await options.abortSignal!.onCancelled;
      }(),
    );
  }
}

/// An agent of an app that listens to its tools itself.
class _ObservedAgent extends ToolLoopAgent {
  _ObservedAgent(this.fired, {required super.model, required super.tools})
    : super(maxSteps: 5);

  final List<String> fired;

  GenerateTextExperimentalOnToolCallStart _started(
    GenerateTextExperimentalOnToolCallStart? next,
  ) => (event) {
    fired.add('start ${event.toolCall.toolCallId}');
    next?.call(event);
  };

  GenerateTextExperimentalOnToolCallFinish _ended(
    GenerateTextExperimentalOnToolCallFinish? next,
  ) => (event) {
    fired.add('end ${event.toolCall.toolCallId}');
    next?.call(event);
  };

  @override
  Future<StreamTextResult> stream({
    String? prompt,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    bool allowSystemInMessages = false,
    GenerateTextExperimentalOnStart? onStart,
    GenerateTextExperimentalOnStepStart? onStepStart,
    GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
    GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
    StreamTextOnEnd? onEnd,
    StreamTextOnStepEnd? onStepEnd,
    GenerateTextPrepareStep? prepareStep,
    StreamTextOnChunk? onChunk,
    BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
  }) => super.stream(
    messages: messages,
    abortSignal: abortSignal,
    onStepStart: onStepStart,
    onToolExecutionStart: _started(onToolExecutionStart),
    onToolExecutionEnd: _ended(onToolExecutionEnd),
  );

  @override
  Future<StreamTextResult> resume({
    required ToolApprovalReplay replay,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    bool allowSystemInMessages = false,
    GenerateTextExperimentalOnStart? onStart,
    GenerateTextExperimentalOnStepStart? onStepStart,
    GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
    GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
    StreamTextOnEnd? onEnd,
    StreamTextOnStepEnd? onStepEnd,
    GenerateTextPrepareStep? prepareStep,
    BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
  }) => super.resume(
    replay: replay,
    messages: messages,
    toolApprovalResponses: toolApprovalResponses,
    abortSignal: abortSignal,
    onStepStart: onStepStart,
    onToolExecutionStart: _started(onToolExecutionStart),
    onToolExecutionEnd: _ended(onToolExecutionEnd),
  );
}
