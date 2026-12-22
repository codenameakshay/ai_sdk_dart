import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Stands in for a real model when the server has no provider key.
///
/// It picks an answer from words in the last question: "notes" lists the notes,
/// "delete" asks to delete the first one, "think" shows reasoning, "fail"
/// breaks off, and "wait" stays silent until the client stops it.
class ScriptedModel extends LanguageModelV4 {
  @override
  String get provider => 'scripted';
  @override
  String get modelId => 'scripted';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnsupportedError('The scripted model only streams.');

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(stream: _answer(options));

  Stream<LanguageModelV4StreamPart> _answer(
    LanguageModelV4CallOptions options,
  ) async* {
    final last = options.prompt.messages.last;
    if (last.role == LanguageModelV4Role.tool) {
      final result = last.content.last as LanguageModelV4ToolResultPart;
      final text = (result.output as ToolResultOutputText).text;
      yield* _text(result.isError ? 'It did not work: $text' : 'Done: $text');
      yield _finish(LanguageModelV4FinishReason.stop);
      return;
    }
    final question = last.content
        .whereType<LanguageModelV4TextPart>()
        .map((part) => part.text.toLowerCase())
        .join(' ');
    if (question.contains('notes')) {
      yield* _call('list_notes', const {});
    } else if (question.contains('delete')) {
      yield* _text('I need your approval for that.');
      yield* _call('delete_note', const {
        'id': 1,
        'ifModifiedNs': 1766476800123456789,
      });
    } else if (question.contains('wait')) {
      yield const StreamPartTextStart(id: '0');
      yield const StreamPartTextDelta(id: '0', delta: 'One moment');
      await options.abortSignal?.onCancelled;
    } else if (question.contains('fail')) {
      yield const StreamPartTextStart(id: '0');
      yield const StreamPartTextDelta(id: '0', delta: 'Let me');
      throw StateError('scripted failure with a private detail');
    } else {
      if (question.contains('think')) {
        yield const StreamPartReasoningStart(id: '0');
        yield const StreamPartReasoningDelta(id: '0', delta: 'A greeting.');
        yield const StreamPartReasoningEnd(
          id: '0',
          providerMetadata: {
            'scripted': {'signature': 'thought-1'},
          },
        );
      }
      yield* _text('Hello from the trusted backend.');
      yield _finish(LanguageModelV4FinishReason.stop);
    }
  }

  static Stream<LanguageModelV4StreamPart> _text(String text) async* {
    yield const StreamPartTextStart(id: '0');
    for (final word in text.split(RegExp('(?<= )'))) {
      yield StreamPartTextDelta(id: '0', delta: word);
    }
    yield const StreamPartTextEnd(id: '0');
  }

  static var _calls = 0;

  static Stream<LanguageModelV4StreamPart> _call(
    String name,
    Map<String, dynamic> input,
  ) async* {
    final id = 'call-${_calls++}';
    yield StreamPartToolInputStart(id: id, toolName: name);
    yield StreamPartToolInputDelta(id: id, delta: jsonEncode(input));
    yield StreamPartToolInputEnd(id: id);
    yield StreamPartToolCall(
      toolCall: LanguageModelV4ToolCallPart(
        toolCallId: id,
        toolName: name,
        input: input,
      ),
    );
    yield _finish(LanguageModelV4FinishReason.toolCalls);
  }

  static StreamPartFinish _finish(LanguageModelV4FinishReason reason) =>
      StreamPartFinish(
        finishReason: reason,
        usage: const LanguageModelV4Usage(
          outputTokens: LanguageModelV4OutputTokenUsage(total: 7),
        ),
      );
}
