/// Telemetry configuration and interfaces for the AI SDK Dart.
///
/// Mirrors `experimental_telemetry` from the JS AI SDK v6.
///
/// Usage with a custom recorder:
/// ```dart
/// final result = await generateText(
///   model: model,
///   prompt: 'Hello',
///   telemetry: TelemetrySettings(
///     isEnabled: true,
///     functionId: 'my-chat-function',
///     metadata: {'userId': 'user-123', 'sessionId': 'sess-456'},
///     recorder: MyTelemetryRecorder(),
///   ),
/// );
/// ```
library;

/// An attribute value acceptable in telemetry metadata.
///
/// Mirrors the OpenTelemetry `AttributeValue` type.
typedef TelemetryAttributeValue = Object?; // String | num | bool | List

/// Attribute names for spans and metrics. None of them holds a prompt or an
/// answer.
///
/// [generateText], [streamText] and [streamObject] set only some of them. The
/// others are names for your own spans, so that all tools read the same ones.
abstract final class AiTelemetryKeys {
  /// The provider, such as `anthropic`. On each span and metric.
  static const modelProvider = 'ai.model.provider';

  /// The model. On each span and metric. A metric has the model of the latest
  /// step.
  static const modelId = 'ai.model.id';

  /// For your own spans. The SDK does not set it.
  static const stepIndex = 'ai.step.index';

  /// How many steps the run had. On the span of a text run that succeeded.
  static const stepCount = 'ai.step.count';

  /// For your own spans. The SDK does not set it.
  static const toolName = 'ai.tool.name';

  /// For your own spans. The SDK does not set it: see
  /// [AiTelemetryMetrics.firstMeaningfulMs].
  static const firstTokenMs = 'ai.latency.firstTokenMs';

  /// For your own spans. The SDK does not set it: see
  /// [AiTelemetryMetrics.retryCount].
  static const retryCount = 'ai.retry.count';

  /// For your own spans. The SDK does not set it.
  static const queueWaitMs = 'ai.queue.waitMs';

  /// For your own spans. The SDK does not set it: see
  /// [AiTelemetryMetrics.cancelled].
  static const cancelled = 'ai.cancelled';

  /// The input tokens of all steps. On the span of a text run that succeeded,
  /// and null when the provider did not report them.
  static const promptTokens = 'ai.usage.promptTokens';

  /// The output tokens of all steps. On the span of a text run that succeeded,
  /// and null when the provider did not report them.
  static const completionTokens = 'ai.usage.completionTokens';

  /// For your own spans. The SDK does not set it.
  static const cacheReadTokens = 'ai.cache.readTokens';

  /// For your own spans. The SDK does not set it.
  static const cacheWriteTokens = 'ai.cache.writeTokens';

  /// The function that ran, such as `generateText`. On each metric.
  static const operation = 'ai.operation';

  /// `success`, `failure` or `cancelled`. On [AiTelemetryMetrics.totalMs].
  static const operationStatus = 'ai.operation.status';
}

/// Names of the metrics that a [TelemetryMetricSink] gets. None of them holds a
/// prompt or an answer.
abstract final class AiTelemetryMetrics {
  /// Milliseconds until the first part with content, such as text, reasoning or
  /// a tool call. For [streamObject], until the first text. Not for
  /// [generateText].
  static const firstMeaningfulMs = 'ai.latency.firstMeaningfulMs';

  /// Milliseconds of the whole run, also when it failed.
  static const totalMs = 'ai.latency.totalMs';

  /// How many requests were tried again, in all steps. Only for a text run that
  /// succeeded.
  static const retryCount = 'ai.retry.count';

  /// How many tool calls the model made, in all steps. Only for a
  /// [generateText] run that succeeded.
  static const toolCount = 'ai.tool.count';

  /// How many steps the run had. Only for a text run that succeeded.
  static const stepCount = 'ai.step.count';

  /// 1 when the caller's `abortSignal` ended the run.
  static const cancelled = 'ai.cancelled';

  /// 1 when the run succeeded.
  static const success = 'ai.operation.success';

  /// 1 when the run failed or timed out.
  static const failure = 'ai.operation.failure';

  /// 1 when the provider reported tokens, or else 0. Only for a run that
  /// succeeded.
  static const usageKnown = 'ai.usage.known';
}

/// One measurement of a run.
class TelemetryMetric {
  /// Creates a metric.
  const TelemetryMetric({
    required this.name,
    required this.value,
    this.attributes = const {},
  });

  /// One of [AiTelemetryMetrics].
  final String name;

  /// The number. Its unit is part of the name.
  final num value;

  /// The settings' `metadata`, names of [AiTelemetryKeys], and [name] as
  /// `ai.metric.name`, after [TelemetrySettings.redactAttribute].
  final Map<String, TelemetryAttributeValue> attributes;
}

