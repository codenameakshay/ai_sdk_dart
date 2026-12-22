import 'dart:collection';
import 'dart:math';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

// Which settings Claude models reject under API version 2023-06-01, checked on
// 2026-12-23 against these pages of https://platform.claude.com/docs/en:
// build-with-claude/thinking/reference/configuration,
// build-with-claude/extended-thinking/reference, build-with-claude/effort and
// agents-and-tools/tool-use/define-tools#forcing-tool-use.
//
// An id without `claude-` (another vendor behind a custom base URL) is sent
// unchanged. A Claude id without a readable version gets the limits of the
// newest models, except the old `claude-instant` family.

/// The `thinking` value of the typed options.
///
/// It serialises like the raw API field. The type tells the two apart: a typed
/// value is fitted to the model, and a raw map is sent as it is.
class TypedThinking extends MapView<String, dynamic> {
  TypedThinking(super.map);
}

const _allEfforts = ['low', 'medium', 'high', 'xhigh', 'max'];

class _Claude {
  _Claude(this.name, this.version);

  /// Returns null when [modelId] is not a Claude model.
  static _Claude? parse(String modelId) {
    final id = modelId.toLowerCase();
    if (!id.contains('claude-')) return null;
    // A date such as `-20251001` is too long to be read as a version.
    final match = RegExp(
      r'claude-((?:[a-z]+-)*)(\d{1,2})(?:[-.](\d{1,2}))?(?!\d)',
    ).firstMatch(id);
    if (match == null) {
      if (id.contains('claude-instant')) return _Claude('instant', 100);
      return _Claude(id.contains('mythos-preview') ? 'preview' : '', 9999);
    }
    return _Claude(
      match[1]!.replaceFirst(RegExp(r'-$'), ''),
      int.parse(match[2]!) * 100 + int.parse(match[3] ?? '0'),
    );
  }

  final String name;

  /// Major version times 100, plus the minor version: Claude Opus 4.6 is 406.
  final int version;

  bool get _isPreview => name == 'preview';

  bool get acceptsAdaptive => version >= 406;
  bool get acceptsBudget => version <= 406 || _isPreview;
  bool get acceptsSampling => version <= 406;

  /// Whether sampling settings limit each other and depend on thinking. The
  /// docs no longer cover earlier models, so requests to them stay unchanged.
  bool get limitsSampling => version >= 405;
  bool get thinksByDefault => version >= 500;

  /// The `thinking.type` that turns thinking off, or null for a model that
  /// always thinks.
  String? get thinkingOff => switch ((name, version)) {
    (_, < 400) ||
    ('opus' || 'sonnet' || 'haiku', < 505) ||
    ('haiku', 505) => 'disabled',
    ('sonnet', 505) => 'between_tools',
    _ => null,
  };

  /// Whether thinking can be off only at `high` effort or lower.
  bool get offNeedsHighEffortOrLower =>
      version == 505 || (name, version) == ('opus', 500);

  List<String> get efforts => switch ((name, version)) {
    ('opus', 405) => const ['low', 'medium', 'high'],
    (_, < 406) => const [],
    (_, 406) || ('preview', _) => const ['low', 'medium', 'high', 'max'],
    _ => _allEfforts,
  };
}

/// The settings to send for one request, after [fitAnthropicOptions].
typedef FittedAnthropicOptions = ({
  Map<String, dynamic>? thinking,
  String? effort,
  int maxTokens,
  double? temperature,
  double? topP,
  int? topK,
  List<LanguageModelV4Warning> warnings,
});

