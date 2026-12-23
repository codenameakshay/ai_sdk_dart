import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';
import 'package:remote_backend_example/scripted_model.dart';

/// Starts the chat backend on the loopback address.
///
/// Port `0` asks the OS for a free port, which is useful for tests. Without a
/// [model], the server answers from a script and needs no key.
Future<HttpServer> startRemoteBackendServer({
  int port = 8080,
  LanguageModelV4? model,
  String? secret,
  String? token,
  void Function(Object error, StackTrace stackTrace)? onError,
}) async {
  // Every note belongs to the one demo user. A real app looks them up by user.
  final notes = {
    1: {'title': 'Shopping', 'sizeKb': 2.0, 'modifiedNs': 1766476800123456789},
    2: {'title': 'Ideas', 'sizeKb': 0.5, 'modifiedNs': 1766476800123456788},
  };
  final chat = ChatHandler(
    // A secret that changes at each start is fine for a demo only: chats from
    // before a restart are refused.
    secret: secret ?? _randomSecret(),
    authenticate: (request) =>
        token == null || request.headers['authorization'] == 'Bearer $token'
        ? 'demo-user'
        : null,
    tools: (userId) => _tools(notes),
    onError: onError,
    messageMetadata: (event) => switch (event) {
      StreamTextFinishEvent(:final usage) => {
        'outputTokens': usage?.outputTokens.total,
      },
      _ => null,
    },
    run: (turn) => streamText(
      model: model ?? ScriptedModel(),
      instructions:
          'You help with the notes of the user. Answer in one short sentence.',
      messages: turn.messages,
      tools: turn.tools,
      maxSteps: 5,
      maxOutputTokens: 1000,
      abortSignal: turn.abortSignal,
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((request) => _route(request, chat));
  return server;
}

Future<void> _route(HttpRequest request, ChatHandler chat) async {
  final response = request.response;
  // Not `value`, which throws when a client sends the header twice.
  final origins = request.headers['origin'];
  response.headers.set('vary', 'origin');
  if (origins != null) {
    final origin = origins.join(',');
    // Any web page can reach this port through the browser of its user, and
    // would then spend the provider key. A deployed server names its own site.
    if (!_loopbackOrigin.hasMatch(origin)) {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }
    response.headers
      ..set('access-control-allow-origin', origin)
      ..set('access-control-allow-methods', 'POST, OPTIONS')
      ..set('access-control-expose-headers', 'x-vercel-ai-ui-message-stream')
      ..set(
        'access-control-allow-headers',
        'authorization, content-type, x-vercel-ai-ui-message-stream',
      );
  }
  if (request.method == 'OPTIONS') {
    response.statusCode = HttpStatus.noContent;
    await response.close();
  } else if (request.uri.path != '/chat') {
    response
      ..statusCode = HttpStatus.notFound
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'error': 'Unknown endpoint.'}));
    await response.close();
  } else {
    await chat.serve(request);
  }
}

// Exactly what a browser sends. A URL parser would also accept forms that no
// browser writes, such as `file://localhost` or `http://localhost\@other.test`.
final _loopbackOrigin = RegExp(
  r'^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d{1,5})?$',
);

ToolSet _tools(Map<int, Map<String, Object>> notes) => {
  'list_notes': tool<Map<String, dynamic>, Object?>(
    description: 'Lists the notes of the user.',
    inputSchema: jsonSchema({
      'type': 'object',
      'properties': <String, dynamic>{},
    }),
    execute: (_, _) async => {
      'notes': [
        for (final MapEntry(:key, :value) in notes.entries)
          {'id': key, ...value},
      ],
    },
  ),
  'delete_note': tool<Map<String, dynamic>, Object?>(
    description: 'Deletes one note.',
    inputSchema: Schema(
      jsonSchema: const {
        'type': 'object',
        'properties': {
          'id': {'type': 'integer', 'description': 'The id of the note.'},
        },
        'required': ['id'],
      },
      fromJson: (json) =>
          json['id'] is int ? json : throw const FormatException('id'),
    ),
    approvalPolicy: ToolApprovalPolicy.always,
    execute: (input, _) async {
      final note = notes[input['id']];
      if (note == null) throw const ChatException('There is no such note.');
      // Only the scripted model sends this. The tests use it to check that a
      // number beyond the range of JavaScript arrives unchanged.
      final version = input['ifModifiedNs'];
      if (version != null && version != note['modifiedNs']) {
        throw const ChatException('The note has changed.');
      }
      notes.remove(input['id']);
      return {'deleted': note['title']};
    },
  ),
};

/// A real model for the first provider key in [environment], or null.
LanguageModelV4? modelFrom(Map<String, String> environment) {
  if (environment['ANTHROPIC_API_KEY'] case final key?) {
    return AnthropicProvider(apiKey: key)('claude-haiku-5-5');
  }
  if (environment['GOOGLE_API_KEY'] case final key?) {
    return GoogleGenerativeAIProvider(apiKey: key)('gemini-3.5-flash-lite');
  }
  return null;
}

String _randomSecret() {
  final random = Random.secure();
  return base64Encode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
}

Future<void> main(List<String> args) async {
  final environment = Platform.environment;
  final requestedPort = int.tryParse(
    environment['PORT'] ??
        args
            .where((arg) => arg.startsWith('--port='))
            .map((arg) => arg.substring('--port='.length))
            .firstOrNull ??
        '8080',
  );
  if (requestedPort == null || requestedPort < 0 || requestedPort > 65535) {
    stderr.writeln('PORT/--port must be an integer from 0 to 65535.');
    exitCode = 64;
    return;
  }
  final server = await startRemoteBackendServer(
    port: requestedPort,
    model: modelFrom(environment),
    secret: environment['CHAT_SECRET'],
    token: environment['CHAT_TOKEN'],
    onError: (error, stackTrace) => stderr.writeln('$error\n$stackTrace'),
  );
  stdout.writeln(
    'Listening on http://${server.address.host}:${server.port}/chat',
  );
  final shutdown = Completer<void>();
  final signalSubscriptions = <StreamSubscription<ProcessSignal>>[];
  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    signalSubscriptions.add(
      signal.watch().listen((_) {
        if (!shutdown.isCompleted) shutdown.complete();
      }),
    );
  }
  await shutdown.future;
  await Future.wait(
    signalSubscriptions.map((subscription) => subscription.cancel()),
  );
  await server.close(force: true);
}
