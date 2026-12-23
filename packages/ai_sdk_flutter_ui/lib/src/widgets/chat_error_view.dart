import 'package:material_ui/material_ui.dart';

import '../theme/ai_motion.dart';
import 'material_host.dart';
import 'ui_strings.dart';

/// An inline error banner with optional retry and dismiss actions.
///
/// Render it when a controller enters its error state — e.g. when
/// `ChatController.error` is non-null or `CompletionController.error` is set —
/// and wire [onRetry] to `regenerate()`/`complete(...)` and [onDismiss] to
/// `clearError()`. It eases in on appear; the actions answer a press with a
/// light haptic.
///
/// Pure presentation: it reads only its inputs and themes via
/// `Theme.of(context)`.
///
/// ```dart
/// if (controller.error != null)
///   ChatErrorView(
///     error: controller.error!,
///     onRetry: controller.regenerate,
///     onDismiss: controller.clearError,
///   )
/// ```
class ChatErrorView extends StatelessWidget {
  /// Creates a banner. The text of an [error] can hold details that a user
  /// should not see: pass a [message] to show your own.
  const ChatErrorView({
    super.key,
    required this.error,
    this.message,
    this.onRetry,
    this.onDismiss,
    this.retryLabel,
  });

  /// The error to surface. Rendered via [Object.toString] unless [message] is
  /// given.
  final Object error;

  /// Optional human-friendly message shown instead of `error.toString()`.
  final String? message;

  /// When provided, a retry button is shown.
  final VoidCallback? onRetry;

  /// When provided, a dismiss (close) button is shown.
  final VoidCallback? onDismiss;

  /// Label for the retry button.
  final String? retryLabel;

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final strings = AiSdkUiStringsScope.of(context);
    final text = message ?? error.toString();
    final onRetry = this.onRetry;
    final onDismiss = this.onDismiss;

    return AiEntrance(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 20,
              color: scheme.onErrorContainer,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(
                  text,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ),
            if (onRetry != null)
              PressableScale(
                child: TextButton(
                  key: const ValueKey('chat-error-retry'),
                  onPressed: () {
                    AiHaptics.light();
                    onRetry();
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: scheme.onErrorContainer,
                  ),
                  child: Text(retryLabel ?? strings.retry),
                ),
              ),
            if (onDismiss != null)
              PressableScale(
                child: IconButton(
                  key: const ValueKey('chat-error-dismiss'),
                  tooltip: strings.dismiss,
                  onPressed: () {
                    AiHaptics.selection();
                    onDismiss();
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
