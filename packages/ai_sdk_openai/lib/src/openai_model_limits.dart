import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

// Which settings OpenAI's language models reject, checked on 2026-12-23 against
// https://developers.openai.com/api/docs/guides/reasoning,
// https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra and
// https://developers.openai.com/api/docs/guides/migrate-to-responses.
//
// Only ids that look like an OpenAI reasoning model are adjusted. Any other id
// (a fine-tune, another vendor's model) is sent unchanged. An unlisted newer
// model gets the limits of the newest listed one. Values in provider options
// are never touched, so a caller can always override a wrong guess.

final _gptId = RegExp(r'^gpt-(\d+)(?:\.(\d+))?(?:-(.+))?$');
final _oSeriesId = RegExp(r'^o[134](?:-|$)');

/// Whether [baseUrl] is OpenAI's own API, including its regional hosts, and not
/// a proxy or an OpenAI-compatible server.
bool isOpenAiHost(String baseUrl) {
  final host = Uri.tryParse(baseUrl)?.host ?? '';
  return host == 'api.openai.com' || host.endsWith('.api.openai.com');
}

/// Whether [modelId] is GPT-6 or a later GPT generation.
bool isGpt6OrLater(String modelId) =>
    (int.tryParse(_gptId.firstMatch(modelId)?[1] ?? '') ?? 0) >= 6;

/// Drops or maps the settings of [options] that [modelId] rejects, with one
/// warning for each change.
({LanguageModelV4CallOptions options, List<LanguageModelV4Warning> warnings})
fitOpenAiOptions(
  String modelId,
  LanguageModelV4CallOptions options, {
  required bool chat,
}) {
  final gpt = _gptId.firstMatch(modelId);
  final major = int.parse(gpt?[1] ?? '0');
  final minor = int.parse(gpt?[2] ?? '0');
  final variant = gpt?[3] ?? '';
  final isReasoningModel =
      _oSeriesId.hasMatch(modelId) || major >= 5 && !variant.startsWith('chat');
  if (!isReasoningModel) return (options: options, warnings: const []);

  final warnings = <LanguageModelV4Warning>[];
  final isPro = variant.startsWith('pro');
  final acceptsNone = switch ((major, minor)) {
    (5, >= 1) => !isPro && !variant.startsWith('codex'),
    (6, 0) => variant.startsWith('sol') || variant.startsWith('luna'),
    (6, 1) => variant.startsWith('terra'),
    _ => false,
  };

  final native = options.providerOptions?['openai'];
  final nativeReasoning = native?['reasoning'];
  final nativeEffort =
      native?['reasoning_effort'] ??
      native?['reasoningEffort'] ??
      (!chat && nativeReasoning is Map ? nativeReasoning['effort'] : null);

  var reasoning = options.reasoning;
  if (nativeEffort == null) {
    final requested = reasoning;
    if (requested != LanguageModelV4Reasoning.providerDefault &&
        !(requested == LanguageModelV4Reasoning.none && acceptsNone)) {
      final lowest = isPro
          ? LanguageModelV4Reasoning.medium
          : LanguageModelV4Reasoning.low;
      final highest = major < 5 || major == 5 && minor < 2
          ? LanguageModelV4Reasoning.high
          : LanguageModelV4Reasoning.xhigh;
      reasoning = LanguageModelV4Reasoning
          .values[requested.index.clamp(lowest.index, highest.index)];
    }
    // From GPT-5.4 on, Chat Completions runs function tools only without
    // reasoning. GPT-6 also rejects tools when no effort is sent.
    final toolsNeedNone =
        chat &&
        acceptsNone &&
        options.tools.isNotEmpty &&
        (major >= 6 ||
            minor >= 4 &&
                requested != LanguageModelV4Reasoning.providerDefault);
    if (toolsNeedNone) reasoning = LanguageModelV4Reasoning.none;
    if (reasoning != requested) {
      warnings.add(
        LanguageModelV4CompatibilityWarning(
          feature: 'reasoning',
          details: toolsNeedNone
              ? '$modelId calls tools on Chat Completions only without '
                    'reasoning, so the effort was set to "none". Use '
                    "openai.responses('$modelId') to reason with tools."
              : '$modelId does not support the "${requested.name}" effort, so '
                    '"${reasoning.name}" was sent.',
        ),
      );
    }
  }

  // These models do not reason unless an effort is set.
  final defaultsToNone =
      acceptsNone && major == 5 && const [1, 2, 4].contains(minor);
  final effort =
      nativeEffort ??
      (reasoning == LanguageModelV4Reasoning.providerDefault
          ? (defaultsToNone ? 'none' : null)
          : reasoning.name);
  final canSample = acceptsNone && effort == 'none';

  /// Returns null and adds a warning when a set [value] must be dropped.
  T? keep<T extends Object>(T? value, String feature, {required bool when}) {
    if (value == null || when) return value;
    warnings.add(
      LanguageModelV4UnsupportedWarning(
        feature: feature,
        details: acceptsNone && (feature == 'temperature' || feature == 'topP')
            ? '$modelId accepts $feature only when reasoning is "none".'
            : '$modelId does not support $feature.',
      ),
    );
    return null;
  }

  final stop = options.stopSequences.isEmpty ? null : options.stopSequences;
  return (
    options: LanguageModelV4CallOptions(
      prompt: options.prompt,
      tools: options.tools,
      toolChoice: options.toolChoice,
      maxOutputTokens: options.maxOutputTokens,
      temperature: keep(options.temperature, 'temperature', when: canSample),
      topP: keep(options.topP, 'topP', when: canSample),
      topK: options.topK,
      // The Responses model drops these three itself, for every model.
      presencePenalty: keep(
        options.presencePenalty,
        'presencePenalty',
        when: !chat,
      ),
      frequencyPenalty: keep(
        options.frequencyPenalty,
        'frequencyPenalty',
        when: !chat,
      ),
      stopSequences:
          keep(stop, 'stopSequences', when: !chat || major < 6) ?? const [],
      seed: options.seed,
      headers: options.headers,
      providerOptions: options.providerOptions,
      responseFormat: options.responseFormat,
      includeRawChunks: options.includeRawChunks,
      abortSignal: options.abortSignal,
      reasoning: reasoning,
    ),
    warnings: warnings,
  );
}

