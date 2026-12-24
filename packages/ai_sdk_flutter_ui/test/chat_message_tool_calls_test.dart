import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Each message as its text, its calls and their results: `text [id=result]`.
List<String> _shown(ChatController chat) => [
  for (final entry in chat.chatMessages)
    [
      entry.message.text,
      for (final call in entry.toolCalls)
        '[${call.toolCallId}=${entry.toolResults.where((r) => r.toolCallId == call.toolCallId).map((r) => switch (r.output) {
          ToolResultOutputText(:final text) => text,
          ToolResultOutputErrorText(:final text) => text,
          ToolResultOutputExecutionDenied() => 'denied',
          final other => '${other.runtimeType}',
        }).join('|')}]',
    ].where((text) => text.isNotEmpty).join(' '),
];

void main() {
  late ChatController chat;
  late Completer<String> slow;

  setUp(() {
    chat = ChatController();
    slow = Completer<String>();
    addTearDown(chat.dispose);
  });

  ToolLoopAgent agentWith(
    List<List<LanguageModelV4ContentPart>> responses, {
    LanguageModelV4? model,
  }) => ToolLoopAgent(
    model: model ?? MockLanguageModelV4(responses: responses),
    stopOnToolWithoutExecute: true,
    maxSteps: 5,
    tools: {
      'weather': tool(
        inputSchema: jsonSchema({'type': 'object'}),
        execute: (_, _) async => 'Sunny',
      ),
      'book': tool(
        inputSchema: jsonSchema({'type': 'object'}),
        approvalPolicy: ToolApprovalPolicy.always,
        execute: (_, _) async => 'Booked',
      ),
      'slow': tool(
        inputSchema: jsonSchema({'type': 'object'}),
        execute: (_, _) => slow.future,
      ),
      'fail': tool<Map<String, dynamic>, String>(
        inputSchema: jsonSchema({'type': 'object'}),
        execute: (_, _) => throw StateError('no luck'),
      ),
      'open': tool<Map<String, dynamic>, String>(
        inputSchema: jsonSchema({'type': 'object'}),
      ),
    },
  );

  LanguageModelV4ContentPart call(String name, String id) =>
      mockToolCall(toolName: name, toolCallId: id, input: const {});

  Future<void> until(ChatStatus status) async {
    await pumpUntil(() => chat.status == status);
    expect(chat.status, status);
  }

  Future<void> send(ToolLoopAgent agent, String text) async {
    await chat.sendMessage(agent: agent, text: text);
    await pumpUntil(() => !chat.isLoading);
  }

  test('each answer keeps the calls of its turn', () async {
    final agent = agentWith([
      [call('weather', 'a')],
      [mockText('Sunny today.')],
      [call('fail', 'b')],
      [mockText('That failed.')],
      [mockText('Welcome.')],
    ]);
    await send(agent, 'Weather?');
    final first = chat.chatMessages.last;
    unawaited(chat.sendMessage(agent: agent, text: 'And then?'));
    // The next run has emptied the lists of the last turn.
    expect(chat.lastToolCalls, isEmpty);
    expect(_shown(chat)[1], 'Sunny today. [a=Sunny]');
    await pumpUntil(() => chat.messages.length == 4);
    await send(agent, 'Thanks');
    expect(_shown(chat), [
      'Weather?',
      'Sunny today. [a=Sunny]',
      'And then?',
      startsWith('That failed. [b='),
      'Thanks',
      'Welcome.',
    ]);
    expect(chat.chatMessages[3].toolResults.single.isError, isTrue);
    expect(() => first.toolCalls.clear(), throwsUnsupportedError);
    // The history for the model stays as it was.
    expect(chat.messages.every((message) => message.parts == null), isTrue);

    final edited = chat.updateMessage(
      first.id,
      const ModelMessage(role: ModelMessageRole.assistant, content: 'Edited'),
    );
    expect(edited, isTrue);
    expect(_shown(chat)[1], 'Edited [a=Sunny]');
  });

  for (final approved in [true, false]) {
    test('an answer after ${approved ? 'an approval' : 'a denial'} has the '
        'calls from before the question too', () async {
      await send(
        agentWith([
          [call('weather', 'a')],
          [mockText('May I book?'), call('book', 'b')],
          [mockText('Done.')],
        ]),
        'Book if sunny',
      );
      await until(ChatStatus.awaitingApproval);
      chat.addToolApprovalResponse(
        approvalId: chat.pendingApprovalRequests.single.approvalId,
        approved: approved,
      );
      await until(ChatStatus.ready);
      final answer = _shown(chat).last;
      expect(answer, contains('[a=Sunny]'));
      expect(answer, contains(approved ? '[b=Booked]' : '[b=denied]'));
      expect(chat.chatMessages.first.toolCalls, isEmpty);
    });
  }

  test('a question that the user passes over leaves nothing', () async {
    final agent = agentWith([
      [call('book', 'b')],
      [mockText('Fine.')],
    ]);
    await send(agent, 'Book');
    await until(ChatStatus.awaitingApproval);
    await send(agent, 'Never mind');
    expect(_shown(chat), ['Book', 'Never mind', 'Fine.']);
  });

  test('calls with the same id keep their own results after an '
      'approval', () async {
    await send(
      agentWith([
        [call('weather', 'a')],
        [call('book', 'a')],
        [call('fail', 'a')],
        [mockText('Done.')],
      ]),
      'Book if sunny',
    );
    await until(ChatStatus.awaitingApproval);
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: true,
    );
    await until(ChatStatus.ready);
    final answer = chat.chatMessages.last;
    expect(
      [for (final call in answer.toolCalls) call.toolName],
      ['weather', 'book', 'fail'],
    );
    expect(
      [for (final result in answer.toolResults) result.toolName],
      ['weather', 'book', 'fail'],
    );
  });

  test('calls of one step with the same id keep their own results after an '
      'approval', () async {
    await send(
      agentWith([
        [call('book', 'a'), call('weather', 'a')],
        [mockText('Done.')],
      ]),
      'Book',
    );
    await until(ChatStatus.awaitingApproval);
    chat.addToolApprovalResponse(
      approvalId: chat.pendingApprovalRequests.single.approvalId,
      approved: true,
    );
    await until(ChatStatus.ready);
    final answer = chat.chatMessages.last;
    expect([for (final c in answer.toolCalls) c.toolName], ['book', 'weather']);
    expect(
      [for (final result in answer.toolResults) result.toolName],
      ['book', 'weather'],
    );
  });

  test('a call that was cut off does not get the result of a later call with '
      'the same id', () async {
    final agent = agentWith([
      [call('slow', 'a')],
      [call('weather', 'a')],
      [call('unknown', 'b')],
    ]);
    unawaited(chat.sendMessage(agent: agent, text: 'Go'));
    await pumpUntil(() => chat.status == ChatStatus.streaming);
    await pumpUntil(() => false, tries: 5);
    await chat.stop();
    slow.complete('late');
    await chat.reload();
    await until(ChatStatus.error);
    final entry = chat.chatMessages.single;
    expect(
      [for (final call in entry.toolCalls) call.toolName],
      ['slow', 'weather'],
    );
    expect(
      [for (final result in entry.toolResults) result.toolName],
      ['slow', 'weather'],
    );
    expect(entry.toolResults.first.isError, isTrue);
  });

  test('an answer keeps its calls when the turn after it gets no '
      'answer', () async {
    final agent = agentWith([
      [call('weather', 'a')],
      [mockText('Sunny.')],
      [call('weather', 'b')],
      [call('unknown', 'c')],
    ]);
    await send(agent, 'Weather?');
    chat.append(
      const ModelMessage(role: ModelMessageRole.assistant, content: 'Tip'),
    );
    // Removes the message of the app, and goes on after the answer.
    await chat.reload();
    await until(ChatStatus.error);
    expect(_shown(chat), ['Weather?', 'Sunny. [a=Sunny] [b=Sunny]']);
  });

  test('a new answer replaces the calls of the old one', () async {
    final agent = agentWith([
      [call('weather', 'a')],
      [mockText('Sunny.')],
      [call('weather', 'b')],
      [mockText('Still sunny.')],
    ]);
    await send(agent, 'Weather?');
    await chat.reload();
    await until(ChatStatus.ready);
    expect(_shown(chat), ['Weather?', 'Still sunny. [b=Sunny]']);
  });

  test('a stop during a tool leaves its call with the question', () async {
    final agent = agentWith([
      [call('slow', 'a')],
      [mockText('Welcome.')],
    ]);
    unawaited(chat.sendMessage(agent: agent, text: 'Take your time'));
    await pumpUntil(() => chat.status == ChatStatus.streaming);
    await pumpUntil(() => false, tries: 5);
    await chat.stop();
    slow.complete('late');
    expect(_shown(chat), ['Take your time [a=]']);
    final entry = chat.chatMessages.single;
    expect(chat.chatMessages.single, same(entry));
    chat.updateMessage(
      entry.id,
      const ModelMessage(role: ModelMessageRole.user, content: 'Edited'),
    );
    expect(_shown(chat), ['Edited [a=]']);
    chat.updateMessage(entry.id, entry.message);
    await send(agent, 'Thanks');
    expect(_shown(chat), ['Take your time [a=]', 'Thanks', 'Welcome.']);
    chat.clear();
    expect(chat.chatMessages, isEmpty);
  });

  test('an error after a tool keeps the call, and a retry shows it '
      'once', () async {
    final agent = agentWith(const [], model: _FailsOnce());
    await send(agent, 'Weather?');
    await until(ChatStatus.error);
    expect(_shown(chat), ['Weather? [a=Sunny]']);
    await chat.reload();
    await until(ChatStatus.ready);
    expect(_shown(chat), ['Weather? [a=Sunny]', 'Sunny.']);
  });

  test('a turn without any text has its calls', () async {
    await send(
      agentWith([
        [call('weather', 'a')],
        [mockText('')],
      ]),
      'Weather?',
    );
    expect(_shown(chat), ['Weather?', '[a=Sunny]']);
  });

  test('a call that the app has to run shows once', () async {
    await send(
      agentWith([
        [mockText('Your turn.'), call('open', 'a')],
      ]),
      'Do it',
    );
    expect(_shown(chat), ['Do it [a=]', 'Your turn.']);
  });
}

/// Calls the weather tool, fails, and then answers.
class _FailsOnce extends MockLanguageModelV4 {
  _FailsOnce()
    : super(
        responses: [
          [mockToolCall(toolName: 'weather', toolCallId: 'a', input: const {})],
          [mockText('Sunny.')],
        ],
      );

  var _calls = 0;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) {
    if (++_calls == 2) throw StateError('connection lost');
    return super.doStream(options);
  }
}
