import 'dart:async';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'shared/embedding_validation.dart';
import '../tools/tool.dart';
import 'cancellation.dart';
import 'shared/operation_scope.dart';

/// What [embedMany] returns.
class EmbedManyResult<VALUE> {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const EmbedManyResult({required this.embeddings, this.usage});

  /// One entry for each input value, in the order of the input.
  final List<EmbedManyEntry<VALUE>> embeddings;

  /// The tokens of all requests together, or null when the provider did not
  /// report them.
  final EmbeddingModelV2Usage? usage;
}

/// One value of an [EmbedManyResult] and its vector.
class EmbedManyEntry<VALUE> {
  /// Creates an entry. The SDK makes these; create one yourself only in a test.
  const EmbedManyEntry({required this.value, required this.embedding});

  /// The value that was embedded.
  final VALUE value;

  /// The vector. All entries of a result have the same length.
  final List<double> embedding;
}

/// Turns many values into vectors, with as few requests as the provider allows.
///
/// ```dart
/// final result = await embedMany(
///   model: embeddingModel,
///   values: ['Hello', 'World', 'Dart'],
/// );
/// for (final entry in result.embeddings) {
///   print('${entry.value}: ${entry.embedding.length} dimensions');
/// }
/// ```
///
/// [maxEmbeddingsPerCall] makes the requests smaller. The provider's own limit
/// counts when it is lower. [maxParallelCalls] is how many requests run at the
/// same time. It is 1 by default, and stays 1 for a model that does not support
/// more.
///
/// An empty list of [values] sends nothing. When one request fails, the whole
/// call fails, and no request is tried again.
Future<EmbedManyResult<VALUE>> embedMany<VALUE>({
  required EmbeddingModelV2<VALUE> model,
  required List<VALUE> values,
  int? maxParallelCalls,
  int? maxEmbeddingsPerCall,
  Map<String, String>? headers,
  ProviderOptions? providerOptions,
  Duration? timeout,
  CancellationToken? abortSignal,
}) async {
  if (maxParallelCalls != null && maxParallelCalls < 1) {
    throw ArgumentError.value(
      maxParallelCalls,
      'maxParallelCalls',
      'must be greater than zero.',
    );
  }
  final providerLimit = model.maxEmbeddingsPerCall;
  for (final limit in [maxEmbeddingsPerCall, providerLimit]) {
    if (limit != null && limit < 1) {
      throw ArgumentError.value(
        limit,
        'maxEmbeddingsPerCall',
        'must be positive.',
      );
    }
  }
  throwIfCancelled(abortSignal);
  if (values.isEmpty) {
    return const EmbedManyResult(embeddings: [], usage: null);
  }
  var batchSize = maxEmbeddingsPerCall ?? providerLimit ?? values.length;
  if (providerLimit != null && providerLimit < batchSize) {
    batchSize = providerLimit;
  }
  final concurrency = model.supportsParallelCalls ? maxParallelCalls ?? 1 : 1;
  int? dimensions;
  final scope = OperationScope(abortSignal: abortSignal, timeout: timeout);
  try {
    Future<EmbeddingModelV2GenerateResult<VALUE>> doEmbed(List<VALUE> chunk) =>
        scope.run(() async {
          final result = await model.doEmbed(
            EmbeddingModelV2CallOptions<VALUE>(
              values: chunk,
              headers: headers,
              providerOptions: providerOptions,
              abortSignal: scope.signal,
            ),
          );
          dimensions = validateEmbeddings(
            result,
            chunk,
            dimensions: dimensions,
          );
          return result;
        }, raceCancellation: true);

    final chunks = <List<VALUE>>[];
    for (var i = 0; i < values.length; i += batchSize) {
      final end = i + batchSize < values.length ? i + batchSize : values.length;
      chunks.add(values.sublist(i, end));
    }
    final results = List<EmbeddingModelV2GenerateResult<VALUE>?>.filled(
      chunks.length,
      null,
    );
    var next = 0;
    var failed = false;
    Future<void> worker() async {
      while (!failed && next < chunks.length) {
        final index = next++;
        try {
          results[index] = await doEmbed(chunks[index]);
        } catch (_) {
          failed = true;
          rethrow;
        }
      }
    }

    final workerCount = concurrency < chunks.length
        ? concurrency
        : chunks.length;
    await Future.wait(
      List.generate(workerCount, (_) => worker()),
      eagerError: true,
    );

    final allEntries = <EmbedManyEntry<VALUE>>[];
    int? totalInputTokens;
    var hasUsage = false;
    for (final completed in results) {
      final result = completed!;
      allEntries.addAll(
        result.embeddings.map(
          (entry) =>
              EmbedManyEntry(value: entry.value, embedding: entry.embedding),
        ),
      );
      if (result.usage case final usage?) {
        hasUsage = true;
        if (usage.tokens case final tokens?) {
          totalInputTokens = (totalInputTokens ?? 0) + tokens;
        }
      }
    }
    return EmbedManyResult<VALUE>(
      embeddings: allEntries,
      usage: hasUsage ? EmbeddingModelV2Usage(tokens: totalInputTokens) : null,
    );
  } finally {
    scope.close();
  }
}
