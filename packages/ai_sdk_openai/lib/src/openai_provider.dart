import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_openai_compatible/ai_sdk_openai_compatible.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

import 'openai_model_limits.dart';
import 'openai_responses_language_model.dart';
import 'openai_files.dart';
import 'openai_batch.dart';

const _defaultBaseUrl = 'https://api.openai.com/v1';

/// OpenAI provider for language models, embeddings, images, speech, and transcription.
///
/// Use [responses] for the Responses API or [call] for Chat Completions.
/// [embedding], [image], [speech], and [transcription] provide the other model
/// APIs.
///
/// [responses] sends OpenAI Responses API requests. Use it for the GPT-6
/// models (`gpt-6-luna`, `gpt-6.2-sol`, `gpt-6.3-astra`). [call] and [chat]
/// send Chat Completions requests, where GPT-6 models call tools only without
/// reasoning, or not at all.
///
/// Both drop or map the settings that an OpenAI reasoning model rejects, such
/// as `temperature`, and add a warning to the result for each one. This is
/// decided from the model id. To send a value anyway, put it in
/// `providerOptions['openai']` under its API name.
///
/// Example:
/// ```dart
/// final model = openai.responses('gpt-6-luna');
/// final result = await generateText(model: model, prompt: 'Hello');
/// ```
class OpenAIProvider {
  OpenAIProvider({
    this.apiKey,
    this.baseUrl,
    CredentialProvider? credentialProvider,
    Dio? client,
  }) : _credentialProvider =
           credentialProvider ??
           (() => apiKey ?? const String.fromEnvironment('OPENAI_API_KEY')),
       _client = client ?? _openAiDio(baseUrl: baseUrl),
       _ownsClient = client == null;

  /// API key (defaults to `OPENAI_API_KEY` environment variable).
  final String? apiKey;

  /// Base URL (defaults to `https://api.openai.com/v1`).
  final String? baseUrl;

  final CredentialProvider _credentialProvider;
  final Dio _client;
  final bool _ownsClient;

  String get _resolvedBaseUrl =>
      baseUrl ??
      (_client.options.baseUrl.isNotEmpty
          ? _client.options.baseUrl
          : _defaultBaseUrl);

  Future<Map<String, String>> _headers() async {
    final key = await _credentialProvider();
    return {if (key != null && key.isNotEmpty) 'Authorization': 'Bearer $key'};
  }

  void dispose({bool force = true}) {
    if (_ownsClient) {
      _client.close(force: force);
    }
  }

  /// Returns a language model for the given [modelId].
  ///
  /// Sends Chat Completions requests. Use [responses] for the GPT-6 models: on
  /// this path `gpt-6-luna` and `gpt-6-sol` call tools only with reasoning
  /// turned off (which this package sets for models that accept `none`), and
  /// OpenAI documents the Responses API as required for tool calling on the
  /// other GPT-6 models. A GPT-6 or later [modelId] adds a
  /// [LanguageModelV4CompatibilityWarning] to every result.
  ///
  /// Built on the shared `ai_sdk_openai_compatible` base; OpenAI-specific
  /// `reasoning_effort` / `reasoning_summary` and pass-through provider options
  /// are injected via the config's `extraBody` hook.
  LanguageModelV4 call(String modelId) => _OpenAIChatLanguageModel(
    modelId: modelId,
    config: OpenAICompatibleConfig(
      provider: 'openai',
      baseUrl: baseUrl ?? _defaultBaseUrl,
      headers: _headers,
      client: _client,
      extraBody: _openAiExtraBody,
      warnings: isGpt6OrLater(modelId) ? _gpt6ChatWarnings : const [],
    ),
  );

  /// Returns a model backed by the OpenAI Responses API.
  ///
  /// Use this for the GPT-6 models (`gpt-6-luna`, `gpt-6.2-sol`,
  /// `gpt-6.3-astra`) and for hosted tools.
  LanguageModelV4 responses(String modelId) => OpenAIResponsesLanguageModel(
    modelId: modelId,
    baseUrl: baseUrl ?? _defaultBaseUrl,
    headers: _headers,
    client: _client,
  );

  /// Returns explicit file lifecycle operations for OpenAI file references.
  OpenAIFiles files() => OpenAIFiles(
    client: _client,
    headers: _headers,
    baseUrl: baseUrl ?? _defaultBaseUrl,
  );

  OpenAIBatches batches() => OpenAIBatches(
    client: _client,
    headers: _headers,
    baseUrl: baseUrl ?? _defaultBaseUrl,
    files: files(),
  );

