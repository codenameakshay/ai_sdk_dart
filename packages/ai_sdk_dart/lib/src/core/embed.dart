import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'shared/embedding_validation.dart';
import '../tools/tool.dart';
import 'shared/operation_scope.dart';

/// What [embed] returns.
class EmbedResult<VALUE> {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const EmbedResult({required this.value, required this.embedding, this.usage});

  /// The value that was embedded.
  final VALUE value;

  /// The vector. Its length depends on the model.
  final List<double> embedding;

  /// The tokens that were used, or null when the provider did not report them.
  final EmbeddingModelV2Usage? usage;
}

/// Turns one value into a vector, for search by meaning.
///
/// ```dart
/// final result = await embed(model: embeddingModel, value: 'Hello, world!');
/// print(result.embedding.length);
/// ```
///
/// Compare two vectors of the same model with [cosineSimilarity]. For many
/// values, [embedMany] needs fewer requests.
///
/// A failed request is not tried again. Throws an
/// [AiInvalidEmbeddingResponseError] when the provider's vector is empty or not
/// finite. [timeout] ends the call with a `TimeoutException`, and [abortSignal]
/// with an [AiOperationCancelledError].
Future<EmbedResult<VALUE>> embed<VALUE>({
  required EmbeddingModelV2<VALUE> model,
  required VALUE value,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  final result = await runOperation(
    abortSignal: abortSignal,
    timeout: timeout,
    operation: (signal) async {
      final response = await model.doEmbed(
        EmbeddingModelV2CallOptions(
          values: [value],
          headers: headers,
          providerOptions: providerOptions,
          abortSignal: signal,
        ),
      );
      validateEmbeddings(response, [value]);
      return response;
    },
  );

  final first = result.embeddings.first;
  return EmbedResult<VALUE>(
    value: first.value,
    embedding: first.embedding,
    usage: result.usage,
  );
}
