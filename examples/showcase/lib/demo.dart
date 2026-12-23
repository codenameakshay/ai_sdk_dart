import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart'
    show parseMessage;

/// The questions that the demo has recorded answers for.
const planPrompt = 'Plan a weekend in Porto';
const costPrompt = 'What will it cost?';
const calendarPrompt = 'Add it to my calendar';

/// What the form on a plan sends. The server's instructions fix this text.
const updatePrompt = 'Update my plan';

/// The request header that picks the model on the server.
const modelHeader = 'x-showcase-model';

/// A model the app can ask.
enum TripModel {
  claude('Claude'),
  gemini('Gemini');

  const TripModel(this.label);
  final String label;
}

/// [text] without case and punctuation, to compare questions.
String plainQuestion(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Whether [page] shows a plan. A stopped answer can end before its map.
bool showsPlan(String page) => page.contains('Map(');

/// The follow-up questions that the latest plan in [conversation] still lacks.
List<String> nextQuestions(Conversation conversation) {
  final open = <String>[];
  final messages = conversation.messages;
  for (final (index, message) in messages.indexed) {
    if (message.role != ConversationRole.user) continue;
    final answer = messages.elementAtOrNull(index + 1);
    if (answer?.role != ConversationRole.assistant) continue;
    final text = message.parts.whereType<TextPart>().firstOrNull?.text ?? '';
    final question = plainQuestion(parseMessage(text).content);
    if (question == plainQuestion(planPrompt) ||
        question == plainQuestion(updatePrompt)) {
      // An answer without a plan leaves the one before it.
      if (!answer!.parts.whereType<TextPart>().any((p) => showsPlan(p.text))) {
        continue;
      }
      open
        ..clear()
        ..addAll([costPrompt, calendarPrompt]);
    } else {
      open.removeWhere((other) => plainQuestion(other) == question);
    }
  }
  return open;
}
