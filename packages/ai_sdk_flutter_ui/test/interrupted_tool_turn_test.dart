import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Books in its first call. The next [cuts] calls send "Boo" and then break
/// off with an error, or stay silent until they are cancelled. Later calls
/// answer.
class _CutModel extends MockLanguageModelV4 {
  _CutModel({required this.fails, this.cuts = 1})
    : super(
        responses: [
          [
            mockReasoning('Let me book.'),
            mockToolCall(toolName: 'book', toolCallId: 'a', input: const {}),
          ],
          [mockText('Booked.')],
        ],
      );

  final bool fails;
  final int cuts;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final result = await super.doStream(options);
    final call = streamCalls.length;
    if (call == 1 || call > 1 + cuts) return result;
    return LanguageModelV4StreamResult(stream: _cut(options));
  }

  Stream<LanguageModelV4StreamPart> _cut(
    LanguageModelV4CallOptions options,
  ) async* {
    yield const StreamPartTextStart(id: 't');
    yield const StreamPartTextDelta(id: 't', delta: 'Boo');
    if (fails) throw StateError('connection lost');
    await options.abortSignal!.onCancelled;
  }

  /// What the last request sent, one entry for each part.
  List<String> get lastRequest => [
    for (final message in streamCalls.last.prompt.messages)
      for (final part in message.content)
        switch (part) {
          LanguageModelV4TextPart(:final text) => '${message.role.name}: $text',
          LanguageModelV4ReasoningPart() => 'reasoning',
          LanguageModelV4ToolCallPart(:final toolCallId) => 'call $toolCallId',
          LanguageModelV4ToolResultPart(:final toolCallId) =>
            'result $toolCallId',
          _ => '${part.runtimeType}',
        },
  ];
}

