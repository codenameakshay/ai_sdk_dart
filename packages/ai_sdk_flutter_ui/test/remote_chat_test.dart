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

  void fail(Object error) => _response.completeError(error);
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

  List<String> texts() => [for (final m in chat.messages) m.text];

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

    test('of an earlier turn is no longer offered', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      unawaited(chat.sendText('Never mind'));
      await request(1);
      expect(chat.pendingApprovalRequests, isEmpty);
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
  });

  group("the user's message", () {
    test('shows before the server answers', () async {
      open();
      final snapshots = <int>[];
      backend.changes.listen((value) => snapshots.add(value.messages.length));
      unawaited(chat.sendText('Hello'));
      final sent = await request(1);
      expect(texts(), ['Hello']);
      expect(chat.status, ChatStatus.submitted);
      expect(snapshots, [1]);

      sent.finish(_answer('a', 'Hi.'));
      await until(ChatStatus.ready);
      expect(texts(), ['Hello', 'Hi.']);
    });

    test('stays when the request fails, also after the next one', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).fail(http.ClientException('offline'));
      await until(ChatStatus.error);
      expect(texts(), ['Hello']);

      unawaited(chat.sendText('Anyone?'));
      final second = await request(2);
      expect(texts(), ['Hello', 'Anyone?']);
      expect(second.messages, ['user: Hello', 'user: Anyone?']);
      second.finish(_answer('a', 'Yes.'));
      await until(ChatStatus.ready);
      expect(texts(), ['Hello', 'Anyone?', 'Yes.']);
    });

    test('stays after a stop before the server answers', () async {
      open();
      unawaited(chat.sendText('Hello'));
      await request(1);
      await chat.stop();
      expect(chat.status, ChatStatus.ready);
      expect(texts(), ['Hello']);
    });
  });
}
