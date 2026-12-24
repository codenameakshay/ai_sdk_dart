import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Who a [ModelMessage] is from.
enum ModelMessageRole {
  /// Rules for the model. A run refuses it unless `allowSystemInMessages` is
  /// true: use `instructions` instead.
  system,

  /// The person who asks.
  user,

  /// The model. It also holds the model's tool calls.
  assistant,

  /// The results of tool calls. They follow the assistant message that made the
  /// calls.
  tool,
}

/// One message of a conversation, for the `messages` of [generateText] and
/// [streamText].
///
/// ```dart
/// final history = [
///   const ModelMessage(role: ModelMessageRole.user, content: 'Hello!'),
/// ];
/// final result = await generateText(model: model, messages: history);
/// history.addAll(convertToModelMessages(result.responseMessages));
/// ```
///
/// A message has either [content] or [parts].
class ModelMessage {
  /// Creates a message with only text.
  const ModelMessage({required this.role, required String this.content})
    : parts = null;

  /// Creates a message from parts, such as text with an image, or a tool
  /// result.
  const ModelMessage.parts({
    required this.role,
    required List<LanguageModelV4ContentPart> this.parts,
  }) : content = null;

  /// Converts a message of a result, such as one of `responseMessages`. The new
  /// message always has [parts].
  factory ModelMessage.fromProvider(LanguageModelV4Message message) =>
      ModelMessage.parts(
        role: switch (message.role) {
          LanguageModelV4Role.system => ModelMessageRole.system,
          LanguageModelV4Role.user => ModelMessageRole.user,
          LanguageModelV4Role.assistant => ModelMessageRole.assistant,
          LanguageModelV4Role.tool => ModelMessageRole.tool,
        },
        parts: List.unmodifiable(message.content),
      );

  /// Who the message is from.
  final ModelMessageRole role;

  /// The text of a message that was made with only text, or null. [text] works
  /// for both kinds.
  final String? content;

  /// The parts of a message that was made from parts, or null.
  final List<LanguageModelV4ContentPart>? parts;

  /// The plain text of this message.
  ///
  /// For a [content] message, this is [content]. For a [parts] message, this
  /// is the text of each [LanguageModelV4TextPart] in order, joined with no
  /// separator. Reasoning, tool calls, tool results, approvals, files, images,
  /// and sources are excluded. A message with no text parts returns `''`.
  String get text =>
      content ??
      parts!
          .whereType<LanguageModelV4TextPart>()
          .map((part) => part.text)
          .join();
}
