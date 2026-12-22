/// Cohere provider for the AI SDK Dart.
///
/// Supports language model generation, embedding, and reranking.
///
/// ```dart
/// import 'package:ai_sdk_cohere/ai_sdk_cohere.dart';
///
/// final model = cohere('command-a-plus-05-2026');
/// final embedder = cohere.embedding('embed-v4.0');
/// final ranker = cohere.rerank('rerank-v5.0-fast');
/// ```
library;

export 'src/cohere_provider.dart';
