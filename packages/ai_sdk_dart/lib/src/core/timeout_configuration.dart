/// Time limits for a run. A limit that is null does not count.
///
/// ```dart
/// timeout: const TimeoutConfiguration(
///   total: Duration(minutes: 2),
///   firstChunk: Duration(seconds: 20),
///   tool: Duration(seconds: 30),
/// ),
/// ```
///
/// A run that passes a limit ends with a `TimeoutException`. It is not tried
/// again.
class TimeoutConfiguration {
  /// Creates limits. Without arguments, there are none.
  const TimeoutConfiguration({
    this.total,
    this.step,
    this.firstChunk,
    this.chunk,
    this.tool,
    this.tools = const {},
  });

  /// The limit for the whole run, with all steps, retries and tools.
  final Duration? total;

  /// The limit for the model's part of one step, with its retries. The time of
  /// the tools does not count.
  final Duration? step;

  /// The longest wait until the model starts to answer. For [streamText] only.
  final Duration? firstChunk;

  /// The longest silence between two parts of the answer, after the first one.
  /// For [streamText] only.
  final Duration? chunk;

  /// The limit for one tool call, with the time that `needsApproval` takes. The
  /// time that the user takes to answer does not count.
  final Duration? tool;

  /// Limits for some tools, by name. They win over [tool].
  final Map<String, Duration> tools;

  /// The limit for the tool [toolName]: its entry in [tools], or else [tool].
  Duration? toolTimeoutFor(String toolName) => tools[toolName] ?? tool;
}
