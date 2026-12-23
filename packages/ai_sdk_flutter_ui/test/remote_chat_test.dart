import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'helpers.dart';

typedef _Frame = Map<String, Object?>;

List<_Frame> _answer(String id, String text) => [
  {'type': 'start', 'messageId': id},
  {'type': 'text-start', 'id': 't'},
  {'type': 'text-delta', 'id': 't', 'delta': text},
  {'type': 'text-end', 'id': 't'},
  {'type': 'finish'},
];

List<_Frame> _question(String id, String callId) => [
  {'type': 'start', 'messageId': id},
  {
    'type': 'tool-input-available',
    'toolCallId': callId,
    'toolName': 'delete',
    'input': <String, Object?>{},
  },
  {
    'type': 'tool-approval-request',
    'approvalId': 'ok-$callId',
    'toolCallId': callId,
  },
  {'type': 'finish'},
];

/// A chat server under the control of a test. Each request waits in [requests]
/// until the test answers it.
class _Server extends http.BaseClient {
  final requests = <_Request>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final handled = _Request(
      jsonDecode((request as http.Request).body) as Map<String, dynamic>,
    );
    requests.add(handled);
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) => handled._abort()).ignore();
    }
    return handled._response.future;
  }
}

class _Request {
  _Request(this.body);

  final Map<String, dynamic> body;
  final _response = Completer<http.StreamedResponse>();
  final _frames = StreamController<List<int>>();

  /// The role and the texts or the tool states of each message.
  List<String> get messages => [
    for (final message in body['messages'] as List)
      '${message['role']}: ${(message['parts'] as List).map((p) => p['text'] ?? p['state']).join(',')}',
  ];

  void _abort() {
    if (!_response.isCompleted) {
      _response.completeError(http.ClientException('aborted'));
    }
  }

  void start(List<_Frame> frames) {
    if (!_response.isCompleted) {
      _response.complete(
        http.StreamedResponse(
          _frames.stream,
          200,
          headers: {
            'content-type': 'text/event-stream',
            'x-vercel-ai-ui-message-stream': 'v1',
          },
        ),
      );
    }
    for (final frame in frames) {
      _frames.add(utf8.encode('data: ${jsonEncode(frame)}\n\n'));
    }
  }

  void finish([List<_Frame> frames = const []]) {
    start(frames);
    _frames.add(utf8.encode('data: [DONE]\n\n'));
    unawaited(_frames.close());
  }
}

ConversationMessage _user(String id, String text) => ConversationMessage(
  id: id,
  role: ConversationRole.user,
  parts: [TextPart(id: 'part-$id', text: text)],
);

ConversationMessage _waiting(String id, String callId) => ConversationMessage(
  id: id,
  role: ConversationRole.assistant,
  status: ConversationMessageStatus.pendingApproval,
  parts: [
    ToolCallPart(
      id: 'tool-$callId',
      callId: callId,
      name: 'delete',
      arguments: const {},
    ),
    ApprovalPart(
      id: 'approval-$callId',
      callId: callId,
      approvalId: 'ok-$callId',
      status: ApprovalStatus.pending,
    ),
  ],
);

