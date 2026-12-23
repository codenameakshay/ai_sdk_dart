import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/replay_client.dart';

import 'support.dart';

Map<String, dynamic> _user(String text) => {
  'role': 'user',
  'parts': [
    {'type': 'text', 'text': text},
  ],
};

Map<String, dynamic> _said(String page) => {
  'role': 'assistant',
  'parts': [
    {'type': 'text', 'text': page},
  ],
};

/// An answer with a plan.
final _answer = _said('root = Col([map])\nmap = Map([])');

/// The start of one that was stopped too early.
final _stopped = _said('root = Col([map])');

String _submit(String pace, String focus) =>
    ']]>openui:content\nUpdate my plan\n]]>openui:context\n'
    '${jsonEncode([
      'User clicked: Update my plan',
      {r'$pace': pace, r'$focus': focus},
    ])}';

RemoteConversationTransport _transport({double speed = double.infinity}) =>
    RemoteConversationTransport(
      endpoint: Uri.parse('recorded:/chat'),
      client: ReplayClient(recordings, speed: speed),
      authHeaders: () => {modelHeader: 'claude'},
    );

Conversation _ask(Conversation chat, String text) => Conversation(
  id: chat.id,
  messages: [
    ...chat.messages,
    ConversationMessage(
      id: 'user-${chat.messages.length}',
      role: ConversationRole.user,
      parts: [TextPart(id: 'part-${chat.messages.length}', text: text)],
    ),
  ],
);

final _empty = Conversation(id: 'trip', messages: const []);

void main() {
  group('recordingKey', () {
    test('ignores case and punctuation', () {
      expect(recordingKey([_user('plan a weekend in PORTO!')]), 'plan');
    });

    test('names the plan that a question is about', () {
      final plan = _user(planPrompt);
      final update = _user(_submit('Full', 'Food'));
      expect(recordingKey([plan, _answer, _user(costPrompt)]), 'cost/first');
      expect(recordingKey([plan, _answer, update]), 'update/full-food');
      expect(
        recordingKey([plan, _answer, update, _answer, _user(calendarPrompt)]),
        'calendar/full-food',
      );
      // The update was stopped before its plan, so the first one still counts.
      expect(
        recordingKey([plan, _answer, update, _stopped, _user(costPrompt)]),
        'cost/first',
      );
      expect(recordingKey([plan, _stopped, _user(costPrompt)]), isNull);
      // The update got no answer, so the first plan still counts.
      expect(
        recordingKey([plan, _answer, update, _user(costPrompt)]),
        'cost/first',
      );
    });

    test('is null for a question that nobody recorded', () {
      expect(recordingKey([_user('Tell me a joke')]), isNull);
      // There is no plan yet that could cost anything.
      expect(recordingKey([_user(costPrompt)]), isNull);
      // A form without its values does not lose the plan before it.
      expect(recordingKey([_user(planPrompt), _user(updatePrompt)]), isNull);
      expect(
        recordingKey([
          _user(planPrompt),
          _answer,
          _user(updatePrompt),
          _answer,
          _user(costPrompt),
        ]),
        'cost/first',
      );
      // The question before it does not count.
      expect(
        recordingKey([_user(planPrompt), _user('Tell me a joke')]),
        isNull,
      );
    });
  });

  test('any answer with a plan opens the questions about it', () {
    List<String> after(List<(String, String)> turns) {
      var chat = _empty;
      for (final (question, page) in turns) {
        chat = _ask(chat, question);
        chat = Conversation(
          id: chat.id,
          messages: [
            ...chat.messages,
            ConversationMessage(
              id: 'answer-${chat.messages.length}',
              role: ConversationRole.assistant,
              parts: [TextPart(id: 'page-${chat.messages.length}', text: page)],
            ),
          ],
        );
      }
      return nextQuestions(chat);
    }

    const plan = 'root = Map([])';
    const kyoto = 'Plan a weekend in Kyoto';
    expect(after([(kyoto, plan)]), [costPrompt, calendarPrompt]);
    expect(after([(kyoto, 'root = Text("Sorry")')]), isEmpty);
    // The page after a No can show the plan again.
    expect(after([(kyoto, plan), (calendarPrompt, plan)]), [costPrompt]);
    expect(after([(kyoto, plan), (costPrompt, ''), ('And in May?', plan)]), [
      costPrompt,
      calendarPrompt,
    ]);
  });

  test('the same answer twice in a chat gets new ids', () async {
    final transport = _transport();
    addTearDown(transport.dispose);
    final once = await transport.send(_ask(_empty, planPrompt)).last;
    final twice = await transport.send(_ask(once, planPrompt)).last;

    expect(twice.messages, hasLength(4));
    expect({for (final message in twice.messages) message.id}, hasLength(4));
  });

  test('an unrecorded question fails with NoRecordedAnswer', () async {
    final transport = _transport();
    addTearDown(transport.dispose);
    await expectLater(
      transport.send(_ask(_empty, 'Tell me a joke')),
      emitsError(isA<NoRecordedAnswer>()),
    );
  });

  test('plays at the recorded pace, and stops when asked', () async {
    final transport = _transport(speed: 20);
    addTearDown(transport.dispose);
    final token = RemoteCancellationToken();
    final clock = Stopwatch()..start();
    Conversation? last;
    await for (final value in transport.send(
      _ask(_empty, planPrompt),
      cancellation: token,
    )) {
      last = value;
      final text = value.messages.last.parts.whereType<TextPart>();
      if (text.isNotEmpty && text.first.text.length > 40) token.cancel();
    }
    // The first words took the model about a second.
    expect(clock.elapsedMilliseconds, greaterThan(20));
    expect(last!.messages.last.status, ConversationMessageStatus.streaming);
    final whole = recordedText(TripModel.claude, 'plan');
    final part = last.messages.last.parts.whereType<TextPart>().single.text;
    expect(part.length, lessThan(whole.length));
  });
}
