import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// A registry mapping `'provider:modelId'` strings to model factories.
///
/// Supports six model types: language, embedding, image, speech,
/// transcription, and rerank. Modeled after the JS SDK's
/// `createProviderRegistry()`.
///
/// ```dart
/// final registry = createProviderRegistry({
///   'openai': RegistrableProvider(
///     languageModelFactory: openai.responses,
///     embeddingModelFactory: openai.embedding,
///     imageModelFactory: openai.image,
///   ),
/// });
///
/// final model  = registry.languageModel('openai:gpt-6-luna');
/// final embed  = registry.textEmbeddingModel('openai:text-embedding-3-small');
/// final image  = registry.imageModel('openai:gpt-image-2.6-flare');
/// ```
class ProviderRegistry {
  ProviderRegistry._(this._providers);

  final Map<String, _ProviderLike> _providers;

  /// Resolve a language model by `'provider:modelId'`.
  LanguageModelV4 languageModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).languageModel(modelId);
  }

  /// Resolve an embedding model by `'provider:modelId'`.
  EmbeddingModelV2<String> textEmbeddingModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).textEmbeddingModel(modelId);
  }

  /// Resolve a rerank model by `'provider:modelId'`.
  RerankModelV1 rerankModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).rerankModel(modelId);
  }

  /// Resolve an image model by `'provider:modelId'`.
  ImageModelV3 imageModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).imageModel(modelId);
  }

  /// Resolve a speech model by `'provider:modelId'`.
  SpeechModelV1 speechModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).speechModel(modelId);
  }

  /// Resolve a transcription model by `'provider:modelId'`.
  TranscriptionModelV1 transcriptionModel(String id) {
    final (provider, modelId) = _splitId(id);
    return _resolve(provider).transcriptionModel(modelId);
  }

  _ProviderLike _resolve(String provider) {
    final p = _providers[provider];
    if (p == null) {
      throw ArgumentError(
        'No provider registered for "$provider". '
        'Available: ${_providers.keys.join(', ')}',
      );
    }
    return p;
  }

  (String, String) _splitId(String id) {
    final idx = id.indexOf(':');
    if (idx < 0) {
      throw ArgumentError(
        'Provider registry id must be in the form "provider:modelId", '
        'got "$id".',
      );
    }
    return (id.substring(0, idx), id.substring(idx + 1));
  }
}

abstract interface class _ProviderLike {
  LanguageModelV4 languageModel(String modelId);
  EmbeddingModelV2<String> textEmbeddingModel(String modelId);
  RerankModelV1 rerankModel(String modelId);
  ImageModelV3 imageModel(String modelId);
  SpeechModelV1 speechModel(String modelId);
  TranscriptionModelV1 transcriptionModel(String modelId);
}

class _CallableProvider implements _ProviderLike {
  const _CallableProvider({
    required this.languageModelFactory,
    this.embeddingModelFactory,
    this.rerankModelFactory,
    this.imageModelFactory,
    this.speechModelFactory,
    this.transcriptionModelFactory,
  });

  final LanguageModelV4 Function(String) languageModelFactory;
  final EmbeddingModelV2<String> Function(String)? embeddingModelFactory;
  final RerankModelV1 Function(String)? rerankModelFactory;
  final ImageModelV3 Function(String)? imageModelFactory;
  final SpeechModelV1 Function(String)? speechModelFactory;
  final TranscriptionModelV1 Function(String)? transcriptionModelFactory;

  @override
  LanguageModelV4 languageModel(String modelId) =>
      languageModelFactory(modelId);

  @override
  EmbeddingModelV2<String> textEmbeddingModel(String modelId) {
    if (embeddingModelFactory == null) {
      throw UnsupportedError(
        'This provider does not expose an embeddingModelFactory.',
      );
    }
    return embeddingModelFactory!(modelId);
  }

  @override
  RerankModelV1 rerankModel(String modelId) {
    if (rerankModelFactory == null) {
      throw UnsupportedError(
        'This provider does not expose a rerankModelFactory.',
      );
    }
    return rerankModelFactory!(modelId);
  }

  @override
  ImageModelV3 imageModel(String modelId) {
    if (imageModelFactory == null) {
      throw UnsupportedError(
        'This provider does not expose an imageModelFactory.',
      );
    }
    return imageModelFactory!(modelId);
  }

  @override
  SpeechModelV1 speechModel(String modelId) {
    if (speechModelFactory == null) {
      throw UnsupportedError(
        'This provider does not expose a speechModelFactory.',
      );
    }
    return speechModelFactory!(modelId);
  }

  @override
  TranscriptionModelV1 transcriptionModel(String modelId) {
    if (transcriptionModelFactory == null) {
      throw UnsupportedError(
        'This provider does not expose a transcriptionModelFactory.',
      );
    }
    return transcriptionModelFactory!(modelId);
  }
}

/// Creates a [ProviderRegistry] from a map of provider name → [RegistrableProvider].
///
/// Supports six model types: language, embedding, image, speech,
/// transcription, and rerank. Only [languageModelFactory] is required; all
/// other factories are optional.
///
/// Example:
/// ```dart
/// final registry = createProviderRegistry({
///   'openai': RegistrableProvider(
///     languageModelFactory: openai.responses,
///     embeddingModelFactory: openai.embedding,
///     imageModelFactory: openai.image,
///     speechModelFactory: openai.speech,
///     transcriptionModelFactory: openai.transcription,
///   ),
/// });
/// ```
ProviderRegistry createProviderRegistry(
  Map<String, RegistrableProvider> providers,
) {
  return ProviderRegistry._(
    providers.map(
      (name, provider) => MapEntry(
        name,
        _CallableProvider(
          languageModelFactory: provider.languageModelFactory,
          embeddingModelFactory: provider.embeddingModelFactory,
          rerankModelFactory: provider.rerankModelFactory,
          imageModelFactory: provider.imageModelFactory,
          speechModelFactory: provider.speechModelFactory,
          transcriptionModelFactory: provider.transcriptionModelFactory,
        ),
      ),
    ),
  );
}

/// Describes a provider that can be registered in a [ProviderRegistry].
///
/// [languageModelFactory] is required. Embedding, image, speech,
/// transcription, and rerank factories are optional; calling the
/// corresponding [ProviderRegistry] method on a provider that lacks the
/// factory throws [UnsupportedError].
class RegistrableProvider {
  const RegistrableProvider({
    required this.languageModelFactory,
    this.embeddingModelFactory,
    this.rerankModelFactory,
    this.imageModelFactory,
    this.speechModelFactory,
    this.transcriptionModelFactory,
  });

  final LanguageModelV4 Function(String modelId) languageModelFactory;
  final EmbeddingModelV2<String> Function(String modelId)?
  embeddingModelFactory;
  final RerankModelV1 Function(String modelId)? rerankModelFactory;
  final ImageModelV3 Function(String modelId)? imageModelFactory;
  final SpeechModelV1 Function(String modelId)? speechModelFactory;
  final TranscriptionModelV1 Function(String modelId)?
  transcriptionModelFactory;
}