/// Hint for a language model that the API does not know.
const missingLanguageModelHint =
    'If OpenAI has retired this model, '
    'https://developers.openai.com/api/docs/deprecations lists its '
    'replacement.';

/// Adds [hint] to an [error] that says the requested model does not exist. The
/// API's own message, code and body are kept.
///
/// OpenAI documents `model_not_found` with HTTP 404, and says that it does not
/// prove a retirement, so word [hint] as a condition. A 404 or 410 without that
/// code counts only from OpenAI itself (elsewhere it can mean a wrong URL), and
/// a 404 whose error code or parameter blames something else is left unchanged.
AiSdkError withMissingModelHint(AiSdkError error, String hint) {
  if (error is! AiApiCallError) return error;
  final param = _errorParam(error.responseBody);
  final isOpenAi = isOpenAiHost(error.url ?? '');
  final blamesOther =
      (error.code != null && error.code != 'model_not_found') ||
      (param != null && param != 'model');
  final blamesModel =
      error.code == 'model_not_found' ||
      param == 'model' ||
      isOpenAi &&
          (error.statusCode == 410 || error.statusCode == 404 && !blamesOther);
  return blamesModel ? withHint(error, hint) : error;
}

String? _errorParam(String? body) {
  if (body == null) return null;
  try {
    final decoded = jsonDecode(body);
    if (decoded case {'error': {'param': final String param}}) return param;
  } catch (_) {}
  return null;
}

/// Returns a copy of [error] with [hint] on a new line after the API's message.
AiApiCallError withHint(AiApiCallError error, String hint) => AiApiCallError(
  '${error.message}\n$hint',
  statusCode: error.statusCode,
  url: error.url,
  responseBody: error.responseBody,
  responseHeaders: error.responseHeaders,
  type: error.type,
  code: error.code,
  isRetryable: error.isRetryable,
  cause: error.cause,
);