void main() {
  late _Server server;
  late RemoteConversationBackend backend;
  late ConversationChatController chat;

  void open([List<ConversationMessage> messages = const []]) {
    server = _Server();
    backend = RemoteConversationBackend(
      transport: RemoteConversationTransport(
        endpoint: Uri.parse('https://example.com/chat'),
        client: server,
      ),
      initial: Conversation(id: 'chat', messages: messages),
    );
    chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);
  }

  Future<_Request> request(int number) async {
    await pumpUntil(() => server.requests.length >= number);
    expect(server.requests, hasLength(number));
    return server.requests[number - 1];
  }

  Future<void> until(ChatStatus status) async {
    await pumpUntil(() => chat.status == status);
    expect(chat.status, status);
  }

  group('an approval', () {
    test('that waits in the initial conversation can be answered', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      expect(chat.status, ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final resumed = await request(1);
      expect(resumed.messages, [
        'user: Delete it',
        'assistant: approval-responded',
      ]);
      resumed.finish(_answer('a', 'Deleted.'));
      await until(ChatStatus.ready);
    });

    for (final (name, end) in <(String, Future<void> Function(_Request)?)>[
      ('while the new message waits for its answer', null),
      ('after a stop before the answer', (_) => chat.stop()),
    ]) {
      test('of an earlier turn is not offered $name', () async {
        open([_user('u', 'Delete it'), _waiting('a', 'c')]);
        unawaited(chat.sendText('Never mind'));
        final sent = await request(1);
        await end?.call(sent);
        expect(chat.pendingApprovalRequests, isEmpty);
        expect(
          chat.status,
          end == null ? ChatStatus.submitted : ChatStatus.ready,
        );
        expect(chat.error, isNull);
      });
    }

    test('of an earlier turn is gone when the listeners hear of the new '
        'message', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      final offered = <int>[];
      chat.addListener(() => offered.add(chat.pendingApprovalRequests.length));
      unawaited(chat.sendText('Never mind'));
      await request(1);
      expect(offered, isNotEmpty);
      expect(offered, everyElement(0));
    });

    test('of a restored conversation is offered while the request of the '
        'message before stays open', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      final stored = ConversationCodec.encode(backend.conversation);
      unawaited(chat.sendText('Never mind'));
      (await request(1)).start(const []);
      await chat.conversationController.restore(stored);
      await until(ChatStatus.awaitingApproval);
      expect(chat.pendingApprovalRequests, hasLength(1));
    });

    test('of an earlier turn does not block a later one', () async {
      open([
        _user('u', 'Delete it'),
        _waiting('a', 'old'),
        _user('u2', 'Delete the other one'),
        _waiting('a2', 'new'),
      ]);
      chat.addToolApprovalResponse(approvalId: 'ok-new', approved: true);
      (await request(1)).finish(_answer('a2', 'Deleted.'));
      await until(ChatStatus.ready);
    });

    test('that nobody asked for becomes the error of the chat', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'unknown', approved: true);
      await until(ChatStatus.error);
      expect(chat.error, isA<StateError>());
      expect(server.requests, isEmpty);

      chat.clearError();
      expect(chat.status, ChatStatus.awaitingApproval);
    });

    test('that is answered twice sends one request and no error', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat
        ..addToolApprovalResponse(approvalId: 'ok-c', approved: true)
        ..addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      (await request(1)).finish(_answer('a', 'Deleted.'));
      await until(ChatStatus.ready);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      await pumpUntil(() => false, tries: 10);
      expect(server.requests, hasLength(1));
      expect(chat.error, isNull);
    });

    test('that is answered while its stream is open is sent once', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      final question = _question('a', 'c');
      asking.start(question.sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      asking.start([
        {
          'type': 'message-metadata',
          'messageMetadata': {'n': 1},
        },
      ]);
      await pumpUntil(() => false, tries: 10);
      expect(chat.pendingApprovalRequests, isEmpty);
      expect(server.requests, hasLength(1));

      asking.finish(question.sublist(3));
      final resumed = await request(2);
      expect(resumed.messages.last, 'assistant: approval-responded');
      resumed.finish(_answer('a', 'Deleted.'));
      await until(ChatStatus.ready);
      expect(server.requests, hasLength(2));
    });

    test('that follows another one can be answered at once too', () async {
      open([_user('u', 'Delete both'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final first = await request(1);
      final question = _question('a', 'd');
      first.start([
        question.first,
        {'type': 'tool-output-available', 'toolCallId': 'c', 'output': 'done'},
        ...question.sublist(1, 3),
      ]);
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-d', approved: false);
      first.finish(question.sublist(3));
      final second = await request(2);
      expect(second.messages.last, contains('approval-responded'));
      second.finish(_answer('a', 'Done.'));
      await until(ChatStatus.ready);
    });

    List<_Frame> twoQuestions() => [
      ..._question('a', 'c').sublist(0, 3),
      ..._question('a', 'd').sublist(1, 3),
    ];

    test(
      'of two keeps both answers that come before the stream ends',
      () async {
        open();
        unawaited(chat.sendText('Delete both'));
        final asking = await request(1);
        asking.start(twoQuestions());
        await pumpUntil(() => chat.pendingApprovalRequests.length == 2);
        chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
        chat.addToolApprovalResponse(approvalId: 'ok-d', approved: false);
        asking.finish([
          {'type': 'finish'},
        ]);
        final resumed = await request(2);
        expect(
          resumed.messages.last,
          'assistant: approval-responded,approval-responded',
        );
        expect(chat.pendingApprovalRequests, isEmpty);
        resumed.finish(_answer('a', 'Done.'));
        await until(ChatStatus.ready);
        expect(server.requests, hasLength(2));
      },
    );

    test('is not given to another call that gets its id', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final other = _question('a', 'd');
      asking.finish([
        other[1],
        {...other[2], 'approvalId': 'ok-c'},
        other[3],
      ]);
      await until(ChatStatus.awaitingApproval);
      await pumpUntil(() => false, tries: 10);
      expect(server.requests, hasLength(1));
      expect(chat.pendingApprovalRequests.single.toolCall.toolCallId, 'd');
    });

    test('that the server settles itself is not sent', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      asking.finish([
        {
          'type': 'tool-approval-response',
          'approvalId': 'ok-c',
          'approved': false,
        },
        {'type': 'tool-output-denied', 'toolCallId': 'c'},
        {'type': 'finish'},
      ]);
      await until(ChatStatus.ready);
      await pumpUntil(() => false, tries: 10);
      expect(server.requests, hasLength(1));
      final approval = backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .single;
      expect(approval.status, ApprovalStatus.rejected);
    });

    test(
      'that is answered after a stop does not wait for the old stream',
      () async {
        open();
        unawaited(chat.sendText('Delete it'));
        // This connection stays open after the stop.
        (await request(1)).start(_question('a', 'c').sublist(0, 3));
        await until(ChatStatus.awaitingApproval);
        await chat.stop();
        chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
        final resumed = await request(2);
        expect(resumed.messages.last, 'assistant: approval-responded');
        resumed.finish(_answer('a', 'Deleted.'));
        await until(ChatStatus.ready);
      },
    );

    test(
      'that is answered before a restore or a new message is not sent',
      () async {
        open();
        unawaited(chat.sendText('Delete it'));
        final asking = await request(1);
        asking.start(_question('a', 'c').sublist(0, 3));
        await until(ChatStatus.awaitingApproval);
        final stored = ConversationCodec.encode(backend.conversation);
        chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
        await chat.conversationController.restore(stored);
        asking.finish(_question('a', 'c').sublist(3));
        await pumpUntil(() => false, tries: 10);
        expect(server.requests, hasLength(1));
        expect(chat.pendingApprovalRequests, hasLength(1));

        chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
        final resumed = await request(2);
        resumed.start(_question('a', 'd').sublist(0, 3));
        await pumpUntil(() => chat.pendingApprovalRequests.isNotEmpty);
        chat.addToolApprovalResponse(approvalId: 'ok-d', approved: true);
        unawaited(chat.sendText('Never mind'));
        final next = await request(3);
        resumed.finish(_question('a', 'd').sublist(3));
        await pumpUntil(() => false, tries: 10);
        expect(server.requests, hasLength(3));
        expect(next.messages.last, 'user: Never mind');
        expect(chat.error, isNull);
      },
    );

    test(
      'that is answered before the backend is disposed is not sent',
      () async {
        open();
        unawaited(chat.sendText('Delete it'));
        final asking = await request(1);
        asking.start(_question('a', 'c').sublist(0, 3));
        await until(ChatStatus.awaitingApproval);
        final answered = backend.respondToApproval(
          approvalId: 'ok-c',
          approved: true,
        );
        await backend.dispose();
        asking.finish(_question('a', 'c').sublist(3));
        await answered;
        await pumpUntil(() => false, tries: 10);
        expect(server.requests, hasLength(1));
      },
    );

    test('that is answered before its stream breaks is still sent', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      asking._frames.addError(http.ClientException('lost'));
      final resumed = await request(2);
      expect(resumed.messages.last, 'assistant: approval-responded');
      resumed.finish(_answer('a', 'Deleted.'));
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.complete,
      );
      expect(server.requests, hasLength(2));
    });

    test('whose answer goes to a new message that breaks leaves that one '
        'failed', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final resumed = await request(1);
      resumed.start(_answer('b', 'Dele').sublist(0, 3));
      await pumpUntil(() => backend.conversation.messages.length == 3);
      resumed._frames.addError(http.ClientException('lost'));
      await until(ChatStatus.error);
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );
      chat.clearError();
      expect(chat.status, ChatStatus.error);
    });

    test('that is answered just before a stop sends nothing', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      await chat.stop();
      await pumpUntil(() => false, tries: 10);
      expect(server.requests, hasLength(1));
      expect(chat.status, ChatStatus.ready);
    });

    test('that is accepted clears an earlier error', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'unknown', approved: true);
      asking._frames.addError(http.ClientException('broken'));
      unawaited(asking._frames.close());
      await until(ChatStatus.error);

      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final resumed = await request(2);
      expect(chat.error, isNull);
      resumed.finish(_answer('a', 'Deleted.'));
      await until(ChatStatus.ready);
      expect(chat.error, isNull);
    });

    test('that is sent although its stream broke ends without error', () async {
      open();
      unawaited(chat.sendText('Delete it'));
      final asking = await request(1);
      asking.start(_question('a', 'c').sublist(0, 3));
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      asking._frames.addError(http.ClientException('broken'));
      unawaited(asking._frames.close());
      (await request(2)).finish(_answer('a', 'Deleted.'));
      await until(ChatStatus.ready);
      expect(chat.error, isNull);
    });
  });
}
