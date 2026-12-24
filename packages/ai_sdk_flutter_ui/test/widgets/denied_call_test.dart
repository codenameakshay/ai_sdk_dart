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

const _strings = AiSdkUiStrings(
  denied: 'Abgelehnt',
  toolDenied: 'Aufruf abgelehnt',
);

/// Every text of the SDK that must not stand on the card.
final _sdkText = find.textContaining(
  RegExp('execution denied|user denied', caseSensitive: false),
);

final _call = {
  'type': 'tool-input-available',
  'toolCallId': 'c1',
  'toolName': 'book',
  'input': {'guests': 2},
};

/// The start of an answer of `ai_sdk_server` that asks the user.
final _question = [
  {'type': 'start', 'messageId': 'a1'},
  _call,
  {'type': 'tool-approval-request', 'approvalId': 'ok-1', 'toolCallId': 'c1'},
  {'type': 'finish'},
];

/// What the server sends after the user has denied the call: no reason.
const _denied = [
  {'type': 'start', 'messageId': 'a1'},
  {'type': 'tool-output-denied', 'toolCallId': 'c1'},
  {'type': 'finish'},
];

void main() {
  late MockLanguageModelV4 model;
  setUp(() {
    model = MockLanguageModelV4(
      responses: [
        [
          mockToolCall(
            toolName: 'book',
            toolCallId: 'c1',
            input: const {'guests': 2},
          ),
        ],
        [mockText('Fine.')],
      ],
    );
  });

  ToolLoopAgent agent() => ToolLoopAgent(
    model: model,
    maxSteps: 3,
    tools: {
      'book': tool<Map<String, dynamic>, String>(
        inputSchema: jsonSchema({'type': 'object'}),
        approvalPolicy: ToolApprovalPolicy.always,
        execute: (_, _) => fail('A denied call must not run.'),
      ),
    },
  );

  LocalConversationBackend local([List<ConversationMessage>? messages]) =>
      LocalConversationBackend(
        agent: agent(),
        initial: Conversation(id: 'chat', messages: messages ?? const []),
      );

  /// A backend whose server answers with the next of [answers].
  RemoteConversationBackend remote(
    List<List<Map<String, Object?>>> answers, {
    List<Map<String, dynamic>>? requests,
  }) {
    final left = [...answers];
    return RemoteConversationBackend(
      transport: RemoteConversationTransport(
        endpoint: Uri.parse('https://chat.test'),
        client: MockClient((request) async {
          requests?.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            '${left.removeAt(0).map((frame) => 'data: ${jsonEncode(frame)}\n\n').join()}'
            'data: [DONE]\n\n',
            200,
            headers: {
              'content-type': 'text/event-stream',
              'x-vercel-ai-ui-message-stream': 'v1',
            },
          );
        }),
      ),
      initial: Conversation(id: 'chat', messages: const []),
    );
  }

  // Cancelling a stream ends on the real event loop, not on the fake one.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(WidgetTester tester, Widget chat) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiSdkUiStringsScope(
          strings: _strings,
          child: Scaffold(body: chat),
        ),
      ),
    );
    await settle(tester);
  }

  /// Shows [backend], asks, and denies the call for [reason].
  Future<ConversationChatController> deny(
    WidgetTester tester,
    ConversationBackend backend, {
    String? reason,
  }) async {
    final conversation = ConversationController(backend);
    final chat = ConversationChatController(conversation);
    addTearDown(chat.dispose);
    await show(
      tester,
      AiChatScaffold.conversation(
        conversationController: conversation,
        disposeConversationController: false,
      ),
    );
    unawaited(chat.sendText('Book'));
    await settle(tester);
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: false,
      reason: reason,
    );
    await settle(tester);
    expect(chat.error, isNull);
    return chat;
  }

  void expectDenied(WidgetTester tester, {String? reason}) {
    final heading = find.text('Abgelehnt');
    expect(heading, findsOneWidget);
    expect(find.text('Error'), findsNothing);
    expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
    expect(_sdkText, findsNothing);
    final scheme = Theme.of(tester.element(heading)).colorScheme;
    expect(tester.widget<Text>(heading).style!.color, scheme.onSurfaceVariant);
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: find.byType(ToolCallCard),
              matching: find.byIcon(Icons.do_not_disturb_on_outlined),
            ),
          )
          .color,
      scheme.onSurfaceVariant,
    );
    if (reason != null) expect(find.text(reason), findsOneWidget);
  }

  /// The result of the call that the model read last.
  String readByModel() => switch (model.streamCalls.last.prompt.messages
      .expand((message) => message.content)
      .whereType<LanguageModelV4ToolResultPart>()
      .last
      .output) {
    ToolResultOutputText(:final text) => text,
    final other => '$other',
  };

  for (final reason in [null, 'Zu teuer.']) {
    final why = reason == null ? 'without a reason' : 'for a reason';

    testWidgets('a call that the user denied $why is no error in a local '
        'chat', (tester) async {
      await deny(tester, local(), reason: reason);
      expectDenied(tester, reason: reason);
      expect(readByModel(), reason ?? 'Tool execution denied.');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a call that the user denied $why is no error with a '
        'server', (tester) async {
      final requests = <Map<String, dynamic>>[];
      await deny(
        tester,
        remote([_question, _denied], requests: requests),
        reason: reason,
      );
      expectDenied(tester, reason: reason);
      final sent = (requests.last['messages'] as List).last as Map;
      expect(((sent['parts'] as List).single as Map)['approval'], {
        'id': 'ok-1',
        'approved': false,
        'reason': ?reason,
      });
      await tester.pumpWidget(const SizedBox());
    });

    for (final (kind, make) in <(String, ConversationBackend Function())>[
      ('local', () => local()),
      ('remote', () => remote([_question, _denied])),
    ]) {
      testWidgets('a call that the user denied $why is no error in a saved '
          '$kind chat', (tester) async {
        final chat = await deny(tester, make(), reason: reason);
        final saved = ConversationCodec.encode(
          chat.conversationController.conversation,
        );
        final text = jsonEncode(saved);
        await tester.pumpWidget(const SizedBox());

        final later = local();
        await tester.runAsync(
          () => later.restore(jsonDecode(text) as Map<String, dynamic>),
        );
        await show(
          tester,
          AiChatScaffold.conversation(
            conversationController: ConversationController(later),
          ),
        );
        expectDenied(tester, reason: reason);
        // Showing it changes nothing in it.
        expect(jsonEncode(ConversationCodec.encode(later.conversation)), text);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a call that a rule of the server denied $why is no '
        'error', (tester) async {
      final conversation = ConversationController(
        remote([
          [
            {'type': 'start', 'messageId': 'a1'},
            _call,
            {
              'type': 'tool-output-denied',
              'toolCallId': 'c1',
              'reason': ?reason,
            },
            {'type': 'finish'},
          ],
        ]),
      );
      await show(
        tester,
        AiChatScaffold.conversation(conversationController: conversation),
      );
      unawaited(conversation.send('Book'));
      await settle(tester);
      expectDenied(tester, reason: reason);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a call that the user denied $why is no error with a '
        'ChatController', (tester) async {
      final chat = ChatController();
      addTearDown(chat.dispose);
      final used = agent();
      await show(tester, AiChatScaffold(controller: chat, agent: used));
      unawaited(chat.sendMessage(agent: used, text: 'Book'));
      await settle(tester);
      chat.addToolApprovalResponse(
        approvalId: chat.pendingApprovalRequests.single.approvalId,
        approved: false,
        reason: reason,
      );
      await settle(tester);
      expectDenied(tester, reason: reason);
      expect(readByModel(), reason ?? 'Tool execution denied.');
      expect(
        chat.chatMessages.last.toolResults.single.output,
        isA<ToolResultOutputExecutionDenied>().having(
          (output) => output.reason,
          'reason',
          reason ?? '',
        ),
      );
      // This list is older than the card, and apps read its texts.
      expect(chat.lastToolResults.single.output, isA<ToolResultOutputText>());
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a denial $why keeps its look when the answer after it '
        'fails', (tester) async {
      model = _FailsAfterDenial();
      final chat = ChatController();
      addTearDown(chat.dispose);
      final used = agent();
      await show(tester, AiChatScaffold(controller: chat, agent: used));
      unawaited(chat.sendMessage(agent: used, text: 'Book'));
      await settle(tester);
      chat.addToolApprovalResponse(
        approvalId: chat.pendingApprovalRequests.single.approvalId,
        approved: false,
        reason: reason,
      );
      await settle(tester);
      expect(chat.status, ChatStatus.error);
      chat.clearError();
      await settle(tester);
      expectDenied(tester, reason: reason);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a denied call that may have run stays an error', (tester) async {
    const text = 'This approval was already used.';
    await deny(
      tester,
      remote([
        _question,
        [
          {'type': 'start', 'messageId': 'a1'},
          {'type': 'tool-output-error', 'toolCallId': 'c1', 'errorText': text},
          {'type': 'finish'},
        ],
      ]),
    );
    expect(find.text('Error'), findsOneWidget);
    expect(find.text(text), findsOneWidget);
    expect(find.text('Abgelehnt'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an own card gets a denial as one, with the reason of the '
      'user', (tester) async {
    final outputs = <Object>[];
    final conversation = ConversationController(local());
    final chat = ConversationChatController(conversation);
    addTearDown(chat.dispose);
    await show(
      tester,
      ChatMessageList(
        controller: chat,
        toolCallBuilder: (context, call, result) {
          if (result != null) outputs.add(result.output);
          return null;
        },
      ),
    );
    unawaited(chat.sendText('Book'));
    await settle(tester);
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: false,
      reason: 'Zu teuer.',
    );
    await settle(tester);
    expect(
      outputs.last,
      isA<ToolResultOutputExecutionDenied>().having(
        (output) => output.reason,
        'reason',
        'Zu teuer.',
      ),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a screen reader says that a call was denied, in English '
      'without strings of the app', (tester) async {
    final semantics = tester.ensureSemantics();
    const card = ToolCallCard(
      call: LanguageModelV4ToolCallPart(
        toolCallId: 'c1',
        toolName: 'book',
        input: {},
      ),
      result: LanguageModelV4ToolResultPart(
        toolCallId: 'c1',
        toolName: 'book',
        isError: true,
        output: ToolResultOutputExecutionDenied(),
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: card)));
    expect(find.text('Denied'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Tool call denied')), findsOneWidget);
    expect(_sdkText, findsNothing);
    await show(tester, card);
    expect(find.bySemanticsLabel(RegExp('Aufruf abgelehnt')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an ordinary tool error whose text happens to be "Tool '
      'execution denied." stays an error', (tester) async {
    const card = ToolCallCard(
      call: LanguageModelV4ToolCallPart(
        toolCallId: 'c1',
        toolName: 'book',
        input: {},
      ),
      result: LanguageModelV4ToolResultPart(
        toolCallId: 'c1',
        toolName: 'book',
        isError: true,
        output: ToolResultOutputText('Tool execution denied.'),
      ),
    );
    await show(tester, card);
    expect(find.text('Error'), findsOneWidget);
    expect(find.text('Tool execution denied.'), findsOneWidget);
    expect(find.text('Abgelehnt'), findsNothing);

    final ordinaryAgent = ToolLoopAgent(
      model: model,
      maxSteps: 3,
      tools: {
        'book': tool<Map<String, dynamic>, String>(
          inputSchema: jsonSchema({'type': 'object'}),
          execute: (_, _) => throw 'Tool execution denied.',
        ),
      },
    );
    final conversation = ConversationController(
      LocalConversationBackend(
        agent: ordinaryAgent,
        initial: Conversation(id: 'chat', messages: const []),
      ),
    );
    await show(
      tester,
      AiChatScaffold.conversation(conversationController: conversation),
    );
    unawaited(conversation.send('Book'));
    await settle(tester);
    expect(find.text('Error'), findsOneWidget);
    expect(find.text('Tool execution denied.'), findsOneWidget);
    expect(find.text('Abgelehnt'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

/// Asks for a call, and fails when it gets the answer.
class _FailsAfterDenial extends MockLanguageModelV4 {
  _FailsAfterDenial()
    : super(
        response: [
          mockToolCall(
            toolName: 'book',
            toolCallId: 'c1',
            input: const {'guests': 2},
          ),
        ],
      );

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) => options.prompt.messages.last.role == LanguageModelV4Role.tool
      ? throw StateError('offline')
      : super.doStream(options);
}
