import 'dart:typed_data';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../tools/tool.dart';
import 'shared/operation_scope.dart';

/// Result returned by [generateSpeech].
///
/// Contains [audio] bytes and [mediaType] (e.g. `audio/mpeg`).
class GenerateSpeechResult {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const GenerateSpeechResult({required this.audio, required this.mediaType});

  /// Raw audio bytes.
  final Uint8List audio;

  /// IANA media type of the audio (e.g. `'audio/mpeg'`).
  final String mediaType;
}

/// Reads [text] aloud with a speech model.
///
/// [voice] and [format] are names that the provider knows, and [speed] is 1 for
/// the normal speed. What is left out is the provider's choice.
///
/// A failed request is not tried again. Throws an [AiNoSpeechGeneratedError]
/// when the provider returns no audio. [timeout] ends the call with a
/// `TimeoutException`, and [abortSignal] with an [AiOperationCancelledError].
Future<GenerateSpeechResult> generateSpeech({
  required SpeechModelV1 model,
  required String text,
  String? voice,
  String? format,
  double? speed,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  final result = await runOperation(
    abortSignal: abortSignal,
    timeout: timeout,
    operation: (signal) => model.doGenerate(
      SpeechModelV1CallOptions(
        text: text,
        voice: voice,
        format: format,
        speed: speed,
        headers: headers,
        providerOptions: providerOptions,
        abortSignal: signal,
      ),
    ),
  );
  if (result.audio.isEmpty) {
    throw const AiNoSpeechGeneratedError(message: 'No speech was generated.');
  }
  return GenerateSpeechResult(audio: result.audio, mediaType: result.mediaType);
}
