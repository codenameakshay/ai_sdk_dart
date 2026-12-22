import 'anthropic_model_limits.dart';

/// Typed thinking options for Anthropic language models.
///
/// These options are fitted to the model. When a model does not support the
/// requested thinking type, the nearest supported one is sent and the result
/// has a warning:
/// - Claude 4.7 and later models have no thinking budget. [budgetTokens]
///   becomes adaptive thinking at the effort you set, or at the model's default
///   effort. Without `maxOutputTokens`, the output limit is 16000, or the
///   budget plus 1024 if that is more, at most 128000.
/// - Claude 4.5 and earlier models have no adaptive thinking. [adaptive]
///   becomes a token budget.
/// - Some models always think. For them, `enabled: false` sends no thinking
///   type, and `low` effort unless you set one.
///
/// To send a `thinking` value without this, write the map yourself:
/// `{'anthropic': {'thinking': {'type': 'enabled', 'budget_tokens': 2048}}}`.
/// The two are told apart by the map that [toMap] returns, so pass that map on
/// directly. A copy of it made through JSON counts as a raw value.
///
/// Pass the result of [toMap] in [LanguageModelV4CallOptions.providerOptions]
/// under the `'anthropic'` key:
///
/// ```dart
/// await generateText(
///   model: anthropic('claude-haiku-5-5'),
///   prompt: 'Think step by step…',
///   providerOptions: {
///     'anthropic': AnthropicThinkingOptions(adaptive: true).toMap(),
///   },
/// );
/// ```
class AnthropicThinkingOptions {
  const AnthropicThinkingOptions({
    this.budgetTokens,
    this.enabled = true,
    this.speed,
    this.adaptive = false,
  });

  /// Token budget for extended thinking.
  ///
  /// When set, the model may use up to this many tokens for internal reasoning
  /// before producing its response. Must be at least 1024 and less than
  /// `maxOutputTokens`; the request throws an [ArgumentError] otherwise.
  ///
  /// Only Claude 4.6 and earlier models have a budget. For later models use
  /// [adaptive] with [AnthropicLanguageModelOptions.effort].
  ///
  /// If [enabled] is `false` this field is ignored.
  final int? budgetTokens;

  /// Whether extended thinking is enabled.
  ///
  /// Defaults to `true`. Set to `false` to explicitly disable thinking and
  /// prefer a faster, non-thinking response. Claude Haiku 5.5, Sonnet 5.5 and
  /// Opus 5 allow that only at `high` effort or lower, so a higher effort is
  /// lowered.
  final bool enabled;

  /// Request a faster response at the cost of thinking depth.
  ///
  /// When set to `'fast'`, thinking is disabled ([enabled] is treated as
  /// `false`). Use this when latency matters more than reasoning quality.
  /// Any other value (or `null`) uses the default behaviour determined by
  /// [enabled] and [budgetTokens].
  ///
  /// This is not Anthropic's fast mode, which has its own price.
  final String? speed;

  /// Use Anthropic's adaptive thinking mode. When enabled, Anthropic chooses
  /// the reasoning budget for the request; [budgetTokens] is ignored.
  final bool adaptive;

  /// Serialises this object to the `thinking` map expected by the Anthropic API.
  ///
  /// Returns a map suitable for use as the value of `providerOptions['anthropic']`.
  Map<String, dynamic> toMap() {
    final isEnabled = speed == 'fast' ? false : enabled;
    return {
      'thinking': TypedThinking({
        'type': adaptive && speed != 'fast'
            ? 'adaptive'
            : (isEnabled ? 'enabled' : 'disabled'),
        if (!(adaptive && speed != 'fast') && isEnabled && budgetTokens != null)
          'budget_tokens': budgetTokens,
      }),
    };
  }
}

/// Typed prompt cache control for Anthropic messages and content parts.
class AnthropicCacheControlOptions {
  const AnthropicCacheControlOptions({this.ttl});

  /// Cache lifetime. Anthropic supports `'5m'` and `'1h'`.
  final String? ttl;

  /// Serialises this object to the Anthropic `cache_control` map.
  Map<String, dynamic> toMap() => {
    'cache_control': {'type': 'ephemeral', if (ttl != null) 'ttl': ttl},
  };
}

/// Typed provider options for Anthropic language models — general purpose.
///
/// Wraps common Anthropic-specific request parameters.
///
/// ```dart
/// await generateText(
///   model: anthropic('claude-haiku-5-5'),
///   prompt: 'Hello',
///   providerOptions: {
///     'anthropic': AnthropicLanguageModelOptions(
///       thinking: AnthropicThinkingOptions(adaptive: true),
///       effort: 'high',
///     ).toMap(),
///   },
/// );
/// ```
class AnthropicLanguageModelOptions {
  const AnthropicLanguageModelOptions({
    this.thinking,
    this.cacheControl,
    this.effort,
  });

  /// Extended thinking configuration.
  final AnthropicThinkingOptions? thinking;

  /// Prompt cache breakpoint configuration.
  final AnthropicCacheControlOptions? cacheControl;

  /// How much work goes into the response, thinking included: `low`, `medium`,
  /// `high`, `xhigh` or `max`. Sent as `output_config.effort`.
  ///
  /// Defaults to the model's own default. A level that the model does not
  /// support becomes the next lower one, and a model without effort levels gets
  /// none. Both add a warning. When set, the portable `reasoning` option is
  /// ignored.
  final String? effort;

  /// Serialises this object to a map for use in [providerOptions].
  Map<String, dynamic> toMap() => {
    if (thinking != null) ...thinking!.toMap(),
    if (cacheControl != null) ...cacheControl!.toMap(),
    if (effort != null) 'effort': effort,
  };
}
