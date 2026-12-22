import 'dart:io';

import 'package:ai_sdk_mistral/ai_sdk_mistral.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Asks a Mistral model a question, then turns text into an embedding:
///
/// ```sh
/// dart run --define=MISTRAL_API_KEY=... example/example.dart
/// ```
///
/// This calls the models directly. In an app, add `ai_sdk_dart` and pass the
/// same models to `generateText` and `embed`.
Future<void> main() async {
  const apiKey = String.fromEnvironment('MISTRAL_API_KEY');
  if (apiKey.isEmpty) {
    stderr.writeln('Pass a key with --define=MISTRAL_API_KEY=...');
    exitCode = 64;
    return;
  }

  final provider = MistralProvider(apiKey: apiKey);
  try {
    final result = await provider('mistral-small-latest').doGenerate(
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          messages: [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [
                LanguageModelV4TextPart(text: 'Write a limerick about Dart.'),
              ],
            ),
          ],
        ),
      ),
    );
    for (final part in result.content.whereType<LanguageModelV4TextPart>()) {
      stdout.writeln(part.text);
    }

    final embedded = await provider
        .embedding('mistral-embed')
        .doEmbed(const EmbeddingModelV2CallOptions(values: ['Hello, world!']));
    final vector = embedded.embeddings.single.embedding;
    stdout.writeln('The embedding has ${vector.length} numbers.');
  } finally {
    provider.dispose();
  }
}
