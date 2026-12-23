import 'package:ai_sdk_openai_compatible/ai_sdk_openai_compatible.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

const _defaultBaseUrl = 'https://api.groq.com/openai/v1';

/// Groq provider for language models.
///
/// Use [call] to create a language model for a given model ID.
///
/// Example:
/// ```dart
/// final model = groq('openai/gpt-oss-20b');
/// final result = await model.doGenerate(options);
/// ```
///
/// Speaks the OpenAI Chat Completions wire format via the shared
/// `ai_sdk_openai_compatible` base, so tool calling and multimodal content are
/// supported.
class GroqProvider {
  GroqProvider({
    this.apiKey,
    this.baseUrl,
    CredentialProvider? credentialProvider,
    Dio? client,
  }) : _credentialProvider =
           credentialProvider ??
           (() => apiKey ?? const String.fromEnvironment('GROQ_API_KEY')),
       _client = client ?? _groqDio(baseUrl: baseUrl),
       _ownsClient = client == null;

  /// Groq API key.
  ///
  /// Without it, the provider uses the `GROQ_API_KEY` that was compiled in with
  /// `--define` or `--dart-define`. It does not read environment variables, so
  /// pass the key here in a script or on a server.
  final String? apiKey;

  /// Base URL — defaults to `https://api.groq.com/openai/v1`.
  final String? baseUrl;

  final CredentialProvider _credentialProvider;
  final Dio _client;
  final bool _ownsClient;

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
  LanguageModelV4 call(String modelId) => OpenAICompatibleChatLanguageModel(
    modelId: modelId,
    config: OpenAICompatibleConfig(
      provider: 'groq',
      baseUrl: baseUrl ?? _defaultBaseUrl,
      headers: _headers,
      client: _client,
      extraBody: (options) => options.providerOptions?['groq'],
      // Groq uses the classic `max_tokens` field.
      maxTokensKey: 'max_tokens',
    ),
  );
}

/// Default Groq provider instance.
final groq = GroqProvider();

Dio _groqDio({String? baseUrl}) => createProviderDio(
  baseUrl: baseUrl ?? _defaultBaseUrl,
  headers: {'Content-Type': 'application/json'},
);
