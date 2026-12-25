import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_openui/ai_sdk_openui.dart' show BoundRecord;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';

/// An unknown component, a wrong type, a value that is no choice, and a name
/// that nothing defines.
const _wrong =
    'root = Col([Txet("Hi"), Title("Trip"), Row("SECRET-1", "SECRET-2"), '
    'Text("Ok", "SECRET-3"), hotels, Input(\$city, "City")])\n'
    '\$city = "SECRET-4"';

void main() {
  late List<String> printed;
  setUp(() => printed = []);

  // Flutter wants its own printer back before a test ends.
  void check(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) async {
        final print = debugPrint;
        debugPrint = (message, {wrapWidth}) => printed.add('$message');
        try {
          await body(tester);
          await tester.pumpWidget(const SizedBox());
        } finally {
          debugPrint = print;
        }
      });

  Future<(ChatController, OpenUiChat)> open(
    WidgetTester tester,
    ToolLoopAgent agent, {
    List<ModelMessage> saved = const [],
    List<BoundRecord> Function(String id)? records,
  }) async {
    final controller = ChatController(initialMessages: saved);
    final chat = OpenUiChat(
      controller: controller,
      agent: agent,
      records: records,
    );
    addTearDown(() {
      chat.dispose();
      controller.dispose();
    });
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold(
            controller: controller,
            agent: agent,
            chatMessageBuilder: chat.buildMessage,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return (controller, chat);
  }

  // The stream does not settle on the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  ToolLoopAgent answering(List<String> answers) => ToolLoopAgent(
    model: MockLanguageModelV4(
      responses: [
        for (final answer in answers) [mockText(answer)],
      ],
    ),
  );

  check('each new answer names the mistakes of its page once', (tester) async {
    final agent = answering([_wrong, 'root = Txet("Again")']);
    final (controller, chat) = await open(tester, agent);
    unawaited(controller.sendMessage(agent: agent, text: 'Plan'));
    await settle(tester);
    expect(printed, hasLength(1));
    expect(printed.single, contains('Unknown component "Txet"'));
    expect(printed.single, contains('"/children" expects array'));
    expect(printed.single, contains('"hotels" is not defined'));
    expect(printed.single, contains('sessionOf'));
    expect(printed.single, isNot(contains('SECRET')));
    // What the session reports is as before: it has no undefined names.
    final id = controller.chatMessages.last.id;
    expect(printed.single, contains(id));
    expect(chat.sessionOf(id)!.issues.join(), isNot(contains('hotels')));

    unawaited(controller.sendMessage(agent: agent, text: 'Again'));
    await settle(tester);
    expect(printed, hasLength(2));
    expect(printed.last, contains('has a mistake'));

    // Neither a rebuild nor an edit in the page repeats it.
    await tester.enterText(find.byType(EditableText).first, 'Rome');
    await settle(tester);
    expect(chat.sessionOf(id)!.state[r'$city'], 'Rome');
    await tester.pump(const Duration(seconds: 1));
    expect(printed, hasLength(2));
  });

  check('an answer is not judged while it arrives', (tester) async {
    final parts = StreamController<LanguageModelV4StreamPart>();
    final agent = ToolLoopAgent(model: _HandModel(parts.stream));
    final (controller, _) = await open(tester, agent);
    Future<void> say(List<LanguageModelV4StreamPart> next) async {
      await tester.runAsync(() async {
        next.forEach(parts.add);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await settle(tester);
    }

    await tester.runAsync(
      () => controller.sendMessage(agent: agent, text: 'Plan'),
    );
    await say([
      const StreamPartTextStart(id: 't'),
      const StreamPartTextDelta(
        id: 't',
        delta: 'root = Col([Txet("Hi"), hotels])\n',
      ),
    ]);
    expect(controller.streamingContent, contains('Txet'));
    expect(printed, isEmpty);
    await say([
      const StreamPartTextDelta(id: 't', delta: 'hotels = Text("Two")'),
      const StreamPartTextEnd(id: 't'),
      const StreamPartFinish(
        finishReason: LanguageModelV4FinishReason.stop,
        rawFinishReason: 'stop',
      ),
    ]);
    await tester.runAsync(parts.close);
    await settle(tester);
    expect(printed.single, contains('Unknown component "Txet"'));
    expect(printed.single, isNot(contains('hotels')));
  });

  check('of a saved chat, only the last answer is judged', (tester) async {
    await open(
      tester,
      answering(['x']),
      saved: [
        for (var i = 0; i < 4; i++) ...[
          ModelMessage(role: ModelMessageRole.user, content: 'Ask $i'),
          ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'root = Txet$i("Hi")',
          ),
        ],
      ],
    );
    expect(printed.single, contains('Txet3'));
  });

  check('a long list of mistakes stays short', (tester) async {
    final agent = answering([
      'root = Col([${[for (var i = 0; i < 40; i++) 'Txet$i("Hi")'].join(', ')}])',
    ]);
    final (controller, _) = await open(tester, agent);
    unawaited(controller.sendMessage(agent: agent, text: 'Plan'));
    await settle(tester);
    final lines = printed.single.split('\n');
    expect(lines, hasLength(8));
    expect(lines.first, contains('40 mistakes'));
    expect(lines[6], '- 35 more');
    expect(lines.every((line) => line.length <= 170), isTrue);
  });

  for (final (name, answer) in [
    ('a page without a mistake', 'root = Text("Hi \$name")'),
    ('prose', 'Hello! What can I do for you?'),
    ('a record of the app', r'root = Text($trip.city)'),
  ]) {
    check('$name prints nothing', (tester) async {
      final agent = answering([answer]);
      final (controller, _) = await open(
        tester,
        agent,
        records: (_) => [
          BoundRecord('trip', const {'city': 'Rome'}),
        ],
      );
      unawaited(controller.sendMessage(agent: agent, text: 'Hi'));
      await settle(tester);
      expect(controller.messages, hasLength(2));
      expect(printed, isEmpty);
    });
  }

  check('an app that hears of an answer finds its session, with the '
      'mistakes', (tester) async {
    final agent = answering([_wrong, _wrong]);
    final (controller, chat) = await open(tester, agent);
    final found = <String, int?>{};
    controller.addListener(() {
      if (controller.status != ChatStatus.ready) return;
      final last = controller.chatMessages.last;
      if (last.message.role != ModelMessageRole.assistant) return;
      found.putIfAbsent(last.id, () => chat.sessionOf(last.id)?.errors.length);
    });
    for (final text in ['One', 'Two']) {
      unawaited(controller.sendMessage(agent: agent, text: text));
      await settle(tester);
    }
    expect(found, hasLength(2));
    expect(found.values, everyElement(4));
    expect(printed, hasLength(2));
  });

  check('a number that is no choice is not printed', (tester) async {
    await open(
      tester,
      ToolLoopAgent(model: MockLanguageModelV4()),
      saved: const [
        ModelMessage(
          role: ModelMessageRole.assistant,
          content: 'root = Text("Ok", 42429999)',
        ),
      ],
    );
    await tester.pump();
    expect(printed.single, contains('expects one of'));
    expect(printed.single, isNot(contains('42429999')));
  });
}

class _HandModel extends LanguageModelV4 {
  _HandModel(this.parts);

  final Stream<LanguageModelV4StreamPart> parts;

  @override
  String get provider => 'hand';
  @override
  String get modelId => 'hand';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(stream: parts);
}