void main() {
  const ran = ['user: book it', 'reasoning', 'call a', 'result a'];

  for (final policy in [ToolApprovalPolicy.always, ToolApprovalPolicy.never]) {
    group('a tool that ran, with approval policy ${policy.name},', () {
      late int bookings;
      late _CutModel model;
      late ToolLoopAgent agent;

      ToolLoopAgent agentWith(_CutModel cutModel) {
        bookings = 0;
        model = cutModel;
        return agent = ToolLoopAgent(
          model: cutModel,
          maxSteps: 5,
          tools: {
            'book': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: policy,
              execute: (_, _) async => 'booking ${++bookings}',
            ),
          },
        );
      }

      Future<void> approve(ChatController chat) async {
        if (policy == ToolApprovalPolicy.always) {
          await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
          chat.addToolApprovalResponse(
            approvalId: chat.pendingApprovalRequests.single.approvalId,
            approved: true,
          );
        }
      }

      Future<ChatController> cutChat({
        required bool fails,
        int cuts = 1,
      }) async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        agentWith(_CutModel(fails: fails, cuts: cuts));
        await chat.sendMessage(agent: agent, text: 'book it');
        await approve(chat);
        if (fails) {
          await pumpUntil(() => chat.status == ChatStatus.error);
        } else {
          await pumpUntil(() => chat.streamingContent == 'Boo');
          await chat.stop();
        }
        return chat;
      }

      Future<void> finish(ChatController chat, Future<void> request) async {
        await request;
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(bookings, 1);
      }

      test('is in the request after a stop', () async {
        final chat = await cutChat(fails: false);
        expect(chat.messages.map((m) => m.content), ['book it', 'Boo']);
        expect(chat.lastToolCalls.single.toolCallId, 'a');
        expect(chat.lastToolResults.single.toolCallId, 'a');
        await finish(chat, chat.sendMessage(agent: agent, text: 'thanks'));
        expect(model.lastRequest, [...ran, 'assistant: Boo', 'user: thanks']);
      });

      test('is not repeated by a reload after a stop', () async {
        final chat = await cutChat(fails: false);
        await finish(chat, chat.reload());
        expect(model.lastRequest, ran);
        expect(chat.messages.map((m) => m.content), ['book it', 'Booked.']);
      });

      test('is not repeated by reloads after errors', () async {
        final chat = await cutChat(fails: true, cuts: 2);
        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.error);
        await finish(chat, chat.reload());
        expect(model.lastRequest, ran);
        expect(chat.messages.map((m) => m.content), ['book it', 'Booked.']);
      });

      test('is in the request of a message that replaces the answer', () async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        agentWith(_CutModel(fails: false));
        await chat.sendMessage(agent: agent, text: 'book it');
        await approve(chat);
        await pumpUntil(() => chat.streamingContent == 'Boo');
        await finish(chat, chat.sendMessage(agent: agent, text: 'thanks'));
        expect(model.lastRequest, [...ran, 'user: thanks']);
      });

      test('is forgotten by clear', () async {
        final chat = await cutChat(fails: false);
        chat.clear();
        await finish(chat, chat.sendMessage(agent: agent, text: 'hello'));
        expect(model.lastRequest, ['user: hello']);
      });

      for (final fails in [false, true]) {
        test('is in a conversation after ${fails ? 'an error' : 'a stop'}, '
            'with its result', () async {
          final chat = ConversationChatController(
            ConversationController(
              LocalConversationBackend(
                agent: agentWith(_CutModel(fails: fails)),
                initial: Conversation(id: 'chat', messages: const []),
              ),
            ),
          );
          addTearDown(chat.dispose);
          unawaited(chat.sendText('book it'));
          await approve(chat);
          await pumpUntil(() => chat.messages.lastOrNull?.text == 'Boo');
          if (fails) {
            await pumpUntil(() => chat.status == ChatStatus.error);
          } else {
            await chat.stop();
          }
          await finish(chat, chat.sendText('thanks'));
          expect(model.lastRequest.where((part) => part != 'reasoning'), [
            ...ran.where((part) => part != 'reasoning'),
            'assistant: Boo',
            'user: thanks',
          ]);
        });
      }
    });
  }

  group('interrupted tool turn edge cases', () {
    test(
      'stopping while a second approved tool runs keeps the first tool result',
      () async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        final secondStarted = Completer<void>();
        var firstRuns = 0;
        final model = MockLanguageModelV4(
          responses: [
            [mockToolCall(toolName: 'first', toolCallId: 'a', input: const {})],
            [
              mockToolCall(
                toolName: 'second',
                toolCallId: 'b',
                input: const {},
              ),
            ],
            [mockText('Booked.')],
          ],
        );
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'first': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, _) async => 'first ${++firstRuns}',
            ),
            'second': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, options) async {
                if (!secondStarted.isCompleted) secondStarted.complete();
                await options.abortSignal!.onCancelled;
                return 'never';
              },
            ),
          },
        );

        await chat.sendMessage(agent: agent, text: 'book both');
        await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
        chat.addToolApprovalResponse(
          approvalId: chat.pendingApprovalRequests.single.approvalId,
          approved: true,
        );
        await pumpUntil(
          () =>
              chat.status == ChatStatus.awaitingApproval &&
              chat.pendingApprovalRequests.single.toolCall.toolCallId == 'b',
        );
        chat.addToolApprovalResponse(
          approvalId: chat.pendingApprovalRequests.single.approvalId,
          approved: true,
        );
        await secondStarted.future;
        await chat.stop();

        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(firstRuns, 1);
        final parts = [
          for (final m in model.streamCalls.last.prompt.messages)
            for (final p in m.content)
              switch (p) {
                LanguageModelV4ToolCallPart(:final toolCallId) =>
                  'call $toolCallId',
                LanguageModelV4ToolResultPart(:final toolCallId) =>
                  'result $toolCallId',
                _ => null,
              },
        ].whereType<String>().toList();
        expect(parts, ['call a', 'result a', 'call b', 'result b']);
      },
    );

    test(
      'a colliding custom generateId does not duplicate kept tool turns',
      () async {
        final chat = ChatController(generateId: () => 'same');
        addTearDown(chat.dispose);
        final model = _CutModel(fails: false);
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'book': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.never,
              execute: (_, _) async => 'booking 1',
            ),
          },
        );
        await chat.sendMessage(agent: agent, text: 'book it');
        await pumpUntil(() => chat.streamingContent == 'Boo');
        await chat.stop();

        await chat.sendMessage(agent: agent, text: 'thanks');
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(model.lastRequest, [...ran, 'assistant: Boo', 'user: thanks']);
      },
    );

    test(
      'updateMessage keeps tool messages attached to the edited entry',
      () async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        final model = _CutModel(fails: false);
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'book': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.never,
              execute: (_, _) async => 'booking 1',
            ),
          },
        );
        await chat.sendMessage(agent: agent, text: 'book it');
        await pumpUntil(() => chat.streamingContent == 'Boo');
        // Editing the entry while streaming updates the in-flight turn owner.
        expect(
          chat.updateMessage(
            chat.chatMessages.first.id,
            const ModelMessage(role: ModelMessageRole.user, content: 'book 1'),
          ),
          isTrue,
        );
        await chat.stop();

        // Editing it again after stop migrates the kept tool messages too.
        expect(
          chat.updateMessage(
            chat.chatMessages.first.id,
            const ModelMessage(role: ModelMessageRole.user, content: 'book 2'),
          ),
          isTrue,
        );
        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(model.lastRequest, [
          'user: book 2',
          'reasoning',
          'call a',
          'result a',
        ]);
      },
    );

    test(
      'reload keeps tool results even when a host-appended assistant message is popped',
      () async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        final model = _SecondToolErrorModel();
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'book': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.never,
              execute: (_, options) async => 'ran ${options.toolCallId}',
            ),
          },
        );
        await chat.sendMessage(agent: agent, text: 'book it');
        await pumpUntil(() => chat.streamingContent == 'Boo');
        await chat.stop();

        // Host appends an extra assistant message before reload.
        chat.append(
          const ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'host note',
          ),
        );
        // First reload pops 'host note', runs tool 'b', then fails.
        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.error);
        // Second reload pops 'Boo' (to which tool 'b' was attached).
        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(model.lastRequest, [
          'user: book it',
          'call a',
          'result a',
          'call b',
          'result b',
        ]);
      },
    );

    test(
      'stop, reload, stop again keeps lastToolCalls and lastToolResults',
      () async {
        final chat = ChatController();
        addTearDown(chat.dispose);
        final model = _CutModel(fails: false, cuts: 2);
        final agent = ToolLoopAgent(
          model: model,
          maxSteps: 5,
          tools: {
            'book': tool(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.never,
              execute: (_, _) async => 'booking 1',
            ),
          },
        );
        await chat.sendMessage(agent: agent, text: 'book it');
        await pumpUntil(() => chat.streamingContent == 'Boo');
        await chat.stop();
        await chat.reload();
        await pumpUntil(() => chat.streamingContent == 'Boo');
        await chat.stop();

        expect(chat.lastToolCalls.single.toolCallId, 'a');
        expect(chat.lastToolResults.single.toolCallId, 'a');

        await chat.reload();
        await pumpUntil(() => chat.status == ChatStatus.ready);
        expect(model.lastRequest, ran);
      },
    );

    test(
      'LocalConversationBackend publishes approved tool results before the first resumed token',
      () async {
        final secondCallEntered = Completer<void>();
        final releaseSecondCall = Completer<void>();
        final model = _HoldingResumeModel(
          secondCallEntered: secondCallEntered,
          releaseSecondCall: releaseSecondCall,
        );
        final backend = LocalConversationBackend(
          agent: ToolLoopAgent(
            model: model,
            maxSteps: 5,
            tools: {
              'book': tool(
                inputSchema: jsonSchema({'type': 'object'}),
                approvalPolicy: ToolApprovalPolicy.always,
                execute: (_, _) async => 'booking 1',
              ),
            },
          ),
          initial: Conversation(id: 'chat', messages: const []),
        );
        addTearDown(() async {
          if (!releaseSecondCall.isCompleted) releaseSecondCall.complete();
          await backend.dispose();
        });

        unawaited(backend.send('book it'));
        await pumpUntil(
          () =>
              backend.conversation.messages.lastOrNull?.status ==
              ConversationMessageStatus.pendingApproval,
        );
        final approval = backend.conversation.messages.last.parts
            .whereType<ApprovalPart>()
            .single;
        await backend.respondToApproval(
          approvalId: approval.approvalId!,
          approved: true,
        );
        await secondCallEntered.future;

        // Before the model streams any token (and before stop/error), the
        // approved tool result is already in the published conversation.
        final results = backend.conversation.messages.last.parts
            .whereType<ToolResultPart>()
            .toList();
        expect(results.map((r) => r.callId), ['a']);

        releaseSecondCall.complete();
        await pumpUntil(
          () =>
              backend.conversation.messages.last.status ==
              ConversationMessageStatus.complete,
        );
      },
    );
  });
}

