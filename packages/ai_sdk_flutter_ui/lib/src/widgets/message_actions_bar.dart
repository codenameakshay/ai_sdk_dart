import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/ai_motion.dart';
import 'material_host.dart';
import 'ui_strings.dart';

/// A compact row of per-message actions: copy, regenerate, and 👍/👎 feedback.
///
/// Each action renders only when its input is supplied, so you opt into exactly
/// the affordances you want. Copy uses the core `Clipboard` service (no extra
/// dependency); the rest are plain callbacks you wire to your controller. Every
/// button answers a press with a subtle scale and a light haptic.
///
/// ```dart
/// MessageActionsBar(
///   copyText: message.text,
///   onRegenerate: controller.regenerate,
/// )
/// ```
class MessageActionsBar extends StatelessWidget {
  /// Creates a bar with a button for each argument that is set. Without any, it
  /// is empty.
  const MessageActionsBar({
    super.key,
    this.copyText,
    this.onCopied,
    this.onRegenerate,
    this.onThumbUp,
    this.onThumbDown,
    this.iconSize = 18,
  });

  /// When non-null and non-empty, a copy button is shown that writes this text
  /// to the clipboard.
  final String? copyText;

  /// Called after [copyText] is written to the clipboard (e.g. to show a
  /// "Copied" snackbar).
  final VoidCallback? onCopied;

  /// When provided, a regenerate button is shown.
  final VoidCallback? onRegenerate;

  /// When provided, a thumbs-up button is shown.
  final VoidCallback? onThumbUp;

  /// When provided, a thumbs-down button is shown.
  final VoidCallback? onThumbDown;

  /// Size of the action icons.
  final double iconSize;

  Future<void> _copy() async {
    AiHaptics.light();
    await Clipboard.setData(ClipboardData(text: copyText!));
    onCopied?.call();
  }

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.onSurfaceVariant;
    final copyText = this.copyText;
    final strings = AiSdkUiStringsScope.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (copyText != null && copyText.isNotEmpty)
          _ActionButton(
            buttonKey: const ValueKey('message-copy'),
            tooltip: strings.copyMessage,
            icon: Icons.copy_rounded,
            color: color,
            iconSize: iconSize,
            onPressed: _copy,
          ),
        if (onRegenerate != null)
          _ActionButton(
            buttonKey: const ValueKey('message-regenerate'),
            tooltip: strings.regenerateResponse,
            icon: Icons.refresh_rounded,
            color: color,
            iconSize: iconSize,
            onPressed: () {
              AiHaptics.selection();
              onRegenerate!();
            },
          ),
        if (onThumbUp != null)
          _ActionButton(
            buttonKey: const ValueKey('message-thumb-up'),
            tooltip: strings.goodResponse,
            icon: Icons.thumb_up_outlined,
            color: color,
            iconSize: iconSize,
            onPressed: () {
              AiHaptics.selection();
              onThumbUp!();
            },
          ),
        if (onThumbDown != null)
          _ActionButton(
            buttonKey: const ValueKey('message-thumb-down'),
            tooltip: strings.badResponse,
            icon: Icons.thumb_down_outlined,
            color: color,
            iconSize: iconSize,
            onPressed: () {
              AiHaptics.selection();
              onThumbDown!();
            },
          ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.iconSize,
    required this.onPressed,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final Color color;
  final double iconSize;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      child: Semantics(
        button: true,
        label: tooltip,
        onTap: onPressed,
        child: ExcludeSemantics(
          child: IconButton(
            key: buttonKey,
            tooltip: tooltip,
            onPressed: onPressed,
            iconSize: iconSize,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            color: color,
            icon: Icon(icon),
          ),
        ),
      ),
    );
  }
}
