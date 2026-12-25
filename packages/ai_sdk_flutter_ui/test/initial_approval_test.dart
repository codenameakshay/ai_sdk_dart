import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

ConversationMessage _user(String id, String text) => ConversationMessage(
  id: id,
  role: ConversationRole.user,
  parts: [TextPart(id: '$id-text', text: text)],
);

/// An answer that waits until the user allows the call [id]-call.
ConversationMessage _asks(
  String id, {
  String? toolName,
  ConversationMessageStatus status = ConversationMessageStatus.pendingApproval,
  List<ConversationPart> results = const [],
}) => ConversationMessage(
  id: id,
  role: ConversationRole.assistant,
  status: status,
  metadata: {'model': id},
  extra: {'rating': 1},
  parts: [
    ToolCallPart(
      id: '$id-part',
      callId: '$id-call',
      name: 'book',
      arguments: const {'seat': 4},
    ),
    ...results,
    ApprovalPart(
      id: '$id-approval',
      approvalId: '$id-approval',
      callId: '$id-call',
      toolName: toolName ?? 'book',
      argumentsFingerprint: '{"seat":4}',
      policyVersion: 'v1',
      status: ApprovalStatus.pending,
    ),
  ],
);

void main() {
  late MockLanguageModelV4 model;
  late int runs;
  Completer<void>? hold;
  setUp(() {
    hold = null;
    model = MockLanguageModelV4(
      responses: [
        [mockText('done')],
      ],
    );
    runs = 0;
  });

  LocalConversationBackend backendWith(List<ConversationMessage> messages) =>
      LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          maxSteps: 3,
          approvalPolicyRevision: 'v1',
          tools: {
            'book': tool<Map<String, dynamic>, String>(
              inputSchema: jsonSchema({'type': 'object'}),
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, _) async {
                final run = ++runs;
                await hold?.future;
                return 'booked $run';
              },
            ),
          },
        ),
        initial: Conversation(id: 'chat', messages: messages),
      );

  ConversationChatController chatOn(LocalConversationBackend backend) {
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);
    return chat;
  }

  void answer(ChatController chat, {required bool approved}) =>
      chat.addToolApprovalResponse(
        approvalId: chat.pendingApprovalRequests.single.approvalId,
        approved: approved,
      );

  List<Object?> toolResults() => [
    for (final message in model.streamCalls.last.prompt.messages)
      for (final part
          in message.content.whereType<LanguageModelV4ToolResultPart>())
        (part.output as ToolResultOutputText).text,
  ];

  for (final approved in [true, false]) {
    test('an approval in the initial conversation can be '
        '${approved ? 'approved' : 'denied'}', () async {
      final chat = chatOn(backendWith([_user('u1', 'book it'), _asks('a1')]));
      expect(chat.status, ChatStatus.awaitingApproval);
      answer(chat, approved: approved);
      // A second tap changes nothing.
      chat.addToolApprovalResponse(
        approvalId: 'a1-approval',
        approved: approved,
      );
      await pumpUntil(() => chat.status == ChatStatus.ready);

      expect(chat.error, isNull);
      expect(runs, approved ? 1 : 0);
      expect(model.streamCalls, hasLength(1));
      expect(toolResults(), [approved ? 'booked 1' : 'Tool execution denied.']);
      expect(chat.chatMessages.map((message) => message.id), ['u1', 'a1']);
      expect(chat.messages.last.text, contains('done'));
    });
  }

  test('nothing is sent, run or published before the user answers', () async {
    final backend = backendWith([_user('u1', 'book it'), _asks('a1')]);
    final initial = backend.conversation;
    final published = <Conversation>[];
    final subscription = backend.changes.listen(published.add);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(published, isEmpty);
    expect(backend.conversation, same(initial));
    expect(model.streamCalls, isEmpty);
    expect(runs, 0);
    await subscription.cancel();
    await backend.dispose();
  });

  test('a call that changed since the question is asked again', () async {
    final chat = chatOn(
      backendWith([_user('u1', 'book it'), _asks('a1', toolName: 'look')]),
    );
    answer(chat, approved: true);
    await pumpUntil(() => chat.status == ChatStatus.awaitingApproval);
    expect(runs, 0);
    expect(model.streamCalls, isEmpty);
    answer(chat, approved: true);
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(runs, 1);
  });

  test('renewing a later step approval does not reopen an earlier settled '
      'approval in the same turn', () async {
    final backend = backendWith([
      _user('u1', 'book both'),
      ConversationMessage(
        id: 'a1',
        role: ConversationRole.assistant,
        status: ConversationMessageStatus.pendingApproval,
        parts: [
          ToolCallPart(
            id: 'call-1',
            callId: 'c1',
            name: 'book',
            arguments: const {'seat': 1},
          ),
          ApprovalPart(
            id: 'approval-1',
            approvalId: 'approval-1',
            callId: 'c1',
            toolName: 'book',
            argumentsFingerprint: '{"seat":1}',
            policyVersion: 'old-policy',
            status: ApprovalStatus.approved,
          ),
          ToolResultPart(
            id: 'result-1',
            callId: 'c1',
            toolName: 'book',
            output: 'booked 0',
            outputKind: 'text',
          ),
          ToolCallPart(
            id: 'call-2',
            callId: 'c2',
            name: 'book',
            arguments: const {'seat': 2},
          ),
          ApprovalPart(
            id: 'approval-2',
            approvalId: 'approval-2',
            callId: 'c2',
            toolName: 'book',
            argumentsFingerprint: '{"seat":2}',
            policyVersion: 'old-policy',
            status: ApprovalStatus.pending,
          ),
        ],
      ),
    ]);
    final chat = chatOn(backend);
    expect(chat.status, ChatStatus.awaitingApproval);
    expect(chat.pendingApprovalRequests.map((r) => r.approvalId), [
      'approval-2',
    ]);

    answer(chat, approved: true);
    await pumpUntil(
      () =>
          backend.conversation.messages.last.parts
              .whereType<ApprovalPart>()
              .last
              .policyVersion ==
          'v1',
    );
    await pumpEventQueue();
    expect(runs, 0);
    expect(chat.pendingApprovalRequests.map((r) => r.approvalId), [
      'approval-2',
    ]);
    final approvals = backend.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .toList();
    expect(approvals[0].status, ApprovalStatus.approved);
    expect(approvals[1].status, ApprovalStatus.pending);

    answer(chat, approved: true);
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(runs, 1);
  });

  test('a message instead of an answer ends the question', () async {
    final backend = backendWith([_user('u1', 'book it'), _asks('a1')]);
    await backend.send('never mind');
    final messages = backend.conversation.messages;
    expect(messages.map((message) => message.role), [
      ConversationRole.user,
      ConversationRole.assistant,
      ConversationRole.user,
      ConversationRole.assistant,
    ]);
    expect(messages[1].status, ConversationMessageStatus.interrupted);
    expect(runs, 0);
    await backend.dispose();
  });

  for (final stopped in [false, true]) {
    test('a ${stopped ? 'stopped ' : ''}question is gone when the listeners '
        'hear of the message that replaces it', () async {
      final chat = chatOn(backendWith([_user('u1', 'book it'), _asks('a1')]));
      if (stopped) await chat.stop();
      expect(chat.pendingApprovalRequests, hasLength(1));
      final heard = <(int, ChatStatus)>[];
      chat.addListener(
        () => heard.add((chat.pendingApprovalRequests.length, chat.status)),
      );
      await chat.sendText('never mind');
      expect(heard, isNotEmpty);
      expect(heard.map((state) => state.$1), everyElement(0));
      expect(
        heard
            .map((state) => state.$2)
            .takeWhile((status) => status != ChatStatus.streaming),
        everyElement(ChatStatus.submitted),
      );
      await pumpUntil(() => chat.status == ChatStatus.ready);
      expect(chat.pendingApprovalRequests, isEmpty);
      expect(runs, 0);
    });
  }

  test('a question keeps its data and an edit when it is answered or '
      'replaced', () async {
    for (final answers in [true, false]) {
      final backend = backendWith([_user('u1', 'book it'), _asks('a1')]);
      final chat = chatOn(backend);
      expect(
        chat.updateMessage(
          'a1',
          const ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'edited',
          ),
        ),
        isTrue,
      );
      await pumpUntil(() => false, tries: 5);
      if (answers) {
        answer(chat, approved: true);
        await pumpUntil(() => chat.status == ChatStatus.ready);
      } else {
        await chat.sendText('never mind');
      }
      final question = backend.conversation.messages[1];
      expect(question.id, 'a1');
      expect(question.metadata, {'model': 'a1'});
      expect(question.extra, {'rating': 1});
      expect(
        question.parts.whereType<TextPart>().map((part) => part.text),
        contains('edited'),
      );
    }
  });

  test('an answer after a restore does not wait for a tool that still '
      'runs', () async {
    hold = Completer();
    final backend = backendWith([_user('u1', 'book it'), _asks('a1')]);
    await backend.respondToApproval(approvalId: 'a1-approval', approved: true);
    await pumpUntil(() => runs == 1);
    await backend.restore(
      ConversationCodec.encode(
        Conversation(
          id: 'other',
          messages: [_user('u2', 'book it'), _asks('b')],
        ),
      ),
    );
    await backend.respondToApproval(approvalId: 'b-approval', approved: true);
    await pumpUntil(() => runs == 2);
    expect(runs, 2);
    hold!.complete();
    await pumpUntil(
      () =>
          backend.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(backend.conversation.messages.map((message) => message.id), [
      'u2',
      'b',
    ]);
    expect(toolResults(), ['booked 2']);
    await backend.dispose();
  });

  test('a restored conversation gets no message of the one before', () async {
    final backend = backendWith([_user('u1', 'book it'), _asks('a1')]);
    final settled = _asks(
      'b',
      results: [
        ToolResultPart(
          id: 'b-result',
          callId: 'b-call',
          toolName: 'book',
          output: 'booked',
          outputKind: 'text',
        ),
      ],
    );
    await backend.restore(
      ConversationCodec.encode(
        Conversation(id: 'other', messages: [_user('u2', 'hi'), settled]),
      ),
    );
    await backend.send('and now?');
    expect(
      backend.conversation.messages.map((message) => message.id),
      isNot(contains('a1')),
    );
    await backend.dispose();
  });

  test('an answer leaves the stopped question of an older turn as it '
      'is', () async {
    final backend = backendWith([
      _user('u1', 'book it'),
      _asks('a1', status: ConversationMessageStatus.interrupted),
      _user('u2', 'book another one'),
      _asks('a2'),
    ]);
    final chat = chatOn(backend);
    answer(chat, approved: true);
    await pumpUntil(() => chat.status == ChatStatus.ready);
    expect(runs, 1);
    expect(
      backend.conversation.messages[1].status,
      ConversationMessageStatus.interrupted,
    );
  });

  final older = [
    _user('u1', 'book it'),
    _asks('a1'),
    _user('u2', 'hello'),
    ConversationMessage(
      id: 'a2',
      role: ConversationRole.assistant,
      parts: [TextPart(id: 'a2-text', text: 'hi')],
    ),
  ];
  for (final (name, open) in [
    ('the initial conversation', () async => backendWith(older)),
    (
      'a restored conversation',
      () async {
        final backend = backendWith(const []);
        await backend.restore(
          ConversationCodec.encode(Conversation(id: 'chat', messages: older)),
        );
        return backend;
      },
    ),
  ]) {
    test('an unanswered question of an older turn in $name stays where it is '
        'and runs nothing', () async {
      final backend = await open();
      await backend.respondToApproval(
        approvalId: 'a1-approval',
        approved: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 0);
      expect(model.streamCalls, isEmpty);

      await backend.send('and now?');
      expect(backend.conversation.messages.take(4).map((m) => m.id), [
        'u1',
        'a1',
        'u2',
        'a2',
      ]);
      expect(runs, 0);
      await backend.dispose();
    });
  }
}
