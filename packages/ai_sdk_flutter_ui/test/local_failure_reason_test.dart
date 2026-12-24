import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Gives each call the next of [answers].
class _Model extends LanguageModelV4 {
  _Model(this.answers);

  final List<Stream<LanguageModelV4StreamPart> Function()> answers;

  @override
  String get provider => 'test';
  @override
  String get modelId => 'test';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(stream: answers.removeAt(0)());
}

class _WrongKey implements Exception {
  @override
  String toString() => 'Incorrect API key provided: sk-private';
}

Stream<LanguageModelV4StreamPart> _refuses() => throw _WrongKey();

Stream<LanguageModelV4StreamPart> _breaks() async* {
  yield const StreamPartTextStart(id: 't');
  yield const StreamPartTextDelta(id: 't', delta: 'Let me');
  throw _WrongKey();
}

Stream<LanguageModelV4StreamPart> _reports() => Stream.fromIterable([
  const StreamPartTextStart(id: 't'),
  const StreamPartTextDelta(id: 't', delta: 'Let me'),
  StreamPartError(error: _WrongKey()),
]);

Stream<LanguageModelV4StreamPart> _answers() => Stream.fromIterable(const [
  StreamPartTextStart(id: 't'),
  StreamPartTextDelta(id: 't', delta: 'Hello.'),
  StreamPartTextEnd(id: 't'),
  StreamPartFinish(
    finishReason: LanguageModelV4FinishReason.stop,
    rawFinishReason: 'stop',
  ),
]);

void main() {
  late LocalConversationBackend backend;
  late ConversationChatController chat;
  late List<String> printed;
  late DebugPrintCallback print;

  setUp(() {
    printed = [];
    print = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add('$message');
  });
  tearDown(() => debugPrint = print);

  void open(List<Stream<LanguageModelV4StreamPart> Function()> answers) {
    backend = LocalConversationBackend(
      agent: ToolLoopAgent(model: _Model(answers)),
      initial: Conversation(id: 'chat', messages: const []),
    );
    chat = ConversationChatController(ConversationController(backend));
  }

  Future<void> until(ChatStatus status) async {
    await pumpUntil(() => chat.status == status);
    expect(chat.status, status);
  }

  /// The error of the provider, also when the core has put it into its own.
  Matcher isWrongKey() => anyOf(
    isA<_WrongKey>(),
    isA<AiRetryError>().having((e) => e.lastError, 'cause', isA<_WrongKey>()),
  );

  for (final (name, fail) in [
    ('a refused request', _refuses),
    ('a stream that breaks', _breaks),
    ('an error in the stream', _reports),
  ]) {
    test('$name keeps its reason for the app and the console, and not in the '
        'conversation', () async {
      open([fail, _answers]);
      addTearDown(chat.dispose);
      await chat.sendText('Hi');
      await until(ChatStatus.error);
      final error = chat.error! as ConversationFailedError;
      expect(error.cause, isWrongKey());
      expect(printed.single, contains('Incorrect API key'));
      // An app that shows or saves these must not leak it.
      expect('$error', isNot(contains('API key')));
      expect(
        jsonEncode(ConversationCodec.encode(backend.conversation)),
        isNot(contains('API key')),
      );

      // A page that opens the chat later has the reason too.
      final later = ConversationChatController(
        chat.conversationController,
        disposeConversationController: false,
      );
      addTearDown(later.dispose);
      expect((later.error! as ConversationFailedError).cause, error.cause);

      await chat.reload();
      await until(ChatStatus.ready);
      expect(chat.error, isNull);
      expect(chat.messages.last.text, 'Hello.');
      expect(printed, hasLength(1));
    });
  }

  test('a restored conversation has no reason of another one', () async {
    open([_refuses]);
    addTearDown(chat.dispose);
    await chat.sendText('Hi');
    await until(ChatStatus.error);
    final saved = ConversationCodec.encode(backend.conversation);
    chat.clearError();
    await backend.restore(saved);
    await pumpUntil(() => chat.error != null);
    expect((chat.error! as ConversationFailedError).cause, isNull);
  });

  test('an error goes when the conversation controller asks again', () async {
    open([_refuses, _breaks, _answers]);
    addTearDown(chat.dispose);
    await chat.sendText('Hi');
    await until(ChatStatus.error);
    final first = chat.error! as ConversationFailedError;

    // An app can use both controllers of one conversation.
    await chat.conversationController.retryLastTurn();
    await pumpUntil(() => chat.error != null && chat.error != first);
    final second = chat.error! as ConversationFailedError;
    expect(second.cause, isWrongKey());
    expect(second.cause, isNot(same(first.cause)));

    await chat.conversationController.retryLastTurn();
    await until(ChatStatus.ready);
    expect(chat.error, isNull);
    expect(chat.messages.last.text, 'Hello.');
  });

  test('an error goes with the conversation that a restore replaces', () async {
    open([_refuses]);
    addTearDown(chat.dispose);
    await chat.sendText('Hi');
    await until(ChatStatus.error);
    await chat.conversationController.restore(
      ConversationCodec.encode(Conversation(id: 'other', messages: const [])),
    );
    await until(ChatStatus.ready);
    expect(chat.error, isNull);
  });

  test('a run that fails after dispose says nothing', () async {
    final gate = StreamController<LanguageModelV4StreamPart>();
    addTearDown(() => unawaited(gate.close()));
    open([() => gate.stream]);
    unawaited(chat.sendText('Hi'));
    await pumpUntil(() => gate.hasListener);
    chat.dispose();
    gate.addError(_WrongKey());
    await pumpUntil(() => false, tries: 10);
    expect(printed, isEmpty);
  });

  testWidgets('the screen shows the general sentence', (tester) async {
    open([_refuses]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScaffold.conversation(
            conversationController: chat.conversationController,
          ),
        ),
      ),
    );
    await tester.runAsync(() => chat.sendText('Hi'));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('API key'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    debugPrint = print;
  });
}
