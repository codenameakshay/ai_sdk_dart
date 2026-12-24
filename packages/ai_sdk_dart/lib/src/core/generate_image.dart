import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../tools/tool.dart';
import 'shared/operation_scope.dart';

/// What [generateImage] returns.
class GenerateImageResult {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const GenerateImageResult({required this.images, this.usage});

  /// The images. [generateImage] returns at least one.
  final List<GeneratedImage> images;

  /// How many images the provider counted, or null when it did not report it.
  final ImageModelV3Usage? usage;

  /// The first image. Throws an [AiNoImageGeneratedError] when [images] is
  /// empty.
  GeneratedImage get image {
    if (images.isEmpty) {
      throw const AiNoImageGeneratedError(message: 'No image was generated.');
    }
    return images.first;
  }
}

/// Makes images from a text.
///
/// ```dart
/// final result = await generateImage(
///   model: imageModel,
///   prompt: 'A sunset over the ocean',
/// );
/// await File('sunset.png').writeAsBytes(result.image.bytes);
/// ```
///
/// [n] is the number of images, [size] a text such as `1024x1024`, and
/// [aspectRatio] one such as `16:9`. Which of them count depends on the model.
///
/// A failed request is not tried again. Throws an [AiNoImageGeneratedError]
/// when the provider returns no image. [timeout] ends the call with a
/// `TimeoutException`, and [abortSignal] with an [AiOperationCancelledError].
Future<GenerateImageResult> generateImage({
  required ImageModelV3 model,
  required String prompt,
  int? n,
  String? size,
  String? aspectRatio,
  int? seed,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  final result = await runOperation(
    abortSignal: abortSignal,
    timeout: timeout,
    operation: (signal) => model.doGenerate(
      ImageModelV3CallOptions(
        prompt: prompt,
        n: n,
        size: size,
        aspectRatio: aspectRatio,
        seed: seed,
        headers: headers,
        providerOptions: providerOptions,
        abortSignal: signal,
      ),
    ),
  );

  if (result.images.isEmpty) {
    throw const AiNoImageGeneratedError(message: 'No image was generated.');
  }

  return GenerateImageResult(images: result.images, usage: result.usage);
}

/// Decodes a base64-encoded image string to raw bytes.
Uint8List decodeBase64Image(String base64) {
  return base64Decode(base64);
}
