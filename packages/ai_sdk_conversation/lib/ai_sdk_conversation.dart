/// Immutable chat history that you can save as JSON and restore.
///
/// Build a [Conversation] from [ConversationMessage]s and their parts, then use
/// [ConversationCodec] to turn it into JSON and back. This package makes no
/// network requests and runs no tools.
library;

export 'src/conversation.dart';