  /// Explicit Chat Completions escape hatch.
  LanguageModelV4 chat(String modelId) => call(modelId);

  /// Returns an embedding model for the given [modelId].
  EmbeddingModelV2<String> embedding(String modelId) => _OpenAIEmbeddingModel(
    modelId: modelId,
    client: _client,
    headers: _headers,
    baseUrl: _resolvedBaseUrl,
  );

  /// Returns an image generation model for the given [modelId], such as
  /// `gpt-image-2.6-flare` or `gpt-image-2.6-sunburst`.
  ///
  /// `size` takes `auto` or `WIDTHxHEIGHT`. Pass `quality`, `background`,
  /// `output_format` and other API fields in `providerOptions['openai']`. Each
  /// image's media type follows the format that the API reports.
  ///
  /// This model only generates images. It ignores input images, a mask,
  /// `aspectRatio` and `seed`, and adds a warning to the model result for each.
  ///
  /// OpenAI's image models reject `response_format`, so it is not sent to
  /// OpenAI. A server at another [baseUrl] gets `b64_json` unless [modelId]
  /// starts with `gpt-image`. To leave it out there too, set
  /// `response_format` to null in the provider options.
  ImageModelV3 image(String modelId) => _OpenAIImageModel(
    modelId: modelId,
    client: _client,
    headers: _headers,
    baseUrl: _resolvedBaseUrl,
  );

  /// Returns a speech (text-to-speech) model for the given [modelId], which
  /// must run on `/v1/audio/speech`.
  ///
  /// **OpenAI retires every model on that endpoint on January 6, 2027**:
  /// `gpt-4o-mini-tts`, `tts-1` and `tts-1-hd`. The replacement that OpenAI
  /// names, `gpt-realtime-2.1-mini`, runs only on the Realtime API, which this
  /// method does not support. After that date, connect to the Realtime API
  /// directly or pass another provider's [SpeechModelV1] to `generateSpeech`.
  /// See https://developers.openai.com/api/docs/deprecations.
  ///
  /// OpenAI requires a voice, so `alloy` is sent to it when none is set.
  ///
  /// Throws an [AiApiCallError] when the API rejects the request. If the API
  /// does not know the model, the message also explains the retirement.
  SpeechModelV1 speech(String modelId) => _OpenAISpeechModel(
    modelId: modelId,
    client: _client,
    headers: _headers,
    baseUrl: _resolvedBaseUrl,
  );

  /// Returns a transcription (speech-to-text) model for the given [modelId].
  ///
  /// Use `gpt-transcribe`. OpenAI retires `gpt-4o-mini-transcribe-2025-03-20`
  /// on January 20, 2027, and `whisper-1` and the remaining
  /// `gpt-4o-*transcribe*` models on February 26, 2027.
  ///
  /// `language` is sent as `languages` to the models that take a list. To hint
  /// at several languages, set `languages` in `providerOptions['openai']`,
  /// which also takes `keywords` and other API fields. The response format is
  /// always `json`, so timestamps and speaker labels are not available.
  ///
  /// Throws an [AiApiCallError] when the API rejects the request.
  TranscriptionModelV1 transcription(String modelId) =>
      _OpenAITranscriptionModel(
        modelId: modelId,
        client: _client,
        headers: _headers,
        baseUrl: _resolvedBaseUrl,
      );
}

const _gpt6ChatWarnings = [
  LanguageModelV4CompatibilityWarning(
    feature: 'chat-completions',
    details:
        'GPT-6 and later models call tools on Chat Completions only without '
        'reasoning, or not at all. Use openai.responses(modelId) instead.',
  ),
];

/// Default OpenAI provider instance, e.g. `openai.responses('gpt-6-luna')`
/// or `openai('gpt-5.4-mini')` for Chat Completions. Reads the API key from the
/// `OPENAI_API_KEY` environment variable unless an [OpenAIProvider] is
/// constructed explicitly.
final openai = OpenAIProvider();

