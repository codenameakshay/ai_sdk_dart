import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Finds models by an id such as `openai:gpt-6-luna`, for example from a
/// settings file.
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
/// final model = registry.languageModel('openai:gpt-6-luna');
/// final embed = registry.textEmbeddingModel('openai:text-embedding-3-small');
/// final image = registry.imageModel('openai:gpt-image-2.6-flare');
/// ```
///
/// Each method throws an [ArgumentError] when the id has no colon or its
/// provider is not registered, and an [UnsupportedError] when the provider has
/// no factory for that kind of model. The registry does not check that the
/// model exists.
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

/// Creates a [ProviderRegistry] from provider names and their factories.
///
/// A name must not contain a colon, because the first colon of an id ends the
/// name. See [ProviderRegistry] for an example.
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
  /// Creates an entry for [createProviderRegistry].
  const RegistrableProvider({
    required this.languageModelFactory,
    this.embeddingModelFactory,
    this.rerankModelFactory,
    this.imageModelFactory,
    this.speechModelFactory,
    this.transcriptionModelFactory,
  });

  /// Makes a language model from the part of the id after the first colon.
  /// Called for each lookup.
  final LanguageModelV4 Function(String modelId) languageModelFactory;

  /// Makes an embedding model, or null when the provider has none.
  final EmbeddingModelV2<String> Function(String modelId)?
  embeddingModelFactory;

  /// Makes a rerank model, or null when the provider has none.
  final RerankModelV1 Function(String modelId)? rerankModelFactory;

  /// Makes an image model, or null when the provider has none.
  final ImageModelV3 Function(String modelId)? imageModelFactory;

  /// Makes a speech model, or null when the provider has none.
  final SpeechModelV1 Function(String modelId)? speechModelFactory;

  /// Makes a transcription model, or null when the provider has none.
  final TranscriptionModelV1 Function(String modelId)?
  transcriptionModelFactory;
}
