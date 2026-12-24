import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:ai_sdk_server/io.dart';

/// Run with ANTHROPIC_API_KEY, CHAT_TOKEN and CHAT_SECRET in the environment.
///
/// While you develop, any text of 32 or more characters will do for the secret,
/// such as `CHAT_SECRET=write-32-or-more-random-characters-here`. Make it up once
/// and keep it: with another one, the server refuses the chats that it signed
/// before. In production, use random characters that nobody can guess.
Future<void> main() async {
  final env = Platform.environment;
  final model = AnthropicProvider(apiKey: env['ANTHROPIC_API_KEY']);
  final chat = ChatHandler(
    secret: env['CHAT_SECRET']!,
    // One shared token for one user. Look up your own session here.
    authenticate: (request) =>
        request.headers['authorization'] == 'Bearer ${env['CHAT_TOKEN']}'
        ? 'user-1'
        : null,
    // Several instances, or approvals that outlive a restart, need a store:
    // claimApproval: (id) => database.insertIfNew('approvals', id),
    onError: (error, stackTrace) => stderr.writeln('$error\n$stackTrace'),
    run: (turn) => streamText(
      model: model('claude-haiku-5-5'),
      messages: turn.messages,
      tools: turn.tools,
      maxSteps: 5,
      maxOutputTokens: 1000,
      abortSignal: turn.abortSignal,
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  server.listen(chat.serve);
  stdout.writeln('Listening on http://127.0.0.1:8080');
}