/// Chat Completions model that first fits each call to what the model accepts.
class _OpenAIChatLanguageModel extends OpenAICompatibleChatLanguageModel {
  const _OpenAIChatLanguageModel({
    required super.config,
    required super.modelId,
  });

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => _send(options, (model, fitted) => model.doGenerate(fitted));

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) => _send(options, (model, fitted) => model.doStream(fitted));

  Future<T> _send<T>(
    LanguageModelV4CallOptions options,
    Future<T> Function(
      OpenAICompatibleChatLanguageModel model,
      LanguageModelV4CallOptions fitted,
    )
    call,
  ) async {
    final fitted = fitOpenAiOptions(modelId, options, chat: true);
    final (_, summary, _) = _extractReasoningOptions(
      options.providerOptions?['openai'],
    );
    // OpenAI's Chat Completions has no such field; a gateway may accept it.
    final dropSummary = summary != null && isOpenAiHost(config.baseUrl);
    final model = OpenAICompatibleChatLanguageModel(
      modelId: modelId,
      config: OpenAICompatibleConfig(
        provider: config.provider,
        baseUrl: config.baseUrl,
        headers: config.headers,
        client: config.client,
        extraBody: dropSummary
            ? (options) =>
                  {...?config.extraBody?.call(options)}
                    ..remove('reasoning_summary')
            : config.extraBody,
        warnings: [
          ...config.warnings,
          ...fitted.warnings,
          if (options.topK != null)
            const LanguageModelV4UnsupportedWarning(feature: 'topK'),
          if (dropSummary)
            const LanguageModelV4UnsupportedWarning(
              feature: 'reasoningSummary',
              details: 'Only the Responses API returns reasoning summaries.',
            ),
        ],
      ),
    );
    try {
      return await call(model, fitted.options);
    } on AiApiCallError catch (error) {
      throw error.message.contains('v1/responses')
          ? withHint(
              error,
              "In this package, that is openai.responses('$modelId').",
            )
          : withMissingModelHint(error, missingLanguageModelHint);
    }
  }
}

/// Builds the OpenAI-specific request-body additions for the shared base's
/// `extraBody` hook: reasoning_effort / reasoning_summary (accepting both
/// camelCase and snake_case keys) plus any other pass-through provider options.
Map<String, dynamic>? _openAiExtraBody(LanguageModelV4CallOptions options) {
  final po = options.providerOptions?['openai'];
  final (reasoningEffort, reasoningSummary, cleanedPo) =
      _extractReasoningOptions(po);
  final standardReasoning = switch (options.reasoning) {
    LanguageModelV4Reasoning.providerDefault => null,
    LanguageModelV4Reasoning.none => 'none',
    LanguageModelV4Reasoning.minimal => 'minimal',
    LanguageModelV4Reasoning.low => 'low',
    LanguageModelV4Reasoning.medium => 'medium',
    LanguageModelV4Reasoning.high => 'high',
    LanguageModelV4Reasoning.xhigh => 'xhigh',
  };
  final out = <String, dynamic>{
    'reasoning_effort': ?reasoningEffort ?? standardReasoning,
    'reasoning_summary': ?reasoningSummary,
    ...?cleanedPo,
  };
  return out.isEmpty ? null : out;
}

class _OpenAIEmbeddingModel implements EmbeddingModelV2<String> {
  @override
  int? get maxEmbeddingsPerCall => 2048;

  @override
  bool get supportsParallelCalls => true;

  _OpenAIEmbeddingModel({
    required this.modelId,
    required this.client,
    required this.headers,
    required this.baseUrl,
  });

  @override
  final String modelId;
  final Dio client;
  final RequestHeadersProvider headers;
  final String baseUrl;

  @override
  String get provider => 'openai';

  @override
  String get specificationVersion => 'v2';

  @override
  Future<EmbeddingModelV2GenerateResult<String>> doEmbed(
    EmbeddingModelV2CallOptions<String> options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedHeaders = await cancellation.run(headers);
    final providerOptions = options.providerOptions != null
        ? options.providerOptions![provider]
        : null;
    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        providerEndpoint(baseUrl, '/embeddings'),
        data: {'model': modelId, 'input': options.values, ...?providerOptions},
        options: Options(headers: {...?options.headers, ...resolvedHeaders}),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw await apiErrorFromDioException(e, provider: provider);
    }
    await cancellation.dispose();

    final data = response.data;
    if (data == null) {
      throw _invalidResponse(response);
    }
    try {
      return parseOpenAiEmbeddings(data, options.values);
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }
}

class _OpenAIImageModel implements ImageModelV3 {
  _OpenAIImageModel({
    required this.modelId,
    required this.client,
    required this.headers,
    required this.baseUrl,
  });

  @override
  final String modelId;
  final Dio client;
  final RequestHeadersProvider headers;
  final String baseUrl;

  @override
  String get provider => 'openai';

  @override
  String get specificationVersion => 'v3';