class _SecondToolErrorModel extends _CutModel {
  _SecondToolErrorModel() : super(fails: false);

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    streamCalls.add(options);
    final call = streamCalls.length;
    if (call == 1) {
      return LanguageModelV4StreamResult(
        stream: Stream.fromIterable([
          StreamPartToolCall(
            toolCall: mockToolCall(
              toolName: 'book',
              toolCallId: 'a',
              input: const {},
            ),
          ),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.toolCalls,
          ),
        ]),
      );
    }
    if (call == 2) {
      return LanguageModelV4StreamResult(stream: _cut(options));
    }
    if (call == 3) {
      return LanguageModelV4StreamResult(
        stream: Stream.fromIterable([
          StreamPartToolCall(
            toolCall: mockToolCall(
              toolName: 'book',
              toolCallId: 'b',
              input: const {},
            ),
          ),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.toolCalls,
          ),
        ]),
      );
    }
    if (call == 4) {
      return LanguageModelV4StreamResult(
        stream: Stream<LanguageModelV4StreamPart>.error(StateError('boom')),
      );
    }
    return LanguageModelV4StreamResult(
      stream: Stream.fromIterable([
        const StreamPartTextStart(id: 't'),
        const StreamPartTextDelta(id: 't', delta: 'Booked.'),
        const StreamPartTextEnd(id: 't'),
        const StreamPartFinish(finishReason: LanguageModelV4FinishReason.stop),
      ]),
    );
  }
}

class _HoldingResumeModel extends MockLanguageModelV4 {
  _HoldingResumeModel({
    required this.secondCallEntered,
    required this.releaseSecondCall,
  }) : super(
         responses: [
           [mockToolCall(toolName: 'book', toolCallId: 'a', input: const {})],
           [mockText('Booked.')],
         ],
       );

  final Completer<void> secondCallEntered;
  final Completer<void> releaseSecondCall;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    if (streamCalls.length == 1) {
      if (!secondCallEntered.isCompleted) secondCallEntered.complete();
      await releaseSecondCall.future;
    }
    return super.doStream(options);
  }
}
