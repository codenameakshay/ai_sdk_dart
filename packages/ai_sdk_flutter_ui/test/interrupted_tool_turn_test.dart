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
}
