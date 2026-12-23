/// Calls AI models from Dart and Flutter through one API.
///
/// Start with [generateText] for one answer, [streamText] to show the answer as
/// it arrives, or [ToolLoopAgent] to reuse one setup. Give the model your own
/// functions with [tool]. The models come from provider packages, such as
/// `ai_sdk_anthropic`.
///
/// ```dart
/// final result = await generateText(
///   model: anthropic('claude-haiku-5-5'),
///   prompt: 'Explain Dart isolates in three sentences.',
/// );
/// print(result.text);
/// ```
///
/// For tests without a network, see `package:ai_sdk_dart/test.dart`.
library;

export 'src/agent/tool_loop_agent.dart';
export 'src/core/embed.dart';
export 'src/core/embed_many.dart';
export 'src/core/generate_image.dart';
export 'src/core/generate_object.dart';
export 'src/core/generate_speech.dart';
export 'src/core/generate_text.dart';
export 'src/core/body_inclusion.dart';
export 'src/core/stream_text.dart';
export 'src/core/stream_object.dart';
export 'src/core/timeout_configuration.dart';
export 'src/core/rerank.dart';
export 'src/core/transcribe.dart';
export 'src/errors/ai_errors.dart';
export 'src/messages/model_message.dart';
export 'src/middleware/embedding_model_middleware.dart';
export 'src/middleware/image_model_middleware.dart';
export 'src/middleware/language_model_middleware.dart';
export 'src/output/output.dart';
export 'src/registry/custom_provider.dart';
export 'src/registry/provider_registry.dart';
export 'src/stop_conditions/stop_conditions.dart';
export 'src/telemetry/telemetry.dart';
export 'src/tools/tool.dart';
export 'src/tools/schema_validation.dart';
export 'src/utils/utils.dart';
