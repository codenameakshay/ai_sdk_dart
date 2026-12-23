import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';

Future<void> main() async {
  final result = await generateText(
    model: anthropic('claude-haiku-5-5'),
    prompt: 'Explain Dart isolates in one sentence.',
  );
  print(result.text);
}