/// Drops or maps the settings of [options] that [modelId] rejects, with one
/// warning for each change.
///
/// [thinking] and [effort] come from the Anthropic provider options. A
/// [thinking] map that is not a [TypedThinking] is a raw API value and is never
/// changed.
///
/// A forced tool choice and a final assistant message are not handled here. No
/// replacement keeps what they promise, so the API's own error is better.
///
/// Throws an [ArgumentError] when a thinking budget that will be sent is not an
/// integer, is below 1024, or does not fit in the output limit.
FittedAnthropicOptions fitAnthropicOptions(
  String modelId,
  LanguageModelV4CallOptions options, {
  Map<String, dynamic>? thinking,
  String? effort,
}) {
  final model = _Claude.parse(modelId);
  final warnings = <LanguageModelV4Warning>[];
  void dropped(String feature, String details) => warnings.add(
    LanguageModelV4UnsupportedWarning(feature: feature, details: details),
  );
  void mapped(String feature, String details) => warnings.add(
    LanguageModelV4CompatibilityWarning(feature: feature, details: details),
  );

  // The portable level applies only when no native effort is set.
  var thinkingFeature = 'thinking';
  var generatedBudget = false;
  if (effort == null) {
    final portable = _portableReasoning(options, model);
    if (thinking == null && portable.thinking != null) {
      thinking = TypedThinking(portable.thinking!);
      thinkingFeature = 'reasoning';
      generatedBudget = portable.thinking!['type'] == 'enabled';
    }
    effort = portable.effort;
  }

  int? replacedBudget;
  if (thinking is TypedThinking && model != null) {
    final type = thinking['type'];
    final budget = thinking['budget_tokens'] as int?;
    if (type == 'disabled') {
      final off = model.thinkingOff;
      if (off == null) {
        thinking = null;
        effort ??= 'low';
        mapped(
          thinkingFeature,
          '$modelId always thinks, so thinking was not turned off. To make it '
          'think less, "low" effort was sent unless you set one.',
        );
      } else if (off != type) {
        thinking = {'type': off};
        mapped(
          thinkingFeature,
          '$modelId does not support disabled thinking, so "$off" was sent. '
          'It skips the thinking before the answer.',
        );
      }
      if (off != null &&
          model.offNeedsHighEffortOrLower &&
          (effort == 'xhigh' || effort == 'max')) {
        mapped(
          'effort',
          '$modelId supports "$effort" effort only with thinking on, so '
              '"high" was sent.',
        );
        effort = 'high';
      }
    } else if (type == 'enabled' &&
        model.acceptsAdaptive &&
        (budget == null || !model.acceptsBudget)) {
      thinking = {'type': 'adaptive'};
      replacedBudget = budget;
      mapped(
        thinkingFeature,
        budget == null
            ? '$modelId needs a token budget for enabled thinking, so adaptive '
                  'thinking was sent.'
            : '$modelId does not support a thinking budget, so adaptive '
                  'thinking was sent. Set effort to control how much it '
                  'thinks.',
      );
    } else if (!model.acceptsAdaptive && budget == null) {
      final limit = options.maxOutputTokens ?? _generatedBudgetMaxTokens;
      if (limit > _minimumBudget) {
        thinking = _budget(limit, 0.30);
        generatedBudget = true;
        mapped(
          thinkingFeature,
          '$modelId thinks only with a token budget, so a budget of '
          '${thinking['budget_tokens']} was sent.',
        );
      } else {
        thinking = null;
        dropped(
          thinkingFeature,
          '$modelId thinks only with a token budget of at least '
          '$_minimumBudget, which does not fit in maxOutputTokens.',
        );
      }
    }
    final toolChoice = options.toolChoice;
    if (thinking?['type'] == 'enabled' &&
        (toolChoice is ToolChoiceRequired ||
            toolChoice is ToolChoiceSpecific)) {
      thinking = null;
      dropped(
        thinkingFeature,
        'A thinking budget cannot be used when toolChoice forces a tool call, '
        'so thinking was turned off.',
      );
    }
  }

  if (effort != null && model != null) {
    final supported = model.efforts;
    final requested = _allEfforts.indexOf(effort);
    if (supported.isEmpty) {
      dropped('effort', '$modelId does not support effort.');
      effort = null;
    } else if (requested >= 0 && !supported.contains(effort)) {
      final nearest = supported.lastWhere(
        (level) => _allEfforts.indexOf(level) < requested,
      );
      mapped(
        'effort',
        '$modelId does not support "$effort" effort, so "$nearest" was sent.',
      );
      effort = nearest;
    }
  }

  var temperature = options.temperature;
  var topP = options.topP;
  var topK = options.topK;
  if (model != null) {
    final thinks = const ['enabled', 'adaptive'].contains(thinking?['type']);
    final why = model.acceptsSampling
        ? '$modelId does not support this value with thinking on.'
        : '$modelId does not support sampling settings.';
    if (temperature != null) {
      if (!model.acceptsSampling ||
          model.limitsSampling && thinks && temperature != 1) {
        dropped('temperature', why);
        temperature = null;
      } else if (temperature > 1) {
        mapped('temperature', 'Claude accepts at most 1, so 1 was sent.');
        temperature = 1;
      }
    }
    if (topP != null) {
      final conflicts = temperature != null && model.limitsSampling;
      if (!model.acceptsSampling ||
          conflicts ||
          model.limitsSampling && thinks && topP < 0.95) {
        dropped(
          'topP',
          conflicts
              ? '$modelId does not support topP together with temperature.'
              : why,
        );
        topP = null;
      }
    }
    if (topK != null && (!model.acceptsSampling || thinks)) {
      dropped('topK', why);
      topK = null;
    }
  }

  for (final (feature, value) in [
    ('presencePenalty', options.presencePenalty),
    ('frequencyPenalty', options.frequencyPenalty),
    ('seed', options.seed),
  ]) {
    if (value != null) {
      dropped(feature, 'The Anthropic API has no such setting.');
    }
  }

  return (
    thinking: thinking,
    effort: effort,
    maxTokens: _maxTokens(
      requested: options.maxOutputTokens,
      thinking: thinking,
      generatedBudget: generatedBudget,
      replacedBudget: replacedBudget,
    ),
    temperature: temperature,
    topP: topP,
    topK: topK,
    warnings: warnings,
  );
}

