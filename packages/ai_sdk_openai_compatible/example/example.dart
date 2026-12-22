import 'dart:io';

import 'package:ai_sdk_openai_compatible/ai_sdk_openai_compatible.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

/// A provider for any server that speaks the OpenAI Chat Completions format.
class MyProvider {
  MyProvider({required this.baseUrl, this.apiKey})
    : _client = Dio(BaseOptions(baseUrl: baseUrl));

  final String baseUrl;
  final String? apiKey;
  final Dio _client;

  LanguageModelV4 call(String modelId) => OpenAICompatibleChatLanguageModel(
    modelId: modelId,
    config: OpenAICompatibleConfig(
      provider: 'my-provider',
      baseUrl: baseUrl,
      client: _client,
      headers: () => {if (apiKey != null) 'Authorization': 'Bearer $apiKey'},
      maxTokensKey: 'max_tokens',
    ),
  );

  void dispose() => _client.close(force: true);
}

/// Uses it with a local Ollama server, which needs no key. First run
/// `ollama pull llama3.2`, then `dart run example/example.dart`.
Future<void> main() async {
  final provider = MyProvider(baseUrl: 'http://localhost:11434/v1');
  try {
    final result = await provider('llama3.2').doGenerate(
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          messages: [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [LanguageModelV4TextPart(text: 'Say hello!')],
            ),
          ],
        ),
      ),
    );
    for (final part in result.content.whereType<LanguageModelV4TextPart>()) {
      stdout.writeln(part.text);
    }
  } on AiApiCallError catch (error) {
    stderr.writeln('No answer from ${provider.baseUrl}: ${error.message}');
    exitCode = 1;
  } finally {
    provider.dispose();
  }
}
