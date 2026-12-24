import 'package:flutter/widgets.dart';

/// Tells whether a list is near its end. [ScrollToBottomButton] shows only when
/// it is not. [ChatMessageList] uses it where the user did not scroll: by hand,
/// even a little way up stops it from following new text.
abstract final class ScrollBottomPolicy {
  /// How far from the end still counts as the end, in logical pixels.
  static const double threshold = 120;

  /// The logical pixels between the view and the end of the list. 0 when the
  /// list is scrolled past its end.
  static double distanceFromBottom(ScrollMetrics metrics) {
    final distance = metrics.maxScrollExtent - metrics.pixels;
    return distance <= 0 ? 0 : distance;
  }

  /// Whether the view is at most [threshold] from the end.
  static bool isNearBottom(
    ScrollMetrics metrics, {
    double threshold = ScrollBottomPolicy.threshold,
  }) => distanceFromBottom(metrics) <= threshold;

  /// Like [isNearBottom], for a controller. True while it has no list, or the
  /// list has no size yet.
  static bool isNearBottomController(
    ScrollController controller, {
    double threshold = ScrollBottomPolicy.threshold,
  }) {
    if (!controller.hasClients) return true;
    final position = controller.position;
    if (!position.hasContentDimensions) return true;
    return isNearBottom(position, threshold: threshold);
  }
}
