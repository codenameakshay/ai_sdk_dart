import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

/// Answers Gemini requests in memory and records them.
///
/// Each request takes the next entry of [responses]; the last one repeats. A
/// streaming request gets the entry as a single event, or one event for each
/// item when the entry is a list. An [Exception] entry is thrown, like a failed
/// connection.
class FakeGemini implements HttpClientAdapter {
  FakeGemini(this.responses, {this.statusCode = 200});

  final List<Object> responses;
  final int statusCode;
  final List<RequestOptions> requests = [];

  /// A provider that sends its requests here.
  GoogleGenerativeAIProvider provider() {
    final client = Dio(BaseOptions(baseUrl: 'https://gemini.test/v1beta'))
      ..httpClientAdapter = this;
    addTearDown(() => client.close(force: true));
    return GoogleGenerativeAIProvider(apiKey: 'secret', client: client);
  }

  Map<String, dynamic> get body => bodyOf(requests.last);

  Map<String, dynamic> get generationConfig =>
      (body['generationConfig'] as Map).cast();

  static Map<String, dynamic> bodyOf(RequestOptions request) =>
      (jsonDecode(jsonEncode(request.data)) as Map).cast();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final index = requests.length.clamp(0, responses.length - 1);
    requests.add(options);
    final response = responses[index];
    if (response is Exception) throw response;
    final streams =
        options.responseType == ResponseType.stream && statusCode == 200;
    return ResponseBody.fromString(
      streams
          ? [
              for (final event in response is List ? response : [response])
                'data: ${jsonEncode(event)}\n\n',
            ].join()
          : jsonEncode(response),
      statusCode,
      headers: {
        'content-type': [streams ? 'text/event-stream' : 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A Gemini response, or one streamed event when [finishReason] is null.
Map<String, Object?> candidate(
  List<Map<String, Object?>> parts, {
  String? finishReason = 'STOP',
}) => {
  'candidates': [
    {
      'content': {'role': 'model', 'parts': parts},
      'finishReason': ?finishReason,
    },
  ],
};
