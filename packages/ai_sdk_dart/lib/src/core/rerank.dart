import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../tools/tool.dart';
import 'shared/operation_scope.dart';

/// What [rerank] returns.
class RerankResult {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const RerankResult({required this.documents});

  /// The documents in the provider's order, which has the best match first.
  /// With `topN`, only that many.
  final List<RankedDocument> documents;

  /// The best match. Throws a [StateError] when [documents] is empty.
  RankedDocument get document => documents.first;
}

/// One document of a [RerankResult].
class RankedDocument {
  /// Creates an entry. The SDK makes these; create one yourself only in a test.
  const RankedDocument({
    required this.index,
    required this.document,
    required this.relevanceScore,
  });

  /// The place of the document in the list that you gave to [rerank].
  final int index;

  /// The document text.
  final String document;

  /// How well the document fits the query. Higher is better. The scale is the
  /// provider's own, so do not compare scores of two models.
  final double relevanceScore;
}

/// Sorts [documents] by how well they answer [query].
///
/// ```dart
/// final result = await rerank(
///   model: cohere.rerank('rerank-v5.0-fast'),
///   query: 'What is the capital of France?',
///   documents: ['Berlin is in Germany.', 'Paris is the capital of France.'],
/// );
/// print(result.document.document); // Paris is the capital of France.
/// ```
///
/// [topN] returns only the best ones. A failed request is not tried again.
Future<RerankResult> rerank({
  required RerankModelV1 model,
  required String query,
  required List<String> documents,
  int? topN,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  final result = await runOperation(
    abortSignal: abortSignal,
    timeout: timeout,
    operation: (signal) => model.doRerank(
      RerankModelV1CallOptions(
        query: query,
        documents: documents,
        topN: topN,
        headers: headers,
        providerOptions: providerOptions,
        abortSignal: signal,
      ),
    ),
  );

  return RerankResult(
    documents: result.documents
        .map(
          (d) => RankedDocument(
            index: d.index,
            document: d.document,
            relevanceScore: d.relevanceScore,
          ),
        )
        .toList(),
  );
}
