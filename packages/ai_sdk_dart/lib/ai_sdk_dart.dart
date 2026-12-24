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

// The types of ai_sdk_provider that the public API of this package names, so that
// an app needs only this import. test/exported_types_test.dart checks the list.
export 'package:ai_sdk_provider/ai_sdk_provider.dart'
    show
        // The models, and what a call to one takes and gives.
        EmbeddingModelV2,
        EmbeddingModelV2CallOptions,
        EmbeddingModelV2GenerateResult,
        EmbeddingModelV2Usage,
        GeneratedImage,
        ImageModelV3,
        ImageModelV3CallOptions,
        ImageModelV3GenerateResult,
        ImageModelV3Usage,
        LanguageModelV4,
        LanguageModelV4CallOptions,
        LanguageModelV4CompatibilityWarning,
        LanguageModelV4DeprecatedWarning,
        LanguageModelV4FinishReason,
        LanguageModelV4GenerateResult,
        LanguageModelV4OtherWarning,
        LanguageModelV4ProviderDefinedTool,
        LanguageModelV4Reasoning,
        LanguageModelV4RequestMetadata,
        LanguageModelV4ResponseMetadata,
        LanguageModelV4StreamResult,
        LanguageModelV4UnsupportedWarning,
        LanguageModelV4Usage,
        LanguageModelV4Warning,
        ObservableAbortSignal,
        ProviderMetadata,
        ProviderOptions,
        RerankModelV1,
        SpeechModelV1,
        TranscriptionModelV1,
        // Messages and their parts.
        DataContentBase64,
        DataContentBytes,
        DataContentProviderReference,
        DataContentUrl,
        LanguageModelV4ContentPart,
        LanguageModelV4DataContent,
        LanguageModelV4DocumentSourcePart,
        LanguageModelV4FilePart,
        LanguageModelV4ImagePart,
        LanguageModelV4Message,
        LanguageModelV4OpaquePart,
        LanguageModelV4ReasoningFilePart,
        LanguageModelV4ReasoningPart,
        LanguageModelV4RedactedReasoningPart,
        LanguageModelV4Role,
        LanguageModelV4SourcePart,
        LanguageModelV4TextPart,
        LanguageModelV4ToolCallPart,
        LanguageModelV4ToolResultPart,
        // Tool choices, approvals and results.
        LanguageModelV4ToolApprovalRequestPart,
        LanguageModelV4ToolApprovalResponse,
        LanguageModelV4ToolChoice,
        LanguageModelV4ToolResultOutput,
        ToolChoiceAuto,
        ToolChoiceNone,
        ToolChoiceRequired,
        ToolChoiceSpecific,
        ToolResultOutputContent,
        ToolResultOutputErrorJson,
        ToolResultOutputErrorText,
        ToolResultOutputExecutionDenied,
        ToolResultOutputJson,
        ToolResultOutputText,
        // The parts of a provider stream.
        LanguageModelV4StreamPart,
        StreamPartDocumentSource,
        StreamPartError,
        StreamPartFile,
        StreamPartFinish,
        StreamPartOpaque,
        StreamPartRaw,
        StreamPartReasoningDelta,
        StreamPartReasoningEnd,
        StreamPartReasoningFile,
        StreamPartReasoningStart,
        StreamPartResponseMetadata,
        StreamPartSource,
        StreamPartStreamStart,
        StreamPartTextDelta,
        StreamPartTextEnd,
        StreamPartTextStart,
        StreamPartToolApprovalRequest,
        StreamPartToolCall,
        StreamPartToolInputDelta,
        StreamPartToolInputEnd,
        StreamPartToolInputStart,
        StreamPartToolResult;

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
