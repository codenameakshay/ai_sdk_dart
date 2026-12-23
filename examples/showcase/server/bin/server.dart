import 'dart:io';

import 'package:showcase_server/server.dart';

Future<void> main() async {
  final environment = Platform.environment;
  final models = modelsFrom(environment);
  if (models.isEmpty) {
    stderr.writeln('Set ANTHROPIC_API_KEY, GOOGLE_API_KEY or both.');
    exitCode = 64;
    return;
  }
  final port = int.tryParse(environment['PORT'] ?? '8787');
  if (port == null || port < 0 || port > 65535) {
    stderr.writeln('PORT must be a number from 0 to 65535.');
    exitCode = 64;
    return;
  }
  final token = environment['SHOWCASE_TOKEN'] ?? randomToken();
  final HttpServer server;
  try {
    server = await startShowcaseServer(
      models: models,
      token: token,
      port: port,
      // Without a fixed secret, trips with a calendar entry are refused after a
      // restart.
      secret: environment['SHOWCASE_SECRET'],
      log: stderr.writeln,
    );
  } on ArgumentError catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
    return;
  }
  stdout.writeln('''
Models: ${models.keys.join(', ')}
Start the app in another terminal, in examples/showcase:

  flutter run \\
    --dart-define=SERVER_URL=http://${server.address.host}:${server.port}/chat \\
    --dart-define=SERVER_TOKEN=$token
''');
}
