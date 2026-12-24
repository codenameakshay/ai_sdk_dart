import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:flutter/widgets.dart';

/// The container a block sits directly in, for the reference's structural CSS rules.
enum SlotParent { card, grid, carouselItem, cardSizedFlow, row, other }

/// Wraps one direct child of a container.
final class BlockSlot extends InheritedWidget {
  const BlockSlot({
    super.key,
    required this.element,
    required this.parent,
    required this.index,
    required this.previous,
    required this.flow,
    required super.child,
  });

  final OpenUiElement? element;
  final SlotParent parent;
  final int index;
  final OpenUiElement? previous;

  /// The container spaces blocks with flow rules (it has no gap).
  final bool flow;

  /// The slot around [element] itself; null when [element] sits deeper.
  static BlockSlot? of(BuildContext context, OpenUiElement element) {
    final slot = context.dependOnInheritedWidgetOfExactType<BlockSlot>();
    return identical(slot?.element, element) ? slot : null;
  }

  @override
  bool updateShouldNotify(BlockSlot oldWidget) =>
      !identical(element, oldWidget.element) ||
      parent != oldWidget.parent ||
      index != oldWidget.index ||
      !identical(previous, oldWidget.previous) ||
      flow != oldWidget.flow;
}

/// Counts the containers around a block that lay it out more than once, such as
/// a row, which measures its children first. In each other, they multiply the
/// work, so after [limit] of them a container lays out each child once, in a
/// column.
final class RepeatedLayout extends InheritedWidget {
  const RepeatedLayout._({required this.levels, required super.child});

  /// Twice as deep as the deepest page that a model has written for us.
  static const limit = 6;

  final int levels;

  static int _levels(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RepeatedLayout>()?.levels ?? 0;

  /// Whether a container at [context] must lay out each child once.
  static bool isUsedUp(BuildContext context) => _levels(context) >= limit;

  /// Around a container at [context] that lays out its children again.
  static Widget around(BuildContext context, {required Widget child}) =>
      RepeatedLayout._(levels: _levels(context) + 1, child: child);

  @override
  bool updateShouldNotify(RepeatedLayout old) => levels != old.levels;
}

/// Inside a Card's first-child row, a small or medium Title reads as the card title.
final class CardHeadScope extends InheritedWidget {
  const CardHeadScope({super.key, required this.active, required super.child});

  final bool active;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardHeadScope>()?.active ??
      false;

  @override
  bool updateShouldNotify(CardHeadScope oldWidget) =>
      active != oldWidget.active;
}

/// Marks content inside a Pressable, where struck-through Text is muted.
final class PressableScope extends InheritedWidget {
  const PressableScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PressableScope>() != null;

  @override
  bool updateShouldNotify(PressableScope oldWidget) => false;
}
