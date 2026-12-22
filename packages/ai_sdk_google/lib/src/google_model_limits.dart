import 'package:ai_sdk_provider/ai_sdk_provider.dart';

// Which settings Gemini models accept, checked on 2026-12-23 against
// https://aistudio.google.com/docs/thinking.md?generate-content=true,
// https://aistudio.google.com/docs/whats-new-gemini-3.6.md?generate-content=true,
// https://aistudio.google.com/docs/thought-signatures.md?generate-content=true
// and the live API.
//
// An id that is not listed gets the limits of the newest models. Values in
// provider options are never touched, so a caller can override a wrong guess.

final _gemini3Minor = RegExp(r'^gemini-3\.(\d+)');

/// Lowercase [modelId] without a leading `models/` prefix.
String bareGoogleModelId(String modelId) =>
    modelId.toLowerCase().replaceFirst(RegExp(r'^models/'), '');

/// Whether [modelId] is Gemini 2.5 or older. These models take a thinking
/// budget instead of a level, and do not need thought signatures.
bool isLegacyGemini(String modelId) =>
    RegExp(r'^gemini-[12](?:\.|-|$)').hasMatch(bareGoogleModelId(modelId));

/// Whether the API rejects a replayed function call without a signature.
bool requiresThoughtSignature(String modelId) {
  final id = bareGoogleModelId(modelId);
  return (id.startsWith('gemini-') || id.startsWith('nano-banana')) &&
      !isLegacyGemini(modelId);
}

/// The thinking levels of a model that is not [isLegacyGemini], lowest first.
List<LanguageModelV4Reasoning> _thinkingLevels(String id) {
  const minimal = LanguageModelV4Reasoning.minimal;
  const low = LanguageModelV4Reasoning.low;
  const medium = LanguageModelV4Reasoning.medium;
  const high = LanguageModelV4Reasoning.high;
  const xhigh = LanguageModelV4Reasoning.xhigh;
  bool has(String part) => id.contains(part);

  if (has('helium')) return const [minimal, low, medium, high, xhigh];
  if (has('gemini-3-pro') || has('gemini-3.0-pro') || has('nano-banana-pro')) {
    return const [low, high];
  }
  if (has('nano-banana')) return const [minimal, medium, high];
  if (has('gemma-4') || has('3.1-') && has('-image')) {
    return const [minimal, high];
  }
  if (!has('-image')) {
    if (has('3.1-pro') ||
        has('3.7-flash') ||
        has('3.8-flash') ||
        has('-carbon') ||
        has('-argon') ||
        id == 'gemini-pro-latest' ||
        id == 'gemini-flash-latest') {
      return const [low, medium, high];
    }
    if (has('3.1-flash') ||
        has('3.5-flash') ||
        has('3.6-flash') ||
        has('gemini-3-flash') ||
        has('gemini-3.0-flash') ||
        has('robotics-er-2') ||
        id == 'gemini-flash-lite-latest') {
      return const [minimal, low, medium, high];
    }
  }
  // Neon and Hydrogen. Helium adds "minimal", which those two reject.
  return const [low, medium, high, xhigh];
}

/// Whether [id] ignores temperature, topP and topK, and rejects values that
/// are out of range.
bool _ignoresSampling(String id) {
  if (!id.startsWith('gemini-') || isLegacyGemini(id)) return false;
  final minor = _gemini3Minor.firstMatch(id)?[1];
  if (minor != null) return int.parse(minor) >= 5;
  // The docs do not say that these models ignore the settings.
  return !id.startsWith('gemini-3-') &&
      !id.contains('nano-banana') &&
      !id.contains('robotics') &&
      id != 'gemini-pro-latest';
}

/// The `generationConfig` fields for the sampling and reasoning settings of
/// [options], with one warning for each value that was changed or dropped.
({Map<String, dynamic> config, List<LanguageModelV4Warning> warnings})
fitGoogleSettings(String modelId, LanguageModelV4CallOptions options) {
  final id = bareGoogleModelId(modelId);
  final warnings = <LanguageModelV4Warning>[];

  /// Returns null and adds a warning when a set [value] must be dropped.
  T? keep<T extends Object>(T? value, String feature, {required bool when}) {
    if (value == null || when) return value;
    warnings.add(
      LanguageModelV4UnsupportedWarning(
        feature: feature,
        details: '$modelId does not support $feature.',
      ),
    );
    return null;
  }

  final canSample = !_ignoresSampling(id);
  final config = {
    'temperature': ?keep(options.temperature, 'temperature', when: canSample),
    'topP': ?keep(options.topP, 'topP', when: canSample),
    'topK': ?keep(options.topK, 'topK', when: canSample),
    'seed': ?options.seed,
    'thinkingConfig': ?_thinkingConfig(modelId, options, warnings),
  };
  // No current model accepts a penalty ("Penalty is not enabled for this
  // model", HTTP 400).
  keep(options.presencePenalty, 'presencePenalty', when: false);
  keep(options.frequencyPenalty, 'frequencyPenalty', when: false);
  return (config: config, warnings: warnings);
}

