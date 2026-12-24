import 'dart:typed_data';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../tools/tool.dart';
import 'shared/operation_scope.dart';

/// What [transcribe] returns.
class TranscribeResult {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const TranscribeResult({required this.text});

  /// The words that were heard. Never empty in a result of [transcribe].
  final String text;
}

/// Writes down what is said in [audio], the bytes of an audio file.
///
/// [audioMediaType] is the type of the file, such as `audio/mpeg`. [language]
/// and [prompt] are hints for the model.
///
/// A failed request is not tried again. Throws an
/// [AiNoTranscriptGeneratedError] when there is no text, also when nobody
/// speaks. [timeout] ends the call with a `TimeoutException`, and [abortSignal]
/// with an [AiOperationCancelledError].
Future<TranscribeResult> transcribe({
  required TranscriptionModelV1 model,
  required Uint8List audio,
  String? audioMediaType,
  String? language,
  String? prompt,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  final result = await runOperation(
    abortSignal: abortSignal,
    timeout: timeout,
    operation: (signal) => model.doGenerate(
      TranscriptionModelV1CallOptions(
        audio: audio,
        audioMediaType: audioMediaType,
        language: language,
        prompt: prompt,
        headers: headers,
        providerOptions: providerOptions,
        abortSignal: signal,
      ),
    ),
  );
  if (result.text.isEmpty) {
    throw const AiNoTranscriptGeneratedError(
      message: 'No transcript was generated.',
    );
  }
  return TranscribeResult(text: result.text);
}
