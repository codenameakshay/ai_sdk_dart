import 'package:material_ui/material_ui.dart';

import '../theme/ai_motion.dart';
import 'content_direction.dart';
import 'material_host.dart';

/// Renders text that grows as it streams in, with a soft breathing cursor shown
/// while [isStreaming] is true.
///
/// Pair it with any controller that exposes a growing `String` — e.g.
/// `CompletionController.completion` or `ChatController.streamingContent` —
/// inside a `ListenableBuilder`.
///
/// ```dart
/// ListenableBuilder(
///   listenable: completion,
///   builder: (context, _) => StreamingTextView(
///     text: completion.completion,
///     isStreaming: completion.isStreaming,
///   ),
/// )
/// ```
///
/// The cursor honors reduced-motion (it holds steady instead of pulsing).
class StreamingTextView extends StatelessWidget {
  /// Creates a view of a [text]. Build it again with the longer text while the
  /// answer streams.
  const StreamingTextView({
    super.key,
    required this.text,
    this.isStreaming = false,
    this.style,
    this.textAlign = TextAlign.start,
    this.selectable = true,
  });

  /// The (growing) text to display.
  final String text;

  /// Whether to show the breathing typing cursor.
  final bool isStreaming;

  /// The style of the text. By default, `bodyMedium` of the theme.
  final TextStyle? style;

  /// Horizontal alignment of the text.
  final TextAlign textAlign;

  /// Whether the text can be selected. Disabled automatically while streaming
  /// (selection during rapid updates is jarring).
  final bool selectable;

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final effectiveStyle = style ?? Theme.of(context).textTheme.bodyMedium;
    final direction = contentDirection(text);

    if (!isStreaming) {
      return selectable
          ? SelectableText(
              contextMenuBuilder: hostedTextMenu,
              text,
              style: effectiveStyle,
              textAlign: textAlign,
              textDirection: direction,
            )
          : Text(
              text,
              style: effectiveStyle,
              textAlign: textAlign,
              textDirection: direction,
            );
    }

    // While streaming, render the text plus an inline breathing caret. The
    // caret rides the last line so the message reads as "still arriving".
    return Text.rich(
      TextSpan(
        style: effectiveStyle,
        children: [
          TextSpan(text: text),
          const WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: StreamingCursor(key: ValueKey('streaming-cursor')),
          ),
        ],
      ),
      textAlign: textAlign,
      textDirection: direction,
    );
  }
}
