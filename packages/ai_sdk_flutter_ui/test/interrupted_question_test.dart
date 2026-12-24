import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// A chat whose first question asks to book the [seats], and then answers.
abstract class _Bench {
  _Bench(this.seats);

  final List<String> seats;

  /// The seats that were booked, in order.
  final booked = <String>[];

  /// Holds a booking open while it is set.
  Completer<void>? hold;

  ConversationBackend open(Conversation initial);
}

class _Local extends _Bench {
  _Local(super.seats);

  late final model = MockLanguageModelV4(
    responses: [
      [
        for (final seat in seats)
          mockToolCall(
            toolName: 'book',
            toolCallId: 'c-$seat',
            input: {'seat': seat},
          ),
      ],
      [mockText('Done.')],
    ],
  );

  @override
  ConversationBackend open(Conversation initial) => LocalConversationBackend(
    agent: ToolLoopAgent(
      model: model,
      maxSteps: 3,
      tools: {
        'book': tool<Map<String, dynamic>, String>(
          inputSchema: jsonSchema({'type': 'object'}),
          approvalPolicy: ToolApprovalPolicy.always,
          execute: (input, _) async {
            booked.add('${input['seat']}');
            await hold?.future;
            return 'ok';
          },
        ),
      },
    ),
    initial: initial,
  );
}

/// The same chat with a server that books each approval that it gets once.
class _Remote extends _Bench {
  _Remote(super.seats);

  @override
  ConversationBackend open(Conversation initial) => RemoteConversationBackend(
    transport: RemoteConversationTransport(
      endpoint: Uri.parse('https://chat.test'),
      client: MockClient((request) async {
        final messages = (jsonDecode(request.body) as Map)['messages'] as List;
        final last = messages.last as Map;
        final frames = <Map<String, Object?>>[
          {'type': 'start', 'messageId': 'a1'},
        ];
        if (last['role'] == 'user') {
          frames[0]['messageId'] = 'a${messages.length}';
          if (messages.length == 1) {
            for (final seat in seats) {
              frames.addAll([
                {
                  'type': 'tool-input-available',
                  'toolCallId': 'c-$seat',
                  'toolName': 'book',
                  'input': {'seat': seat},
                },
                {
                  'type': 'tool-approval-request',
                  'approvalId': 'ok-$seat',
                  'toolCallId': 'c-$seat',
                },
              ]);
            }
          }
        } else {
          for (final part in (last['parts'] as List).cast<Map>()) {
            if ((part['approval'] as Map)['approved'] == true) {
              booked.add('${(part['input'] as Map)['seat']}');
            }
            frames.add({
              'type': 'tool-output-available',
              'toolCallId': part['toolCallId'],
              'output': 'ok',
            });
          }
          await hold?.future;
        }
        if (last['role'] != 'user' || messages.length > 1) {
          frames.addAll([
            {'type': 'text-start', 'id': 't'},
            {'type': 'text-delta', 'id': 't', 'delta': 'Done.'},
            {'type': 'text-end', 'id': 't'},
          ]);
        }
        frames.add({'type': 'finish'});
        return http.Response(
          '${frames.map((frame) => 'data: ${jsonEncode(frame)}\n\n').join()}'
          'data: [DONE]\n\n',
          200,
          headers: {
            'content-type': 'text/event-stream',
            'x-vercel-ai-ui-message-stream': 'v1',
          },
        );
      }),
    ),
    initial: initial,
  );
}

