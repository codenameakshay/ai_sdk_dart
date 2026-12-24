import 'package:material_ui/material_ui.dart';

import '../error_text.dart';
import '../theme/ai_motion.dart';
import 'content_direction.dart';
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

  /// The error to surface, unless [message] is given.
  ///
  /// For an error of a chat server, this shows the text that the server wrote
  /// for the user, except with a 5xx status, or [AiSdkUiStrings.connectionFailed] or
  /// [AiSdkUiStrings.requestFailed]. Any other error shows its
  /// [Object.toString].
  final Object error;

  /// Optional human-friendly message shown instead of the text of [error].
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
    final text = message ?? errorText(error, strings);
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
                // A long text scrolls, so that it leaves room for the composer.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Text(
                      text,
                      textDirection: contentDirection(text),
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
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
