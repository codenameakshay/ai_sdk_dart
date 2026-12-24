import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/ai_motion.dart';
import '../tool_denial.dart';
import 'content_direction.dart';
import 'material_host.dart';
import 'pretty_json.dart';
import 'ui_strings.dart';

/// Renders a tool call — the tool name plus its pretty-printed JSON arguments —
/// and, when supplied, the matching tool result or error.
///
/// Feed it the parts from a streamed/generated turn:
///
/// ```dart
/// ToolCallCard(
///   call: toolCallPart,
///   result: toolResultPart, // optional
/// )
/// ```
///
/// Flat and hairline-bordered per the design system. When a result arrives its
/// status icon eases in (suppressed under reduced motion). Pure presentation:
/// it reads only the content-part fields and themes via `Theme.of(context)`.
class ToolCallCard extends StatelessWidget {
  /// Creates a card for a [call]. Without a [result], it shows only the name
  /// and the input.
  const ToolCallCard({super.key, required this.call, this.result});

  /// The tool call to render.
  final LanguageModelV4ToolCallPart call;

  /// Optional result for [call]. When [LanguageModelV4ToolResultPart.isError]
  /// is true, it is rendered in the error color.
  ///
  /// A call that was not allowed, with a [ToolResultOutputExecutionDenied], is no
  /// error: it has [AiSdkUiStrings.denied] in a neutral color. A reason shows
  /// when a person or the app gave one.
  final LanguageModelV4ToolResultPart? result;

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final result = this.result;
    final isError = result?.isError ?? false;
    // A choice of the user, or a rule, and not a fault.
    final denial = isError ? denialReason(result!.output) : null;
    final strings = AiSdkUiStringsScope.of(context);

    return Semantics(
      container: true,
      label: strings.toolCall(call.toolName),
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        elevation: 0,
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.build_circle_outlined,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      call.toolName,
                      style: textTheme.titleSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CodeBlock(text: prettyJson(call.input)),
              if (denial != null)
                ..._denied(context, denial)
              else if (result != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  label: isError ? strings.toolError : strings.toolResult,
                  child: Row(
                    children: [
                      TweenAnimationBuilder<double>(
                        key: ValueKey(isError),
                        tween: Tween(begin: 0.6, end: 1),
                        duration: AiMotion.duration(context, AiMotion.quick),
                        curve: AiMotion.gentle,
                        builder: (context, scale, child) =>
                            Transform.scale(scale: scale, child: child),
                        child: Icon(
                          isError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 16,
                          color: isError ? scheme.error : scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isError ? strings.error : strings.result,
                        style: textTheme.labelMedium?.copyWith(
                          color: isError
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                CodeBlock(
                  text: _stringifyOutput(result.output),
                  background: isError ? scheme.errorContainer : null,
                  foreground: isError ? scheme.onErrorContainer : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static List<Widget> _denied(BuildContext context, String reason) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final textTheme = Theme.of(context).textTheme;
    final strings = AiSdkUiStringsScope.of(context);
    return [
      const SizedBox(height: 12),
      Semantics(
        label: strings.toolDenied,
        child: Row(
          children: [
            Icon(Icons.do_not_disturb_on_outlined, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              strings.denied,
              style: textTheme.labelMedium?.copyWith(color: color),
            ),
          ],
        ),
      ),
      if (reason.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          reason,
          textDirection: contentDirection(reason),
          style: textTheme.bodyMedium?.copyWith(color: color),
        ),
      ],
    ];
  }

  static String _stringifyOutput(LanguageModelV4ToolResultOutput output) =>
      switch (output) {
        ToolResultOutputText(:final text) ||
        ToolResultOutputErrorText(:final text) => text,
        // A saved chat can have text as JSON. Quotes are not part of it.
        ToolResultOutputJson(value: final String text) ||
        ToolResultOutputErrorJson(value: final String text) => text,
        ToolResultOutputJson(:final value) ||
        ToolResultOutputErrorJson(:final value) => prettyJson(value),
        ToolResultOutputExecutionDenied(:final reason) => reason,
        ToolResultOutputContent(:final parts) =>
          parts.map((p) => p.runtimeType).join(', '),
      };
}
