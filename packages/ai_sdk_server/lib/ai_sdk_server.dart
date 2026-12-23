/// Turns a Dart AI SDK run into a chat backend for Flutter and JavaScript
/// clients.
///
/// Start with `ChatHandler`. For a `dart:io` server, also import
/// `package:ai_sdk_server/io.dart`.
library;

export 'src/chat_handler.dart' show ChatHandler;
export 'src/chat_types.dart';
export 'src/guarded_tools.dart' show InvalidToolInput;