void main() {
  final empty = Conversation(id: 'chat', messages: const []);

  for (final (kind, make) in <(String, _Bench Function(List<String> seats))>[
    ('a local chat', _Local.new),
    ('a chat with a server', _Remote.new),
  ]) {
    group('in $kind,', () {
      late _Bench bench;
      late ConversationChatController chat;
      late List<ConversationMessageStatus> statuses;
      late List<ConversationMessageStatus?> lasts;

      ConversationChatController show(Conversation conversation) {
        final controller = ConversationController(bench.open(conversation));
        statuses = [];
        lasts = [];
        controller.changes.listen((_) {
          final messages = controller.conversation.messages;
          statuses.addAll([for (final message in messages) message.status]);
          lasts.add(messages.lastOrNull?.status);
        });
        final shown = ConversationChatController(controller);
        addTearDown(shown.dispose);
        return shown;
      }

      Future<void> until(ChatStatus status) async {
        await pumpUntil(() => chat.status == status);
        expect(chat.status, status);
      }

      Future<void> ask(List<String> seats) async {
        bench = make(seats);
        chat = show(empty);
        unawaited(chat.sendText('Book'));
        await until(ChatStatus.awaitingApproval);
      }

      void answer(String seat, {bool approved = true}) {
        final request = chat.pendingApprovalRequests.singleWhere(
          (request) => request.toolCall.toolCallId == 'c-$seat',
        );
        chat.addToolApprovalResponse(
          approvalId: request.approvalId,
          approved: approved,
        );
      }

      /// The chat as an app that saves it and opens it again has it.
      Future<void> reopen() async {
        final saved = jsonEncode(
          ConversationCodec.encode(chat.conversationController.conversation),
        );
        chat = show(
          ConversationCodec.decode(jsonDecode(saved) as Map<String, dynamic>),
        );
      }

      for (final reopens in [false, true]) {
        final when = reopens ? 'after it was saved' : 'in the same chat';

        test('an interrupted question can be answered $when', () async {
          await ask(['4A']);
          await chat.conversationController.interrupt();
          expect(
            statuses,
            isNot(contains(ConversationMessageStatus.interrupted)),
          );
          if (reopens) await reopen();
          await until(ChatStatus.awaitingApproval);
          answer('4A');
          await until(ChatStatus.ready);
          expect(chat.messages.last.text, 'Done.');
          expect(bench.booked, ['4A']);
        });

        test('an interruption between two answers keeps the first and the '
            'second question $when', () async {
          await ask(['4A', '4B']);
          answer('4A');
          await pumpEventQueue();
          expect(bench.booked, isEmpty);
          await chat.conversationController.interrupt();
          if (reopens) await reopen();
          await until(ChatStatus.awaitingApproval);
          expect(
            chat.pendingApprovalRequests.single.toolCall.toolCallId,
            'c-4B',
          );
          answer('4B');
          await until(ChatStatus.ready);
          expect(bench.booked, ['4A', '4B']);
        });

        test('an interruption while the approved tool runs does not run it '
            'again $when', () async {
          await ask(['4A']);
          final approvalId = chat.pendingApprovalRequests.single.approvalId;
          bench.hold = Completer();
          answer('4A');
          await pumpUntil(() => bench.booked.isNotEmpty);
          await chat.conversationController.interrupt();
          expect(
            chat.conversationController.conversation.messages.last.status,
            ConversationMessageStatus.interrupted,
          );
          bench.hold!.complete();
          if (reopens) await reopen();
          await until(ChatStatus.ready);
          expect(chat.pendingApprovalRequests, isEmpty);
          await chat.conversationController.respondToApproval(
            approvalId: approvalId,
            approved: true,
          );
          await pumpEventQueue();
          expect(bench.booked, ['4A']);
        });
      }

      test('a stop leaves an open question open', () async {
        await ask(['4A']);
        await chat.stop();
        expect(chat.status, ChatStatus.awaitingApproval);
        answer('4A');
        await until(ChatStatus.ready);
        expect(bench.booked, ['4A']);
      });

      test('a new message still takes the place of an open question', () async {
        await ask(['4A']);
        final asked = chat.conversationController.conversation.messages.last.id;
        await chat.conversationController.interrupt();
        unawaited(chat.sendText('Never mind'));
        expect(chat.pendingApprovalRequests, isEmpty);
        await until(ChatStatus.ready);
        expect(chat.messages.last.text, 'Done.');
        expect(chat.pendingApprovalRequests, isEmpty);
        if (kind == 'a local chat') {
          expect(
            chat.conversationController.conversation.messages
                .singleWhere((message) => message.id == asked)
                .status,
            ConversationMessageStatus.interrupted,
          );
          // One change says so, as before: the ones after it have the new
          // message.
          expect(
            lasts.where((s) => s == ConversationMessageStatus.interrupted),
            hasLength(1),
          );
        }
        expect(bench.booked, isEmpty);
      });

      test('opening another chat in the same backend does not save the '
          'question as stopped', () async {
        await ask(['4A']);
        statuses.clear();
        await chat.conversationController
            .restore(
              ConversationCodec.encode(
                Conversation(id: 'other', messages: const []),
              ),
            )
            .then((_) {}, onError: (Object _) {});
        await pumpEventQueue();
        expect(
          statuses,
          isNot(contains(ConversationMessageStatus.interrupted)),
        );
      });
    });
  }

  test(
    'a saved denial reason survives restore before the second approval',
    () async {
      final bench = _Local(['4A', '4B']);
      final first = ConversationChatController(
        ConversationController(bench.open(empty)),
      );
      addTearDown(first.dispose);
      unawaited(first.sendText('Book'));
      await pumpUntil(() => first.status == ChatStatus.awaitingApproval);

      final firstRequest = first.pendingApprovalRequests.singleWhere(
        (r) => r.toolCall.toolCallId == 'c-4A',
      );
      first.addToolApprovalResponse(
        approvalId: firstRequest.approvalId,
        approved: false,
        reason: 'Too expensive.',
      );
      await pumpEventQueue();

      final saved = jsonEncode(
        ConversationCodec.encode(first.conversationController.conversation),
      );
      final restored = ConversationChatController(
        ConversationController(
          bench.open(
            ConversationCodec.decode(jsonDecode(saved) as Map<String, dynamic>),
          ),
        ),
      );
      addTearDown(restored.dispose);
      expect(restored.status, ChatStatus.awaitingApproval);
      final secondRequest = restored.pendingApprovalRequests.single;
      expect(secondRequest.toolCall.toolCallId, 'c-4B');
      restored.addToolApprovalResponse(
        approvalId: secondRequest.approvalId,
        approved: true,
      );
      await pumpUntil(() => restored.status == ChatStatus.ready);

      expect(bench.booked, ['4B']);
      final deniedResult = bench.model.streamCalls.last.prompt.messages
          .expand((m) => m.content)
          .whereType<LanguageModelV4ToolResultPart>()
          .singleWhere((r) => r.toolCallId == 'c-4A');
      expect(
        deniedResult.output,
        isA<ToolResultOutputText>().having(
          (o) => o.text,
          'text',
          'Too expensive.',
        ),
      );
    },
  );

  testWidgets('an app with several saved chats keeps the question of the one '
      'that the user leaves', (tester) async {
    final bench = _Local(['4A']);
    await tester.pumpWidget(MaterialApp(home: _ChatsPage(bench)));
    // Cancelling a stream ends on the real event loop, not on the fake one.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> choose(String title) async {
      await tester.tap(find.byTooltip('Open navigation menu'));
      await settle();
      await tester.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text(title)),
      );
      await settle();
    }

    await tester.enterText(find.byType(EditableText), 'Book');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settle();
    expect(find.text('Approve'), findsOneWidget);
    await choose('New chat');
    expect(find.text('Approve'), findsNothing);
    await choose('chat-1');
    await tester.tap(find.text('Approve'));
    await settle();
    expect(find.text('Done.'), findsOneWidget);
    expect(bench.booked, ['4A']);
    await tester.pumpWidget(const SizedBox());
  });
}