  @override
  Future<ImageModelV3GenerateResult> doGenerate(
    ImageModelV3CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedHeaders = await cancellation.run(headers);
    final providerOptions = options.providerOptions != null
        ? options.providerOptions![provider]
        : null;
    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        providerEndpoint(baseUrl, '/images/generations'),
        data: {
          'model': modelId,
          'prompt': options.prompt ?? options.promptObject?.text ?? '',
          if (options.n != null) 'n': options.n,
          if (options.size != null) 'size': options.size,
          // Every current OpenAI image model returns base64 and rejects
          // `response_format`. A compatible server may default to a URL.
          if (!isOpenAiHost(baseUrl) && !modelId.startsWith('gpt-image'))
            'response_format': 'b64_json',
          ...?providerOptions,
        }..removeWhere((key, value) => value == null),
        options: Options(headers: {...?options.headers, ...resolvedHeaders}),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        'If OpenAI has retired this model, use a current one such as '
        'gpt-image-2.6-flare. The dall-e and gpt-image-1 models are shut down.',
      );
    }
    await cancellation.dispose();

    final data = response.data;
    if (data == null) {
      throw _invalidResponse(response);
    }
    try {
      final imagesData = data['data'];
      if (imagesData != null && imagesData is! List) {
        throw const FormatException('The image data field is not a list.');
      }
      final imageRows = (imagesData as List?) ?? const [];
      final format = data['output_format'] ?? providerOptions?['output_format'];
      final mediaType = switch (format) {
        'jpeg' || 'webp' || 'gif' => 'image/$format',
        'svg' => 'image/svg+xml',
        _ => 'image/png',
      };
      final input = options.promptObject;
      final images = <GeneratedImage>[];
      for (final item in imageRows) {
        if (item is! Map) {
          throw const FormatException('An image item is malformed.');
        }
        final b64 = item['b64_json'];
        if (b64 != null && b64 is! String) {
          throw const FormatException('An image base64 field is malformed.');
        }
        if (b64 is! String || b64.isEmpty) continue;
        images.add(
          GeneratedImage(
            bytes: Uint8List.fromList(base64Decode(b64)),
            mediaType: mediaType,
          ),
        );
      }

      return ImageModelV3GenerateResult(
        images: images,
        usage: ImageModelV3Usage(imagesGenerated: images.length),
        warnings: [
          if (options.aspectRatio != null)
            'aspectRatio is not supported. Use size instead.',
          if (options.seed != null) 'seed is not supported.',
          if (input != null && (input.images.isNotEmpty || input.mask != null))
            'Input images and masks are not supported and were ignored.',
        ],
        responses: [
          ImageModelV3ResponseMetadata(
            timestamp: DateTime.now().toUtc(),
            modelId: modelId,
          ),
        ],
      );
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }
}

Dio _openAiDio({String? baseUrl}) => createProviderDio(
  baseUrl: baseUrl ?? _defaultBaseUrl,
  headers: {'Content-Type': 'application/json'},
);

class _OpenAISpeechModel implements SpeechModelV1 {
  _OpenAISpeechModel({
    required this.modelId,
    required this.client,
    required this.headers,
    required this.baseUrl,
  });

  @override
  final String modelId;
  final Dio client;
  final RequestHeadersProvider headers;
  final String baseUrl;

  @override
  String get provider => 'openai';

  @override
  String get specificationVersion => 'v1';

  @override
  Future<SpeechModelV1GenerateResult> doGenerate(
    SpeechModelV1CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedHeaders = await cancellation.run(headers);
    final providerOptions = options.providerOptions?['openai'];
    final requestBody = {
      'model': modelId,
      'input': options.text,
      'voice': ?options.voice ?? (isOpenAiHost(baseUrl) ? 'alloy' : null),
      if (options.format != null) 'response_format': options.format,
      if (options.speed != null) 'speed': options.speed,
      ...?providerOptions,
    };
    final Response<Uint8List> response;
    try {
      response = await client.post<Uint8List>(
        providerEndpoint(baseUrl, '/audio/speech'),
        data: requestBody,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {...?options.headers, ...resolvedHeaders},
        ),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        'If OpenAI has retired this model, no OpenAI model replaces it on '
        'this endpoint: all of them shut down on January 6, 2027. The '
        'replacement, gpt-realtime-2.1-mini, needs the Realtime API, which '
        "openai.speech does not support. Use the Realtime API directly or "
        "another provider's speech model. See "
        'https://developers.openai.com/api/docs/deprecations.',
      );
    }
    await cancellation.dispose();
    if (response.data == null) {
      throw _invalidResponse(response);
    }
    final contentType = response.headers.value('content-type') ?? 'audio/mpeg';
    final mediaType = contentType.split(';').first.trim();
    return SpeechModelV1GenerateResult(
      audio: response.data ?? Uint8List(0),
      mediaType: mediaType,
    );
  }
}

