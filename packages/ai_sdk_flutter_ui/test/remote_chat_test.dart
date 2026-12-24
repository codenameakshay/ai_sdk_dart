import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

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

  void refuse(int status, {String? error, Stream<List<int>>? body}) =>
      _response.complete(
        http.StreamedResponse(
          body ??
              (error == null
                  ? const Stream.empty()
                  : Stream.value(utf8.encode(jsonEncode({'error': error})))),
          status,
          headers: {'content-type': 'application/json'},
        ),
      );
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

    for (final (name, fail) in <(String, void Function(_Request))>[
      ('the server is off', (r) => r.fail(http.ClientException('refused'))),
      ('the server refuses it', (r) => r.refuse(503)),
      ('the answer breaks off at once', (r) => r.finish()),
    ]) {
      test(
        'is open again when $name, and a retry sends the same answer',
        () async {
          open([_user('u', 'Delete it'), _waiting('a', 'c')]);
          chat.addToolApprovalResponse(
            approvalId: 'ok-c',
            approved: false,
            reason: 'Not now',
          );
          final first = await request(1);
          expect(chat.pendingApprovalRequests, isEmpty);
          fail(first);
          await until(ChatStatus.error);
          expect(chat.pendingApprovalRequests.single.approvalId, 'ok-c');
          expect(chat.retryInfo.isAvailable, isTrue);
          // An app can save the chat now, and the question is still open in it.
          expect(
            backend.conversation.messages.last.status,
            ConversationMessageStatus.pendingApproval,
          );

          unawaited(chat.reload());
          final second = await request(2);
          expect(second.body, first.body);
          expect(chat.pendingApprovalRequests, isEmpty);
          second.finish(_answer('a', 'Fine.'));
          await until(ChatStatus.ready);
          expect(chat.error, isNull);
          expect(server.requests, hasLength(2));
        },
      );
    }

    test('that got no response can be answered in another way', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      (await request(1)).fail(http.ClientException('refused'));
      await until(ChatStatus.error);
      chat.clearError();
      expect(chat.status, ChatStatus.awaitingApproval);

      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: false);
      final second = await request(2);
      final part =
          ((second.body['messages'] as List).last['parts'] as List).single
              as Map;
      expect(part['approval'], {'id': 'ok-c', 'approved': false});
      second.finish(_answer('a', 'Fine.'));
      await until(ChatStatus.ready);
    });

    test('that got no response is not sent after a new message', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      (await request(1)).fail(http.ClientException('refused'));
      await until(ChatStatus.error);
      unawaited(chat.sendText('Never mind'));
      final second = await request(2);
      expect(second.messages[1], 'assistant: approval-requested');
      second.fail(http.ClientException('refused'));
      await until(ChatStatus.error);
      expect(chat.pendingApprovalRequests, isEmpty);
      unawaited(chat.reload());
      expect((await request(3)).messages, second.messages);
    });

    test('that is lost after the answer began is not asked again', () async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      final resumed = await request(1);
      resumed.start(_answer('a', 'Dele').sublist(0, 1));
      await pumpUntil(() => false, tries: 5);
      resumed._frames.addError(http.ClientException('lost'));
      await until(ChatStatus.error);
      expect(chat.pendingApprovalRequests, isEmpty);
      expect(chat.retryInfo.isAvailable, isFalse);
    });

    testWidgets('that got no response shows its card and a retry button', (
      tester,
    ) async {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiChatScaffold.conversation(
              conversationController: chat.conversationController,
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.tap(find.text('Approve'));
      await settle();
      expect(find.byType(ToolApprovalCard), findsNothing);
      server.requests.single.fail(http.ClientException('refused'));
      await settle();
      expect(find.byType(ToolApprovalCard), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-error-retry')));
      await settle();
      expect(find.byType(ToolApprovalCard), findsNothing);
      server.requests.last.finish(_answer('a', 'Deleted.'));
      await settle();
      expect(find.text('Deleted.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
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

  group('an error', () {
    // Cancelling a stream ends on the real event loop, not on the fake one.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> ask(
      WidgetTester tester,
      void Function(_Request request) answer, {
      AiSdkUiStrings strings = const AiSdkUiStrings(),
    }) async {
      open();
      await tester.pumpWidget(
        MaterialApp(
          home: AiSdkUiStringsScope(
            strings: strings,
            child: Scaffold(
              body: AiChatScaffold.conversation(
                conversationController: chat.conversationController,
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await settle(tester);
      answer(server.requests.last);
      await settle(tester);
    }

    final retry = find.byKey(const ValueKey('chat-error-retry'));

    for (final (name, answer, text, canRetry) in [
      (
        'in the stream shows the text of the server',
        (_Request request) => request.finish([
          {'type': 'start', 'messageId': 'a'},
          {'type': 'error', 'errorText': 'The assistant is busy.'},
          {'type': 'finish'},
        ]),
        'The assistant is busy.',
        true,
      ),
      (
        'of a full quota shows the text of the server',
        (_Request request) => request.refuse(429, error: 'Come back tomorrow.'),
        'Come back tomorrow.',
        true,
      ),
      (
        'of a missing sign-in offers no retry',
        (_Request request) => request.refuse(401, error: 'Sign in first.'),
        'Sign in first.',
        false,
      ),
      (
        'of a missing right offers no retry',
        (_Request request) => request.refuse(403, error: 'No access.'),
        'No access.',
        false,
      ),
      (
        'of a broken server does not show its text',
        (_Request request) => request.refuse(500, error: 'at main.dart:1'),
        'Something went wrong. Please try again.',
        true,
      ),
      (
        'without a text of the server shows a sentence',
        (_Request request) => request.refuse(502),
        'Something went wrong. Please try again.',
        true,
      ),
      (
        'of the connection shows a sentence',
        (_Request request) => request.fail(
          http.ClientException('SocketException: Connection refused'),
        ),
        'No connection to the server. Check your internet connection and try '
            'again.',
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await ask(tester, answer);
        expect(find.text(text), findsOneWidget);
        expect(retry, canRetry ? findsOneWidget : findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('has a sentence that an app can translate', (tester) async {
      await ask(
        tester,
        (request) => request.fail(http.ClientException('refused')),
        strings: const AiSdkUiStrings(connectionFailed: 'Keine Verbindung.'),
      );
      expect(find.text('Keine Verbindung.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('of a broken server keeps its text for the app', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).refuse(500, error: 'at main.dart:1');
      await until(ChatStatus.error);
      expect(
        (chat.error! as RemoteProtocolException).serverText,
        'at main.dart:1',
      );
    });

    test('of the connection stays available to the app', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).fail(http.ClientException('refused'));
      await until(ChatStatus.error);
      expect(chat.error, isA<http.ClientException>());
    });

    testWidgets('does not wait long for a body that never ends', (
      tester,
    ) async {
      final body = StreamController<List<int>>();
      addTearDown(() => unawaited(body.close()));
      await ask(tester, (request) => request.refuse(500, body: body.stream));
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(
        find.text('Something went wrong. Please try again.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    test('of a restored conversation has the text of the server', () {
      open([
        _user('u', 'Hello'),
        ConversationMessage(
          id: 'a',
          role: ConversationRole.assistant,
          status: ConversationMessageStatus.failed,
          parts: const [],
          metadata: const {'error': 'The assistant is busy.'},
        ),
      ]);
      expect(
        chat.error,
        isA<ConversationFailedError>().having(
          (error) => error.serverText,
          'serverText',
          'The assistant is busy.',
        ),
      );
      expect('${chat.error}', 'The assistant is busy.');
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

  group('a retry', () {
    ConversationRetryAvailability availability() => chat.retryInfo.availability;

    test('asks again after a stop, without the partial answer', () async {
      open();
      unawaited(chat.sendText('Hello'));
      final first = await request(1);
      expect(chat.retryInfo.isAvailable, isFalse);
      first.start(_answer('a', 'Hi').sublist(0, 3));
      await until(ChatStatus.streaming);
      expect(chat.retryInfo.isAvailable, isFalse);
      await chat.stop();
      expect(chat.retryInfo.isAvailable, isTrue);

      unawaited(chat.reload());
      final second = await request(2);
      expect(second.messages, ['user: Hello']);
      expect(texts(), ['Hello']);
      expect(chat.status, ChatStatus.submitted);
      second.finish(_answer('b', 'Hi there.'));
      await until(ChatStatus.ready);
      expect(texts(), ['Hello', 'Hi there.']);
      expect(availability(), ConversationRetryAvailability.noFailedTurn);
    });

    test('is offered for a question that was stopped unanswered', () async {
      open();
      unawaited(chat.sendText('Hello'));
      await request(1);
      await chat.stop();
      expect(chat.retryInfo.isAvailable, isTrue);
    });

    test('keeps the error of a server that refuses again', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).refuse(401);
      await until(ChatStatus.error);
      expect(chat.retryInfo.isAvailable, isTrue);

      unawaited(chat.reload());
      final second = await request(2);
      expect(chat.error, isNull);
      second.refuse(401);
      await until(ChatStatus.error);
      expect('${chat.error}', contains('401'));
      await pumpUntil(() => false, tries: 20);
      expect(server.requests, hasLength(2));
      expect(texts(), ['Hello']);
      expect(chat.retryInfo.isAvailable, isTrue);
    });

    test('that is tapped twice sends one request', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).fail(http.ClientException('offline'));
      await until(ChatStatus.error);
      unawaited(chat.reload());
      unawaited(chat.reload());
      final second = await request(2);
      unawaited(chat.reload());
      await pumpUntil(() => false, tries: 10);
      expect(server.requests, hasLength(2));
      expect(chat.error, isNull);
      second.finish(_answer('a', 'Hi.'));
      await until(ChatStatus.ready);
      expect(texts(), ['Hello', 'Hi.']);
    });

    test('is refused for a turn that called a tool', () async {
      open();
      unawaited(chat.sendText('Book it'));
      (await request(1)).start([
        ..._question('a', 'c').sublist(0, 2),
        {'type': 'text-start', 'id': 't'},
      ]);
      await until(ChatStatus.streaming);
      await chat.stop();
      expect(availability(), ConversationRetryAvailability.unsafe);
      await expectLater(
        backend.retryLastTurn(),
        throwsA(isA<RetryUnsafeError>()),
      );
      expect(server.requests, hasLength(1));
    });

    test('is refused while an approval waits, and for a full answer', () {
      open([_user('u', 'Delete it'), _waiting('a', 'c')]);
      expect(availability(), ConversationRetryAvailability.pendingApproval);
      open([
        _user('u', 'Hello'),
        ConversationMessage(
          id: 'a',
          role: ConversationRole.assistant,
          parts: [TextPart(id: 't', text: 'Hi.')],
        ),
      ]);
      expect(availability(), ConversationRetryAvailability.noFailedTurn);
      open();
      expect(availability(), ConversationRetryAvailability.noFailedTurn);
    });

    testWidgets('button sends one request for two taps', (tester) async {
      open();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AiChatScaffold.conversation(
              conversationController: chat.conversationController,
            ),
          ),
        ),
      );
      // Cancelling a stream ends on the real event loop, not on the fake one.
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await settle();
      expect(server.requests, hasLength(1));
      expect(find.text('Hello'), findsOneWidget);
      final retry = find.byKey(const ValueKey('chat-error-retry'));
      expect(retry, findsNothing);
      server.requests.last.refuse(503);
      await settle();
      expect(retry, findsOneWidget);

      await tester.tap(retry);
      await tester.tap(retry, warnIfMissed: false);
      await settle();
      expect(server.requests, hasLength(2));
      expect(retry, findsNothing);

      server.requests.last.refuse(503);
      await settle();
      expect(retry, findsOneWidget);
      expect(server.requests, hasLength(2));
      await tester.tap(retry);
      await settle();
      server.requests.last.finish(_answer('a', 'Hi there.'));
      await settle();
      expect(retry, findsNothing);
      expect(find.textContaining('Hi there.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('an edit', () {
    ConversationMessage thinkingAnswer() => ConversationMessage(
      id: 'a',
      role: ConversationRole.assistant,
      parts: [
        ReasoningPart(
          id: 'r',
          text: 'Hmm.',
          providerOptions: const {
            'anthropic': {'signature': 'thought'},
          },
        ),
        TextPart(
          id: 't',
          text: 'slider = 1',
          providerOptions: const {
            'aiSdkServer': {'signature': 'for slider = 1'},
          },
        ),
        TextPart(
          id: 't2',
          text: 'Unchanged.',
          providerOptions: const {
            'aiSdkServer': {'signature': 'for Unchanged.'},
          },
        ),
      ],
    );

    ModelMessage text(String value) =>
        ModelMessage(role: ModelMessageRole.assistant, content: value);

    test('of an answer is kept and sent without the old signature', () async {
      open([_user('u', 'Hello'), thinkingAnswer()]);
      final answer = thinkingAnswer();
      final slider = answer.parts[1] as TextPart;
      await backend.updateMessage(
        ConversationMessage(
          id: answer.id,
          role: answer.role,
          parts: [...answer.parts]
            ..[1] = TextPart(
              id: slider.id,
              text: 'slider = 2',
              providerOptions: slider.providerOptions,
            ),
        ),
      );

      unawaited(chat.sendText('Next'));
      final sent = await request(1);
      final parts = (sent.body['messages'] as List)[1]['parts'] as List;
      expect(parts, [
        {
          'type': 'reasoning',
          'text': 'Hmm.',
          'providerMetadata': {
            'anthropic': {'signature': 'thought'},
          },
        },
        {'type': 'text', 'text': 'slider = 2'},
        {
          'type': 'text',
          'text': 'Unchanged.',
          'providerMetadata': {
            'aiSdkServer': {'signature': 'for Unchanged.'},
          },
        },
      ]);
    });

    test('of an older answer survives the running stream', () async {
      open([_user('u', 'Hello'), thinkingAnswer()]);
      unawaited(chat.sendText('Next'));
      final sent = await request(1);
      sent.start(_answer('b', 'Hi').sublist(0, 3));
      await until(ChatStatus.streaming);
      expect(chat.updateMessage('a', text('slider = 3')), isTrue);
      expect(chat.error, isNull);
      sent.finish(_answer('b', 'Hi').sublist(3));
      await until(ChatStatus.ready);
      expect(
        backend.conversation.messages[1].parts.whereType<TextPart>().first.text,
        'slider = 3',
      );
    });

    test('of a message that streams or is unknown throws', () async {
      open();
      unawaited(chat.sendText('Hello'));
      (await request(1)).start(_answer('a', 'Hi').sublist(0, 3));
      await until(ChatStatus.streaming);
      final live = backend.conversation.messages.last;
      await expectLater(backend.updateMessage(live), throwsStateError);
      await expectLater(
        backend.updateMessage(_user('unknown', 'x')),
        throwsArgumentError,
      );
      await backend.dispose();
      await expectLater(backend.updateMessage(live), throwsStateError);
      await expectLater(backend.retryLastTurn(), throwsStateError);
    });

    test('keeps an answer to an approval that came after it', () async {
      final waiting = ConversationMessage(
        id: 'a',
        role: ConversationRole.assistant,
        status: ConversationMessageStatus.pendingApproval,
        parts: [..._waiting('a', 'c').parts, ..._waiting('a', 'd').parts],
      );
      open([_user('u', 'Delete both'), waiting]);
      await backend.updateMessage(
        ConversationMessage(
          id: waiting.id,
          role: waiting.role,
          status: waiting.status,
          parts: waiting.parts,
          metadata: const {'open': true},
        ),
      );
      chat.addToolApprovalResponse(approvalId: 'ok-c', approved: true);
      await backend.updateMessage(_user('u', 'Delete both, please'));
      expect(
        backend.conversation.messages.last.parts
            .whereType<ApprovalPart>()
            .first
            .status,
        ApprovalStatus.approved,
      );
      expect(backend.conversation.messages.last.metadata, {'open': true});
    });

    test('does not change a conversation that is restored after it', () async {
      open([_user('u', 'Hello'), thinkingAnswer()]);
      final stored = ConversationCodec.encode(backend.conversation);
      final restoring = chat.conversationController.restore(stored);
      await backend.updateMessage(_user('u', 'Edited'));
      await restoring;
      await pumpUntil(() => texts().first == 'Hello');
      expect(texts().first, 'Hello');
    });
  });
}
