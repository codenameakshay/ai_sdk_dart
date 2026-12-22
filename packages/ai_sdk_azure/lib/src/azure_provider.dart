import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_openai_compatible/ai_sdk_openai_compatible.dart';

/// Azure OpenAI provider for language models and embeddings.
///
/// Use [responses] or [call] to create a language model for a deployment, and
/// [embedding] for an embedding model.
///
/// Example:
/// ```dart
/// final provider = AzureOpenAIProvider(
///   endpoint: 'https://my-resource.openai.azure.com',
///   apiKey: 'my-api-key',
/// );
/// final model = provider.responses('my-deployment');
/// final result = await model.doGenerate(options);
/// ```
///
/// Models from [call] and [chat] speak the OpenAI Chat Completions wire format
/// via `ai_sdk_openai_compatible`, applying Azure's `api-key` header and
/// `api-version` query parameter. [responses] posts to Azure's
/// `/openai/v1/responses` endpoint with the `api-key` header and without an
/// `api-version` query parameter. Both support tool calling, multimodal
/// content, and structured output.
///
/// A deployment name does not say which model it runs, so this package never
/// adjusts settings for the model. GPT-5 and later deployments reject some of
/// them, such as `temperature` while the model reasons. Azure's own error then
/// says which one to remove. Use [responses] when those deployments call tools.
class AzureOpenAIProvider {
  AzureOpenAIProvider({
    required this.endpoint,
    this.apiKey,
    CredentialProvider? credentialProvider,
    Dio? client,
    this.apiVersion = '2024-02-15-preview',
  }) : _credentialProvider = credentialProvider ?? (() => apiKey),
       _client = client ?? _azureDio(endpoint: endpoint),
       _ownsClient = client == null;

  /// The Azure OpenAI endpoint URL, e.g.
  /// `https://my-resource.openai.azure.com`.
  final String endpoint;

  /// The Azure OpenAI API key.
  final String? apiKey;

  /// The dated API version for Chat Completions and embedding requests.
  /// Responses uses v1 without an `api-version` query parameter.
  ///
  /// Defaults to `2024-02-15-preview`, which predates reasoning models. For a
  /// reasoning deployment (GPT-5 or later, or the o-series), use [responses],
  /// which does not need a version. To call one with Chat Completions, set
  /// `2024-12-01-preview` or later, and see [call] for the output token limit.
  final String apiVersion;

  final CredentialProvider _credentialProvider;
  final Dio _client;
  final bool _ownsClient;

  Future<Map<String, String>> _headers() async {
    final key = await _credentialProvider();
    return {if (key != null && key.isNotEmpty) 'api-key': key};
  }

  void dispose({bool force = true}) {
    if (_ownsClient) {
      _client.close(force: force);
    }
  }

  /// Returns a language model for the given Azure deployment [deploymentId].
  ///
  /// For a reasoning deployment (GPT-5 or later, or the o-series), prefer
  /// [responses]. On this path `maxOutputTokens` is always sent as
  /// `max_tokens`, which those deployments reject. If you must use Chat
  /// Completions with one, set the limit in the provider options instead. It
  /// then replaces `max_tokens`, even when `maxOutputTokens` is also set:
  ///
  /// ```dart
  /// providerOptions: {
  ///   'azure': {'max_completion_tokens': 1000},
  /// }
  /// ```
  ///
  /// The provider-neutral `reasoning` setting is not sent on this path, and
  /// adds a warning to the result. Set `reasoning_effort` in
  /// `providerOptions['azure']`, or use [responses].
  LanguageModelV4 call(String deploymentId) => _AzureChatLanguageModel(
    modelId: deploymentId,
    config: OpenAICompatibleConfig(
      provider: 'azure',
      baseUrl: providerEndpoint(endpoint, '/openai/deployments/$deploymentId'),
      headers: _headers,
      client: _client,
      queryParameters: {'api-version': apiVersion},
      extraBody: (options) => options.providerOptions?['azure'],
      // Several API versions support `max_completion_tokens` only for reasoning
      // models, and a deployment name does not say whether it runs one.
      maxTokensKey: 'max_tokens',
    ),
  );

  /// Returns a model backed by Azure's v1 Responses API.
  /// The deployment ID is sent as the model, rather than as a URL segment.
  LanguageModelV4 responses(String deploymentId) =>
      OpenAIResponsesLanguageModel(
        modelId: deploymentId,
        providerName: 'azure',
        baseUrl: providerEndpoint(endpoint, '/openai/v1'),
        headers: _headers,
        client: _client,
      );

