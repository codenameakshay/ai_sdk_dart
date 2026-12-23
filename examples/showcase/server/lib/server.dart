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

import 'prompt.dart';

/// The request header that picks a model: a key of the server's models.
const modelHeader = 'x-showcase-model';

/// The models the server offers, for each provider key in [environment].
Map<String, LanguageModelV4> modelsFrom(Map<String, String> environment) => {
  if (environment['ANTHROPIC_API_KEY'] case final key? when key.isNotEmpty)
    'claude': AnthropicProvider(apiKey: key)('claude-haiku-5-5'),
  if (environment['GOOGLE_API_KEY'] case final key? when key.isNotEmpty)
    'gemini': GoogleGenerativeAIProvider(apiKey: key)('gemini-3.5-flash-lite'),
};

/// Starts the chat server on the loopback address.
///
/// Every request needs `Authorization: Bearer <token>`. Port `0` asks the
/// system for a free port. [log] never receives a prompt, an answer or a key.
Future<HttpServer> startShowcaseServer({
  required Map<String, LanguageModelV4> models,
  required String token,
  int port = 8787,
  String? secret,
  void Function(String line)? log,
}) async {
  if (token.length < 16) {
    throw ArgumentError('The token needs at least 16 characters.');
  }
  if (secret != null && secret.length < 32) {
    throw ArgumentError('The secret needs at least 32 characters.');
  }
  final signingSecret = secret ?? randomToken();
  // Shared by the handlers, so that an approval that one model asked for
  // counts once, also when the user has switched to the other model since.
  final usedApprovals = <String>{};
  final calendar = <Map<String, Object?>>[];
  final chats = {
    for (final MapEntry(key: name, value: model) in models.entries)
      name: ChatHandler(
        secret: signingSecret,
        maxBodyBytes: 1024 * 1024,
        maxMessages: 80,
        authenticate: (request) =>
            request.headers['authorization'] == 'Bearer $token'
            ? 'showcase-user'
            : null,
        claimApproval: usedApprovals.add,
        tools: (_) => {'add_to_calendar': _addToCalendar(calendar)},
        errorText: (error) => error is AiApiCallError
            ? 'The model did not answer. Try again in a moment.'
            : null,
        onError: (error, _) => log?.call('error: ${_describe(error)}'),
        messageMetadata: (event) => switch (event) {
          StreamTextFinishEvent(:final usage) => {
            'model': model.modelId,
            'inputTokens': usage?.inputTokens.total,
            'outputTokens': usage?.outputTokens.total,
          },
          _ => null,
        },
        run: (turn) => streamText(
          model: model,
          instructions: tripInstructions,
          messages: turn.messages,
          tools: turn.tools,
          maxSteps: 3,
          maxOutputTokens: 6000,
          abortSignal: turn.abortSignal,
          providerOptions: {
            'anthropic': {
              ...AnthropicThinkingOptions(speed: 'fast').toMap(),
              // The instructions are long and the same every time.
              'cache_control': {'type': 'ephemeral'},
            },
          },
        ),
      ),
  };
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((request) => unawaited(_route(request, chats)));
  return server;
}

Future<void> _route(HttpRequest request, Map<String, ChatHandler> chats) async {
  final response = request.response;
  final origins = request.headers['origin'];
  response.headers.set('vary', 'origin');
  if (origins != null) {
    final origin = origins.join(',');
    // Any web page can reach this port through the browser of its user. Only
    // pages from this machine may.
    if (!_loopbackOrigin.hasMatch(origin)) {
      return _refuse(response, HttpStatus.forbidden, 'Unknown origin.');
    }
    response.headers
      ..set('access-control-allow-origin', origin)
      ..set('access-control-allow-methods', 'POST, OPTIONS')
      ..set('access-control-expose-headers', 'x-vercel-ai-ui-message-stream')
      ..set(
        'access-control-allow-headers',
        'authorization, content-type, x-vercel-ai-ui-message-stream, '
            '$modelHeader',
      );
  }
  if (request.method == 'OPTIONS') {
    response.statusCode = HttpStatus.noContent;
    return response.close();
  }
  if (request.uri.path != '/chat') {
    return _refuse(response, HttpStatus.notFound, 'Unknown endpoint.');
  }
  final wanted = request.headers[modelHeader]?.join(',');
  final chat = wanted == null ? chats.values.firstOrNull : chats[wanted];
  if (chat == null) {
    return _refuse(
      response,
      HttpStatus.badRequest,
      'The server has no key for this model.',
    );
  }
  await chat.serve(request);
}

Future<void> _refuse(HttpResponse response, int status, String message) {
  response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(jsonEncode({'error': message}));
  return response.close();
}

// Exactly what a browser sends. A URL parser would also accept forms that no
// browser writes.
final _loopbackOrigin = RegExp(
  r'^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d{1,5})?$',
);

/// What went wrong, without the request or the response, which hold prompts.
String _describe(Object error) => switch (error) {
  AiApiCallError(:final statusCode) => 'the provider answered $statusCode',
  ChatException(:final message) => message,
  _ => '${error.runtimeType}',
};

Tool<Map<String, dynamic>, Object?> _addToCalendar(
  List<Map<String, Object?>> calendar,
) => tool(
  description:
      'Adds the stops of the weekend plan to the calendar of the user. The '
      'app asks the user first.',
  inputSchema: Schema(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'events': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 20,
          'items': {
            'type': 'object',
            'properties': {
              'day': {
                'type': 'string',
                'enum': ['Saturday', 'Sunday'],
              },
              'time': {'type': 'string', 'description': 'Start, like 09:30.'},
              'title': {'type': 'string', 'description': 'The place.'},
            },
            'required': ['day', 'time', 'title'],
          },
        },
      },
      'required': ['events'],
    },
    fromJson: (json) => switch (json) {
      {'events': final List<Object?> events}
          when events.isNotEmpty && events.length <= 20 =>
        {
          'events': [
            for (final event in events)
              switch (event) {
                {
                  'day': final String day,
                  'time': final String time,
                  'title': final String title,
                }
                    when day == 'Saturday' || day == 'Sunday' =>
                  {'day': day, 'time': time, 'title': title},
                _ => throw const FormatException('event'),
              },
          ],
        },
      _ => throw const FormatException('events'),
    },
  ),
  approvalPolicy: ToolApprovalPolicy.always,
  execute: (input, _) async {
    final events = (input['events'] as List).cast<Map<String, Object?>>();
    calendar.addAll(events);
    return {'calendar': 'Sample calendar', 'added': events.length};
  },
);

/// 32 random bytes as text, for a token or a signing secret.
String randomToken() {
  final random = Random.secure();
  return base64UrlEncode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
}