/// Receives the metrics of your runs. Implement it to send them to your
/// monitoring service.
abstract interface class TelemetryMetricSink {
  /// Takes one metric. It runs inside the run, so return fast.
  ///
  /// An error that it throws goes to [TelemetrySettings.onDiagnostic] and does
  /// not disturb the run.
  void record(TelemetryMetric metric);
}

/// A [TelemetryMetricSink] that calls a function.
class CallbackTelemetryMetricSink implements TelemetryMetricSink {
  /// Creates a sink that calls [callback] for each metric.
  const CallbackTelemetryMetricSink(this.callback);

  /// Gets each metric.
  final void Function(TelemetryMetric metric) callback;

  @override
  void record(TelemetryMetric metric) => callback(metric);
}

/// A lightweight telemetry span returned by [TelemetryRecorder.startSpan].
///
/// Implement this interface to integrate with any tracing backend.
abstract interface class TelemetrySpan {
  /// Sets one attribute. The value can be a string, a number, a boolean, a list
  /// or null.
  void setAttribute(String key, TelemetryAttributeValue value);

  /// Record an exception or error event.
  void recordException(Object error, {StackTrace? stackTrace});

  /// End the span; optionally mark it as failed with [error].
  void end({Object? error});
}

/// Hook interface for tracing AI SDK calls.
///
/// Implement this to bridge into OpenTelemetry, Sentry, Datadog, or any
/// custom telemetry backend.  Passed via [TelemetrySettings.recorder].
abstract interface class TelemetryRecorder {
  /// Called at the start of a generation call.
  ///
  /// [name] is the span name (e.g. `'ai.generateText'`).
  /// [attributes] contains the initial set of attributes.
  /// Returns a [TelemetrySpan] that will be ended when the call finishes.
  TelemetrySpan startSpan(
    String name, {
    Map<String, TelemetryAttributeValue> attributes,
  });
}

/// Settings that enable telemetry recording for a generation call.
///
/// Pass to `telemetry` on [generateText] or [streamText].
///
/// All fields are optional except [isEnabled] (defaults to `false`).
///
/// Example:
/// ```dart
/// TelemetrySettings(
///   isEnabled: true,
///   functionId: 'chat-completion',
///   metadata: {'userId': 'abc', 'plan': 'pro'},
/// )
/// ```
class TelemetrySettings {
  /// Creates settings. Telemetry is off unless [isEnabled] is true.
  const TelemetrySettings({
    this.isEnabled = false,
    this.functionId,
    this.metadata = const {},
    this.recorder,
    this.metricSink,
    this.captureInputs = false,
    this.captureOutputs = false,
    this.captureExceptionDetails = false,
    this.redactAttribute,
    this.onDiagnostic,
  });

  /// Whether telemetry is enabled for this call.
  final bool isEnabled;

  /// An identifier for the span / function being traced.
  ///
  /// Appears as the `ai.telemetry.functionId` attribute.
  final String? functionId;

  /// Your own attributes, for each span and each metric of the call. The values
  /// have to be strings, numbers, booleans or lists of them.
  final Map<String, TelemetryAttributeValue> metadata;

  /// Gets one span for each call. Null records no spans. Metrics still go to
  /// [metricSink].
  final TelemetryRecorder? recorder;

  /// Gets the metrics of the call. Null records none.
  final TelemetryMetricSink? metricSink;

  /// Lets attributes with private input through. False by default.
  ///
  /// These are `ai.prompt`, `ai.request.body` and `ai.tool.input`. The SDK
  /// itself sets only `ai.prompt`, and only when you pass a `prompt`.
  final bool captureInputs;

  /// Lets attributes with private output through. False by default.
  ///
  /// These are `ai.output`, `ai.response.body` and `ai.tool.output`. The SDK
  /// itself sets none of them.
  final bool captureOutputs;

  /// Gives the recorder the error itself, with its message and stack trace.
  /// False by default: it then gets only the name of the error's type.
  final bool captureExceptionDetails;

  /// Changes an attribute before it leaves the app. Return null to drop it. One
  /// for which it throws is dropped too.
  final TelemetryAttributeValue? Function(
    String key,
    TelemetryAttributeValue value,
  )?
  redactAttribute;

  /// Receives exporter/recorder failures without affecting generation.
  final void Function(Object error)? onDiagnostic;
}