  /// Explicit Chat Completions escape hatch.
  LanguageModelV4 chat(String deploymentId) => call(deploymentId);

  /// Returns an embedding model for the given Azure deployment [deploymentId].
  EmbeddingModelV2<String> embedding(String deploymentId) =>
      _AzureEmbeddingModel(
        deploymentId: deploymentId,
        endpoint: endpoint,
        client: _client,
        headers: _headers,
        apiVersion: apiVersion,
      );
}

/// Default Azure OpenAI provider instance (endpoint and apiKey must be set
/// before use).
final azureOpenAI = AzureOpenAIProvider(endpoint: '');

// ---------------------------------------------------------------------------
// Chat model
// ---------------------------------------------------------------------------

/// Chat Completions model that warns about call settings it does not send, and
/// lets a caller's `max_completion_tokens` replace `max_tokens`.
class _AzureChatLanguageModel extends OpenAICompatibleChatLanguageModel {
  const _AzureChatLanguageModel({
    required super.config,
    required super.modelId,
  });

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => _forCall(options).doGenerate(options);

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) => _forCall(options).doStream(options);

  OpenAICompatibleChatLanguageModel _forCall(
    LanguageModelV4CallOptions options,
  ) {
    final extra = config.extraBody?.call(options);
    final useCompletionTokens = extra?['max_completion_tokens'] != null;
    final bodyExtra = _azureExtraBody(
      extra,
      useCompletionTokens: useCompletionTokens,
    );
    return OpenAICompatibleChatLanguageModel(
      modelId: modelId,
      config: OpenAICompatibleConfig(
        provider: config.provider,
        baseUrl: config.baseUrl,
        headers: config.headers,
        client: config.client,
        queryParameters: config.queryParameters,
        extraBody: bodyExtra == null ? null : (_) => bodyExtra,
        // The provider option replaces `max_tokens`, so only one limit is sent.
        maxTokensKey: useCompletionTokens
            ? 'max_completion_tokens'
            : config.maxTokensKey,
        warnings: [
          if (options.reasoning != LanguageModelV4Reasoning.providerDefault)
            const LanguageModelV4UnsupportedWarning(
              feature: 'reasoning',
              details:
                  "Set reasoning_effort in providerOptions['azure'], or use "
                  'provider.responses(deploymentId).',
            ),
          if (options.topK != null)
            const LanguageModelV4UnsupportedWarning(feature: 'topK'),
        ],
      ),
    );
  }
}

Map<String, dynamic>? _azureExtraBody(
  Map<String, dynamic>? extra, {
  required bool useCompletionTokens,
}) {
  if (extra == null) return null;
  final dropKey = useCompletionTokens ? 'max_tokens' : 'max_completion_tokens';
  if (!extra.containsKey(dropKey)) return extra;
  return {...extra}..remove(dropKey);
}

// ---------------------------------------------------------------------------
// HTTP helper
// ---------------------------------------------------------------------------

Dio _azureDio({required String endpoint}) => createProviderDio(
  baseUrl: endpoint,
  headers: {'Content-Type': 'application/json'},
);

// ---------------------------------------------------------------------------
// Embedding model
// ---------------------------------------------------------------------------

class _AzureEmbeddingModel implements EmbeddingModelV2<String> {
  @override
  int? get maxEmbeddingsPerCall => 2048;

  @override
  bool get supportsParallelCalls => true;

  _AzureEmbeddingModel({
    required this.deploymentId,
    required this.endpoint,
    required this.client,
    required this.headers,
    required this.apiVersion,
  });

  final String deploymentId;
  final String endpoint;
  final Dio client;
  final RequestHeadersProvider headers;
  final String apiVersion;

  @override
  String get modelId => deploymentId;

  @override
  String get provider => 'azure';

  @override
  String get specificationVersion => 'v2';

  @override
  Future<EmbeddingModelV2GenerateResult<String>> doEmbed(
    EmbeddingModelV2CallOptions<String> options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedHeaders = await cancellation.run(headers);
    final providerOptions = options.providerOptions?['azure'];
    final body = <String, dynamic>{
      'input': options.values,
      'model': deploymentId,
      ...?providerOptions,
    };

    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        providerEndpoint(
          endpoint,
          '/openai/deployments/$deploymentId/embeddings',
        ),
        queryParameters: {'api-version': apiVersion},
        data: body,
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

AiApiCallError _invalidResponse<T>(Response<T> response, [Object? cause]) =>
    AiApiCallError(
      'Azure returned an invalid 2xx response body.',
      statusCode: response.statusCode,
      url: response.requestOptions.uri.toString(),
      cause: cause,
    );