class _OpenAITranscriptionModel implements TranscriptionModelV1 {
  _OpenAITranscriptionModel({
    required this.modelId,
    required this.client,
    required this.headers,
    required this.baseUrl,
  });

  @override
  final String modelId;
  final Dio client;
  final RequestHeadersProvider headers;
  final String baseUrl;

  @override
  String get provider => 'openai';

  @override
  String get specificationVersion => 'v1';

  @override
  Future<TranscriptionModelV1GenerateResult> doGenerate(
    TranscriptionModelV1CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedHeaders = await cancellation.run(headers);
    final providerOptions = options.providerOptions?['openai'];
    bool hasValue(Object? value) =>
        value is List ? value.isNotEmpty : value != null;
    // The API rejects a request with both `language` and `languages`.
    final hasLanguages =
        hasValue(providerOptions?['languages']) ||
        hasValue(providerOptions?['languages[]']);
    final Response<Map<String, dynamic>> response;
    try {
      final formData = FormData.fromMap({
        // The API reads arrays from repeated `name[]` fields.
        for (final MapEntry(:key, :value)
            in (providerOptions ?? const <String, dynamic>{}).entries)
          if (hasValue(value) &&
              (key != 'language' ||
                  (options.language == null && !hasLanguages)))
            value is List && !key.endsWith('[]') ? '$key[]' : key: value,
        'model': modelId,
        'file': MultipartFile.fromBytes(
          options.audio,
          filename: 'audio.${_audioExtension(options.audioMediaType)}',
          contentType: DioMediaType.parse(
            options.audioMediaType ?? 'audio/mpeg',
          ),
        ),
        'response_format': 'json',
        if (options.language != null && !hasLanguages)
          _takesLanguageList ? 'languages[]' : 'language': options.language,
        if (options.prompt != null) 'prompt': options.prompt,
      });
      response = await client.post<Map<String, dynamic>>(
        providerEndpoint(baseUrl, '/audio/transcriptions'),
        data: formData,
        options: Options(headers: {...?options.headers, ...resolvedHeaders}),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        'If OpenAI has retired this model, use gpt-transcribe. whisper-1 and '
        'the gpt-4o transcription models shut down on February 26, 2027.',
      );
    } finally {
      await cancellation.dispose();
    }
    final data = response.data;
    if (data == null) {
      throw _invalidResponse(response);
    }
    return TranscriptionModelV1GenerateResult(
      text: data['text']?.toString() ?? '',
    );
  }

  /// `gpt-transcribe` takes `languages` and rejects `language`. OpenAI's older
  /// models, and other vendors' models, take `language`.
  bool get _takesLanguageList =>
      modelId.startsWith('gpt-transcribe') ||
      isOpenAiHost(baseUrl) &&
          !modelId.startsWith('whisper') &&
          !modelId.startsWith('gpt-4o');

  String _audioExtension(String? mediaType) {
    return switch (mediaType) {
      'audio/mpeg' || 'audio/mp3' => 'mp3',
      'audio/wav' => 'wav',
      'audio/ogg' => 'ogg',
      'audio/flac' => 'flac',
      'audio/mp4' || 'audio/m4a' => 'm4a',
      'audio/webm' => 'webm',
      _ => 'mp3',
    };
  }
}

(String?, String?, Map<String, dynamic>?) _extractReasoningOptions(
  Map<String, dynamic>? po,
) {
  if (po == null) return (null, null, null);

  final reasoningEffort =
      po['reasoning_effort'] as String? ?? po['reasoningEffort'] as String?;
  final reasoningSummary =
      po['reasoning_summary'] as String? ?? po['reasoningSummary'] as String?;

  final cleaned = Map<String, dynamic>.from(po)
    ..remove('reasoning_effort')
    ..remove('reasoningEffort')
    ..remove('reasoning_summary')
    ..remove('reasoningSummary');

  return (reasoningEffort, reasoningSummary, cleaned.isEmpty ? null : cleaned);
}

AiApiCallError _invalidResponse<T>(Response<T> response, [Object? cause]) =>
    AiApiCallError(
      'OpenAI returned an invalid 2xx response body.',
      statusCode: response.statusCode,
      url: response.requestOptions.uri.toString(),
      cause: cause,
    );