const _minimumBudget = 1024;

/// The output limit of a request whose thinking budget this package chose.
const _generatedBudgetMaxTokens = 4096;

/// The highest output limit of the models that reject a thinking budget.
const _highestMaxTokens = 128000;

Map<String, dynamic> _budget(int maxTokens, double fraction) => {
  'type': 'enabled',
  'budget_tokens': (maxTokens * fraction).round().clamp(
    _minimumBudget,
    maxTokens,
  ),
};

({Map<String, dynamic>? thinking, String? effort}) _portableReasoning(
  LanguageModelV4CallOptions options,
  _Claude? model,
) {
  final reasoning = options.reasoning;
  if (reasoning == LanguageModelV4Reasoning.providerDefault) {
    return (thinking: null, effort: null);
  }
  if (model != null && model.acceptsAdaptive) {
    if (reasoning == LanguageModelV4Reasoning.none) {
      return (
        thinking: model.thinksByDefault ? {'type': 'disabled'} : null,
        effort: 'low',
      );
    }
    return (
      thinking: {'type': 'adaptive'},
      effort: switch (reasoning) {
        LanguageModelV4Reasoning.medium => 'medium',
        LanguageModelV4Reasoning.high => 'high',
        LanguageModelV4Reasoning.xhigh => 'max',
        _ => 'low',
      },
    );
  }
  if (reasoning == LanguageModelV4Reasoning.none) {
    return (thinking: {'type': 'disabled'}, effort: null);
  }
  final fraction = switch (reasoning) {
    LanguageModelV4Reasoning.low => 0.10,
    LanguageModelV4Reasoning.medium => 0.30,
    LanguageModelV4Reasoning.high => 0.60,
    LanguageModelV4Reasoning.xhigh => 0.90,
    _ => 0.02,
  };
  return (
    thinking: _budget(
      options.maxOutputTokens ?? _generatedBudgetMaxTokens,
      fraction,
    ),
    effort: null,
  );
}

int _maxTokens({
  required int? requested,
  required Map<String, dynamic>? thinking,
  required bool generatedBudget,
  required int? replacedBudget,
}) {
  final budget = thinking?['type'] == 'enabled'
      ? thinking!['budget_tokens']
      : null;
  if (budget != null && budget is! int) {
    throw ArgumentError.value(
      budget,
      'thinking.budget_tokens',
      'must be an integer',
    );
  }
  if (budget is int && budget < _minimumBudget) {
    throw ArgumentError.value(
      budget,
      'thinking.budget_tokens',
      'must be at least $_minimumBudget',
    );
  }
  if (budget is int && requested != null && budget >= requested) {
    throw ArgumentError.value(
      requested,
      'maxOutputTokens',
      'must be greater than thinking.budget_tokens ($budget)',
    );
  }

  const answer = 1024;
  if (requested != null) return requested;
  if (replacedBudget != null) {
    return min(max(replacedBudget, 0) + answer, _highestMaxTokens);
  }
  if (budget is! int) return answer;
  return generatedBudget ? _generatedBudgetMaxTokens : budget + answer;
}
