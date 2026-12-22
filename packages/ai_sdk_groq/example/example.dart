import 'dart:io';

import 'package:ai_sdk_groq/ai_sdk_groq.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Streams an answer from an open model on Groq:
///
/// ```sh
/// dart run --define=GROQ_API_KEY=gsk_... example/example.dart
/// ```
///
/// This calls the model directly. In an app, add `ai_sdk_dart` and pass the
/// same model to `streamText`, which also runs tools and retries.
Future<void> main() async {
  const apiKey = String.fromEnvironment('GROQ_API_KEY');
  if (apiKey.isEmpty) {
    stderr.writeln('Pass a key with --define=GROQ_API_KEY=gsk_...');
    exitCode = 64;
    return;
  }

  final provider = GroqProvider(apiKey: apiKey);
  try {
    final model = provider('openai/gpt-oss-20b');
    final result = await model.doStream(
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          messages: [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [
                LanguageModelV4TextPart(text: 'Explain recursion briefly.'),
              ],
            ),
          ],
        ),
      ),
    );
    await for (final part in result.stream) {
      if (part is StreamPartTextDelta) stdout.write(part.delta);
    }
    stdout.writeln();
  } finally {
    provider.dispose();
  }
}