Map<String, dynamic>? _thinkingConfig(
  String modelId,
  LanguageModelV4CallOptions options,
  List<LanguageModelV4Warning> warnings,
) {
  final requested = options.reasoning;
  final isSet = requested != LanguageModelV4Reasoning.providerDefault;
  final googleOptions = options.providerOptions?['google'];
  final rawTop = googleOptions?['thinkingConfig'];
  if (rawTop != null && rawTop is! Map) {
    warnings.add(
      const LanguageModelV4UnsupportedWarning(
        feature: 'thinkingConfig',
        details: 'thinkingConfig in the provider options must be a map.',
      ),
    );
  }
  final rawGenConfig = googleOptions?['generationConfig'];
  final rawNested = rawGenConfig is Map ? rawGenConfig['thinkingConfig'] : null;
  final native = rawTop is Map ? rawTop : (rawNested is Map ? rawNested : null);
  if (native != null) {
    if (isSet &&
        native['thinkingLevel'] == null &&
        native['thinkingBudget'] == null) {
      final setting = isLegacyGemini(modelId)
          ? 'thinkingBudget'
          : 'thinkingLevel';
      warnings.add(
        LanguageModelV4CompatibilityWarning(
          feature: 'reasoning',
          details:
              'thinkingConfig in the provider options is sent as it is, so '
              'the "${requested.name}" effort was not applied. Add $setting '
              'to thinkingConfig instead.',
        ),
      );
    }
    return rawTop is Map ? rawTop.cast<String, dynamic>() : null;
  }
  if (!isSet) return null;
  if (isLegacyGemini(modelId)) {
    return {'thinkingBudget': _thinkingBudget(modelId, options)};
  }

  final levels = _thinkingLevels(bareGoogleModelId(modelId));
  // The highest supported level that does not exceed the requested one.
  final level = levels.lastWhere(
    (level) => level.index <= requested.index,
    orElse: () => levels.first,
  );
  if (level != requested) {
    warnings.add(
      LanguageModelV4CompatibilityWarning(
        feature: 'reasoning',
        details: requested == LanguageModelV4Reasoning.none
            ? '$modelId cannot turn thinking off, so "${level.name}" was sent.'
            : '$modelId does not support the "${requested.name}" effort, so '
                  '"${level.name}" was sent.',
      ),
    );
  }
  return {'thinkingLevel': level.name};
}

int _thinkingBudget(String modelId, LanguageModelV4CallOptions options) {
  final fraction = switch (options.reasoning) {
    LanguageModelV4Reasoning.minimal => 0.02,
    LanguageModelV4Reasoning.low => 0.10,
    LanguageModelV4Reasoning.medium => 0.30,
    LanguageModelV4Reasoning.high => 0.60,
    LanguageModelV4Reasoning.xhigh => 0.90,
    LanguageModelV4Reasoning.providerDefault ||
    LanguageModelV4Reasoning.none => 0,
  };
  if (fraction == 0) return 0;
  final id = bareGoogleModelId(modelId);
  // 2.5 Flash-Lite rejects a budget from 1 to 511.
  final minimum = id.contains('2.5-flash-lite') ? 512 : 0;
  final maximum = id.contains('2.5-pro') ? 32768 : 24576;
  final output = options.maxOutputTokens ?? 65536;
  return (output * fraction).round().clamp(minimum, maximum);
}

/// Adds a hint to an [error] that says [modelId] does not exist. The API's own
/// message, status and body are kept.
AiSdkError withMissingModelHint(AiSdkError error, String modelId) {
  final bare = bareGoogleModelId(modelId);
  if (error is! AiApiCallError ||
      error.statusCode != 404 && error.statusCode != 410 ||
      bare.isEmpty ||
      !error.message.toLowerCase().contains(bare)) {
    return error;
  }
  return AiApiCallError(
    '${error.message}\nIf Google has retired this model, '
    'https://aistudio.google.com/docs/deprecations lists its replacement.',
    statusCode: error.statusCode,
    url: error.url,
    responseBody: error.responseBody,
    responseHeaders: error.responseHeaders,
    type: error.type,
    code: error.code,
    isRetryable: error.isRetryable,
    cause: error.cause,
  );
}
