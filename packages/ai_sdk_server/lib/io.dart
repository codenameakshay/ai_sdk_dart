/// Connects a `ChatHandler` to a `dart:io` HTTP server.
library;

import 'dart:io';

import 'ai_sdk_server.dart';

/// Serves chat requests from a `dart:io` [HttpServer].
extension ServeChat on ChatHandler {
  /// Answers [request] and closes its response.
  ///
  /// Headers that you set on the response first, such as CORS headers, are
  /// kept. When the client disconnects, the model call is cancelled. The future
  /// completes without an error in every case.
  Future<void> serve(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    final answer = await handle(
      ChatRequest(method: request.method, headers: headers, body: request),
    );
    final response = request.response
      ..statusCode = answer.statusCode
      // Each event has to leave at once.
      ..bufferOutput = false;
    answer.headers.forEach(response.headers.set);
    try {
      await response.addStream(answer.body);
      await response.close();
    } catch (_) {
      // The client has left. The broken stream has already stopped the run.
    }
  }
}
