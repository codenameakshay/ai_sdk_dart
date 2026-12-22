import 'dart:io';

import 'package:ai_sdk_ollama/ai_sdk_ollama.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Streams an answer from a model on your own machine. No API key needed.
///
/// Install Ollama from https://ollama.com/download, then run:
///
/// ```sh
/// ollama pull llama3.2
/// dart run example/example.dart
/// ```
///
/// This calls the model directly. In an app, add `ai_sdk_dart` and pass the
/// same model to `streamText`, which also runs tools and retries.
Future<void> main() async {
  final provider = OllamaProvider();
  try {
    final result = await provider('llama3.2').doStream(
      const LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          messages: [
            LanguageModelV4Message(
              role: LanguageModelV4Role.user,
              content: [
                LanguageModelV4TextPart(text: 'What is Dart? One sentence.'),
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
  } on AiApiCallError catch (error) {
    stderr.writeln(
      'Ollama did not answer on http://localhost:11434. Start it and pull '
      'the model with `ollama pull llama3.2`.\n${error.message}',
    );
    exitCode = 1;
  } finally {
    provider.dispose();
  }
}
