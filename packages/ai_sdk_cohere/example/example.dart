import 'dart:io';

import 'package:ai_sdk_cohere/ai_sdk_cohere.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Finds the document that answers a question, then asks a model to answer
/// from it:
///
/// ```sh
/// dart run --define=COHERE_API_KEY=... example/example.dart
/// ```
///
/// This calls the models directly. In an app, add `ai_sdk_dart` and pass the
/// same models to `rerank` and `generateText`.
Future<void> main() async {
  const apiKey = String.fromEnvironment('COHERE_API_KEY');
  if (apiKey.isEmpty) {
    stderr.writeln('Pass a key with --define=COHERE_API_KEY=...');
    exitCode = 64;
    return;
  }

  const question = 'When can I return my order?';
  final provider = CohereProvider(apiKey: apiKey);
  try {
    final ranked = await provider
        .rerank('rerank-v5.0-fast')
        .doRerank(
          const RerankModelV1CallOptions(
            query: question,
            documents: [
              'We ship to 40 countries.',
              'You can return an order within 30 days.',
              'Our office is open on weekdays.',
            ],
          ),
        );
    final best = ranked.documents.first.document;
    stdout.writeln('Best match: $best');

    final model = provider('command-a-plus-05-2026');
    final result = await model.doGenerate(
      LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          system: 'Answer only from this text: $best',
          messages: const [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [LanguageModelV4TextPart(text: question)],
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