/// The page for several chats in the README of this package.
class _ChatsPage extends StatefulWidget {
  const _ChatsPage(this.bench);

  final _Bench bench;

  @override
  State<_ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<_ChatsPage> {
  final _saved = <String, String>{};
  late var _chat = _open('chat-1');

  ConversationController _open(String id) {
    final json = _saved[id];
    final chat = ConversationController(
      widget.bench.open(
        json == null
            ? Conversation(id: id, messages: const [])
            : ConversationCodec.decode(
                jsonDecode(json) as Map<String, dynamic>,
              ),
      ),
    );
    chat.changes.listen((_) {
      _saved[id] = jsonEncode(ConversationCodec.encode(chat.conversation));
    });
    return chat;
  }

  Future<void> _show(String id) async {
    Navigator.pop(context);
    await _chat.interrupt();
    if (mounted) setState(() => _chat = _open(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_chat.conversation.id)),
    drawer: Drawer(
      child: ListView(
        children: [
          for (final id in _saved.keys)
            ListTile(title: Text(id), onTap: () => _show(id)),
          ListTile(
            title: const Text('New chat'),
            onTap: () => _show('chat-${_saved.length + 1}'),
          ),
        ],
      ),
    ),
    body: AiChatScaffold.conversation(
      key: ObjectKey(_chat),
      conversationController: _chat,
    ),
  );
}