/// Sends [metric] to the sink of [settings], with their metadata. The SDK calls
/// it for each run.
///
/// Does nothing when telemetry is off, and never throws.
void recordTelemetryMetric(
  TelemetrySettings? settings,
  TelemetryMetric metric,
) {
  try {
    if (settings?.isEnabled == true) {
      final attributes = <String, TelemetryAttributeValue>{
        ...settings!.metadata,
        ...metric.attributes,
        'ai.metric.name': metric.name,
      };
      final filtered = _filterTelemetryAttributes(settings, attributes);
      settings.metricSink?.record(
        TelemetryMetric(
          name: metric.name,
          value: metric.value,
          attributes: filtered,
        ),
      );
    }
  } catch (error) {
    _reportTelemetryDiagnostic(settings, error);
  }
}

// ---------------------------------------------------------------------------
// No-op implementations used internally when no real recorder is wired up.
// ---------------------------------------------------------------------------

class _NoOpSpan implements TelemetrySpan {
  const _NoOpSpan();

  @override
  void setAttribute(String key, TelemetryAttributeValue value) {}

  @override
  void recordException(Object error, {StackTrace? stackTrace}) {}

  @override
  void end({Object? error}) {}
}

// ---------------------------------------------------------------------------
// Internal helpers used by generateText / streamText
// ---------------------------------------------------------------------------

/// Start a telemetry span for a generation call.
///
/// Returns a no-op span if telemetry is disabled or no recorder is provided.
TelemetrySpan startTelemetrySpan(
  TelemetrySettings? settings, {
  required String spanName,
  required Map<String, TelemetryAttributeValue> attributes,
}) {
  if (settings == null || !settings.isEnabled) return const _NoOpSpan();

  final recorder = settings.recorder;
  if (recorder == null) return const _NoOpSpan();
  final allAttributes = {
    if (settings.functionId != null)
      'ai.telemetry.functionId': settings.functionId,
    ...settings.metadata,
    ...attributes,
  };

  final filtered = _filterTelemetryAttributes(settings, allAttributes);
  try {
    return _SafeTelemetrySpan(
      recorder.startSpan(spanName, attributes: filtered),
      settings: settings,
    );
  } catch (error) {
    _reportTelemetryDiagnostic(settings, error);
    return const _NoOpSpan();
  }
}

class _SafeTelemetrySpan implements TelemetrySpan {
  _SafeTelemetrySpan(this._inner, {required this.settings});
  final TelemetrySpan _inner;
  final TelemetrySettings settings;

  @override
  void setAttribute(String key, TelemetryAttributeValue value) {
    try {
      final filtered = _filterTelemetryAttributes(settings, {key: value});
      if (filtered.containsKey(key)) {
        _inner.setAttribute(key, filtered[key]);
      }
    } catch (error) {
      _reportTelemetryDiagnostic(settings, error);
    }
  }

  @override
  void recordException(Object error, {StackTrace? stackTrace}) {
    try {
      _inner.recordException(
        settings.captureExceptionDetails ? error : _TelemetryErrorType(error),
        stackTrace: settings.captureExceptionDetails ? stackTrace : null,
      );
    } catch (error) {
      _reportTelemetryDiagnostic(settings, error);
    }
  }

  @override
  void end({Object? error}) {
    try {
      _inner.end(
        error: error == null
            ? null
            : (settings.captureExceptionDetails
                  ? error
                  : _TelemetryErrorType(error)),
      );
    } catch (error) {
      _reportTelemetryDiagnostic(settings, error);
    }
  }
}

void _reportTelemetryDiagnostic(TelemetrySettings? settings, Object error) {
  try {
    settings?.onDiagnostic?.call(error);
  } catch (_) {}
}

Map<String, TelemetryAttributeValue> _filterTelemetryAttributes(
  TelemetrySettings settings,
  Map<String, TelemetryAttributeValue> attributes,
) {
  final filtered = <String, TelemetryAttributeValue>{};
  for (final entry in attributes.entries) {
    final key = entry.key.toLowerCase();
    final isInput = _hasContentPrefix(key, const [
      'ai.prompt',
      'ai.request.body',
      'ai.tool.input',
    ]);
    final isOutput = _hasContentPrefix(key, const [
      'ai.output',
      'ai.response.body',
      'ai.tool.output',
    ]);
    if ((isInput && !settings.captureInputs) ||
        (isOutput && !settings.captureOutputs)) {
      continue;
    }
    if (settings.redactAttribute == null) {
      filtered[entry.key] = entry.value;
      continue;
    }
    try {
      final redacted = settings.redactAttribute!(entry.key, entry.value);
      if (redacted != null) filtered[entry.key] = redacted;
    } catch (_) {}
  }
  return filtered;
}

bool _hasContentPrefix(String key, List<String> prefixes) {
  for (final prefix in prefixes) {
    if (key == prefix || key.startsWith('$prefix.')) return true;
  }
  return false;
}

class _TelemetryErrorType {
  _TelemetryErrorType(Object error) : type = error.runtimeType.toString();
  final String type;

  @override
  String toString() => type;
}
