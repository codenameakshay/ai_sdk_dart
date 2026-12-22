import 'dart:io';

import 'package:ai_sdk_azure/ai_sdk_azure.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Asks a model that you deployed on Azure OpenAI:
///
/// ```sh
/// dart run --define=AZURE_OPENAI_ENDPOINT=https://my-resource.openai.azure.com \
///   --define=AZURE_OPENAI_API_KEY=... example/example.dart
/// ```
///
/// This calls the model directly. In an app, add `ai_sdk_dart` and pass the
/// same model to `generateText`, which also runs tools and retries.
Future<void> main() async {
  const endpoint = String.fromEnvironment('AZURE_OPENAI_ENDPOINT');
  const apiKey = String.fromEnvironment('AZURE_OPENAI_API_KEY');
  if (endpoint.isEmpty || apiKey.isEmpty) {
    stderr.writeln(
      'Pass --define=AZURE_OPENAI_ENDPOINT=https://... and '
      '--define=AZURE_OPENAI_API_KEY=...',
    );
    exitCode = 64;
    return;
  }

  final provider = AzureOpenAIProvider(endpoint: endpoint, apiKey: apiKey);
  try {
    // The name you gave the deployment in Azure, not the name of the model.
    final model = provider.responses('my-deployment');
    final result = await model.doGenerate(
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          messages: [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [LanguageModelV4TextPart(text: 'Say hello from Azure!')],
            ),
          ],
        ),
      ),
    );
    for (final part in result.content.whereType<LanguageModelV4TextPart>()) {
      stdout.writeln(part.text);
    }
  } finally {
    provider.dispose();
  }
}
