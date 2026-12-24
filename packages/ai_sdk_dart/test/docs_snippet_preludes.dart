/// What the snippets of a document use without declaring it, by document path.
///
/// Keep this small, because a reader does not see it. A name that a snippet
/// declares itself wins over the one here. A snippet cannot use the imports
/// here: it has only the ones that its document has shown up to that point.
const snippetPreludes = <String, String>{
  'README.md':
      '''
$_core
$_flutterUi
late ConversationController chat;
late Tool<Map<String, dynamic>, String> bookTable, getWeather;
''',
  'packages/ai_sdk_azure/README.md': '''
import 'package:ai_sdk_azure/ai_sdk_azure.dart';
late AzureOpenAIProvider provider;
''',
  'packages/ai_sdk_flutter_ui/README.md':
      '''
$_core
$_flutterUi
late ConversationController chat;
late Schema<Map<String, dynamic>> schema;
late ObjectStreamController<Map<String, dynamic>> controller;
''',
  'packages/ai_sdk_mcp/README.md':
      '''
$_mcp
$_core
late Tool<dynamic, dynamic> addNote;
''',
  'packages/ai_sdk_mcp/example/example.md':
      '''
$_mcp
late ({Map<String, String> headers}) response;
Future<String> hostMintedAccessToken() => throw '';
''',
  'packages/ai_sdk_openui/README.md': '''
late String textSoFar, finalText, program;
''',
  'packages/ai_sdk_remote/README.md': '''
late String sessionToken;
''',
  'packages/ai_sdk_server/README.md': '''
import 'dart:io';
import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
late HttpServer server;
late ChatHandler chat;
late Conversation history;
late String sessionToken;
late ({Future<Object?> Function(String userId, String path) delete}) files;
void show(Conversation conversation) {}
''',
  'packages/ai_sdk_telemetry/README.md':
      '''
$_core
late LanguageModelV4 model;
''',
  'packages/open_intelligent_ui/README.md':
      '''
$_openUi
$_core
$_flutterUi
late LanguageModelV4 model;
late ChatController controller;
Widget? chartFence(BuildContext context, MarkdownFence fence) => null;
void sendUserTurn(String? message, Object? formState) {}
''',
  'packages/open_intelligent_ui_chat/README.md':
      '''
$_core
$_flutterUi
$_openUi
late LanguageModelV4 model;
late ChatController controller;
late ({Future<String> Function(String text) answer}) myServer;
late List<Object?> orders;
late String id, delta;
late OpenUiLibrary library;
void store(String id, String text) {}
void sendTurn(ActionEvent event) {}
''',
  'packages/open_intelligent_ui_core/README.md': _openUi,
  'packages/open_intelligent_ui_maps/README.md': _openUi,
  'packages/open_intelligent_ui_math/README.md': _openUi,
  'packages/open_intelligent_ui_web/README.md': _openUi,
};

/// Packages that a document imports and this workspace does not have, with the
/// part of their API that it uses.
const stubPackages = <String, String>{
  'dart_frog': '''
import 'dart:async';
enum HttpMethod {
  post('POST');
  const HttpMethod(this.value);
  final String value;
}
abstract class Request {
  HttpMethod get method;
  Map<String, String> get headers;
  Stream<List<int>> bytes();
}
abstract class RequestContext {
  Request get request;
}
class Response {
  Response.stream({
    int statusCode = 200,
    Stream<List<int>>? body,
    Map<String, Object>? headers,
    bool bufferOutput = true,
  });
}
''',
};

const _core = '''
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';''';

const _flutterUi = '''
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';''';

const _mcp = '''
import 'package:ai_sdk_mcp/ai_sdk_mcp.dart';
late MCPClient client;
late MCPTransport transport;''';

const _openUi = '''
import 'package:flutter/widgets.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
late BuildContext context;
late Widget child;
late OpenUiSession session;
late List<OpenUiTool> myTools;
late String textSoFar;''';
