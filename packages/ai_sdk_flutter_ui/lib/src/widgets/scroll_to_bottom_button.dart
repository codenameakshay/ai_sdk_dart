import 'package:material_ui/material_ui.dart';

import '../theme/ai_motion.dart';
import 'material_host.dart';
import 'scroll_bottom_policy.dart';
import 'ui_strings.dart';

/// A small floating button that appears when a scroll view is scrolled away
/// from its bottom edge, and eases back to the bottom when tapped.
///
/// Drop it into a `Stack` over your [ChatMessageList] (or any [ListView]) and
/// give it the same [ScrollController]. It hides itself while the list is
/// within [threshold] pixels of the bottom, so it never covers the latest
/// message when the user is already there. It scales and fades in on appear and
/// fires a light haptic on tap; both are suppressed under reduced motion.
///
/// ```dart
/// Stack(children: [
///   ListView(controller: scrollController, children: messages),
///   Positioned(
///     right: 12, bottom: 12,
///     child: ScrollToBottomButton(controller: scrollController),
///   ),
/// ])
/// ```
class ScrollToBottomButton extends StatefulWidget {
  /// Creates a button for the list of a [controller]. The controller stays
  /// yours: dispose it yourself.
  const ScrollToBottomButton({
    super.key,
    required this.controller,
    this.threshold = ScrollBottomPolicy.threshold,
    this.icon = Icons.keyboard_arrow_down_rounded,
    this.duration = AiMotion.scroll,
    this.curve = AiMotion.standard,
  });

  /// The scroll controller of the list this button controls.
  final ScrollController controller;

  /// How far (in pixels) the list must be from the bottom before the button
  /// appears.
  final double threshold;

  /// Icon shown on the button.
  final IconData icon;

  /// Animation duration used when scrolling to the bottom.
  final Duration duration;

  /// Animation curve used when scrolling to the bottom.
  final Curve curve;

  @override
  State<ScrollToBottomButton> createState() => _ScrollToBottomButtonState();
}

class _ScrollToBottomButtonState extends State<ScrollToBottomButton> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
    // The list hasn't laid out yet on the first build, so re-evaluate once the
    // scroll position has real dimensions.
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(covariant ScrollToBottomButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.threshold != widget.threshold) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _update();
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    super.dispose();
  }

  void _update() {
    final next = _shouldShow();
    if (next != _visible && mounted) {
      setState(() => _visible = next);
    }
  }

  bool _shouldShow() {
    return !ScrollBottomPolicy.isNearBottomController(
      widget.controller,
      threshold: widget.threshold,
    );
  }

  void _scrollToBottom() {
    final controller = widget.controller;
    if (!controller.hasClients) return;
    AiHaptics.light();
    if (AiMotion.reduced(context)) {
      controller.jumpTo(controller.position.maxScrollExtent);
    } else {
      controller.animateTo(
        controller.position.maxScrollExtent,
        duration: widget.duration,
        curve: widget.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();

    final button = Semantics(
      key: const ValueKey('scroll-to-bottom-semantics'),
      container: true,
      button: true,
      label: AiSdkUiStringsScope.of(context).scrollToLatest,
      onTap: _scrollToBottom,
      child: ExcludeSemantics(
        child: IconButton.filledTonal(
          key: const ValueKey('scroll-to-bottom'),
          onPressed: _scrollToBottom,
          tooltip: AiSdkUiStringsScope.of(context).scrollToLatest,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          icon: Icon(widget.icon),
        ),
      ),
    );

    if (AiMotion.reduced(context)) return button;

    // Ease in on appear. Min scale stays well above zero so the tap target is
    // always hittable, even mid-animation.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AiMotion.quick,
      curve: AiMotion.gentle,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.85 + 0.15 * t, child: child),
      ),
      child: button,
    );
  }
}
