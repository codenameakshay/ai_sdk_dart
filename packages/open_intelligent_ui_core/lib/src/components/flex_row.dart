import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// How a [FlexRow] child takes free space: `grow` 0 keeps its own width
/// (it may still shrink); a Spacer grows from a zero basis.
class FlexRowItem extends ParentDataWidget<_FlexRowData> {
  const FlexRowItem({
    super.key,
    this.grow = 0,
    this.spacer = false,
    this.shrink = true,
    this.fixed,
    this.zeroBasis = false,
    this.keepWords = false,
    this.alignSelf,
    required super.child,
  });
  final double grow;
  final bool spacer;

  /// CSS `flex-shrink`: false keeps the natural width when the row is short.
  final bool shrink;

  /// A width from the row's width that neither grows nor shrinks
  /// (`flex: none`), like the media-row photo.
  final double Function(double available)? fixed;

  /// Starts from a zero basis, so [grow] alone sets the width (`flex: N 1 0%`).
  final bool zeroBasis;

  /// Whether a row that wraps starts a new line before it breaks a word of this
  /// child, although a [zeroBasis] asks for no width.
  final bool keepWords;

  /// CSS `align-self`: this child's cross-axis place, over the row's [FlexRow.align].
  final FlexAlign? alignSelf;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _FlexRowData;
    if (data.grow != grow ||
        data.spacer != spacer ||
        data.fixed != fixed ||
        data.shrink != shrink ||
        data.zeroBasis != zeroBasis ||
        data.keepWords != keepWords ||
        data.alignSelf != alignSelf) {
      data
        ..grow = grow
        ..alignSelf = alignSelf
        ..spacer = spacer
        ..shrink = shrink
        ..zeroBasis = zeroBasis
        ..keepWords = keepWords
        ..fixed = fixed;
      renderObject.parent?.markNeedsLayout();
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => FlexRow;
}

enum FlexJustify { start, center, end, between }

enum FlexAlign { start, center, end, stretch, baseline }

/// A CSS flex row: children keep their natural width, free space goes to
/// growers (or to [justify]), and when the children do not fit every one
/// shrinks in proportion to its width, as `flex-shrink: 1` does, but not below
/// its longest word. Flutter's Row cannot express both at once.
class FlexRow extends MultiChildRenderObjectWidget {
  const FlexRow({
    super.key,
    this.gap = 0,
    this.justify = FlexJustify.start,
    this.align = FlexAlign.center,
    this.wrap = false,
    this.childrenPerLine,
    super.children,
  });
  final double gap;
  final FlexJustify justify;
  final FlexAlign align;

  /// CSS `flex-wrap: wrap`: children that do not fit start a new line, [gap]
  /// below; each line grows, shrinks and justifies on its own.
  final bool wrap;

  /// Wraps after this many children regardless of their measured widths.
  /// Used by grids whose cells have a fixed column count.
  final int? childrenPerLine;

  /// The size of the text in the children can change without a build of this
  /// row, so the row listens to it too.
  static void _followTextSize(BuildContext context) {
    MediaQuery.maybeTextScalerOf(context);
    MediaQuery.maybeBoldTextOf(context);
  }

  @override
  RenderObject createRenderObject(BuildContext context) {
    _followTextSize(context);
    return RenderFlexRow(
      gap: gap,
      justify: justify,
      align: align,
      wrap: wrap,
      childrenPerLine: childrenPerLine,
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    );
  }

  @override
  void updateRenderObject(BuildContext context, RenderFlexRow renderObject) {
    _followTextSize(context);
    renderObject
      ..gap = gap
      ..justify = justify
      ..align = align
      ..wrap = wrap
      ..childrenPerLine = childrenPerLine
      ..textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr
      .._childrenRebuilt();
  }
}

/// Lays out each [FlexRow] around [context] again. For a widget that changes its
/// own height with `setState`: no row is built then, so none would make room.
void relayoutRowsAround(BuildContext context) =>
    context.visitAncestorElements((element) {
      if (element.widget is FlexRow) {
        (element.renderObject as RenderFlexRow?)?._childrenRebuilt();
      }
      return true;
    });

/// The CSS min-content width of [child], from Flutter's intrinsic widths: that
/// of its longest word. A LayoutBuilder cannot report one, so it counts as 0.
double minContentWidth(RenderBox child) {
  if (_measuresWords) return child.getMinIntrinsicWidth(double.infinity);
  _measuresWords = true;
  final checking = RenderObject.debugCheckingIntrinsics;
  try {
    // Only in debug builds: a LayoutBuilder of the app throws when it is asked,
    // and Flutter lets a box that an error leaves in a dry layout do no other
    // one. The flag makes the LayoutBuilder count as 0 there too, but Flutter
    // remembers nothing then.
    assert(() {
      if (_refusesQuestions(child)) RenderObject.debugCheckingIntrinsics = true;
      return true;
    }());
    return child.getMinIntrinsicWidth(double.infinity);
  } on FlutterError {
    // Another box that throws in debug builds.
    RenderObject.debugCheckingIntrinsics = true;
    return child.getMinIntrinsicWidth(double.infinity);
  } finally {
    RenderObject.debugCheckingIntrinsics = checking;
    _measuresWords = false;
  }
}

/// Whether [minContentWidth] runs.
bool _measuresWords = false;

/// Whether a LayoutBuilder that is not in a [RoomBuilder] can be asked in
/// [box]. Nothing asks a child that a Stack gives a place.
bool _refusesQuestions(RenderObject box) {
  if (box is _RenderRoom) return false;
  if (box is RenderAbstractLayoutBuilderMixin) return true;
  var refuses = false;
  box.visitChildren((child) {
    final data = child.parentData;
    if (refuses || data is StackParentData && data.isPositioned) return;
    refuses = _refusesQuestions(child);
  });
  return refuses;
}

/// A [LayoutBuilder] that [minContentWidth] can ask, and counts as 0.
class RoomBuilder extends StatelessWidget {
  const RoomBuilder({super.key, required this.builder});
  final LayoutWidgetBuilder builder;

  @override
  Widget build(BuildContext context) =>
      _Room(child: LayoutBuilder(builder: builder));
}

class _Room extends SingleChildRenderObjectWidget {
  const _Room({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRoom();
}

class _RenderRoom extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) =>
      _measuresWords ? 0 : super.computeMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _measuresWords ? 0 : super.computeMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _measuresWords ? 0 : super.computeMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _measuresWords ? 0 : super.computeMaxIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _measuresWords ? Size.zero : super.computeDryLayout(constraints);

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _measuresWords ? null : super.computeDryBaseline(constraints, baseline);
}

/// Around a component in a text. A column that a row measures asks for the
/// height of the text at an endless width, and a component that fills it would
/// be endless too, which a text cannot hold. So it is as wide as its content.
class InlineRoom extends SingleChildRenderObjectWidget {
  const InlineRoom({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInlineRoom();
}

class _RenderInlineRoom extends RenderProxyBox {
  @override
  Size computeDryLayout(BoxConstraints constraints) => super.computeDryLayout(
    constraints.hasBoundedWidth
        ? constraints
        : constraints.copyWith(maxWidth: getMaxIntrinsicWidth(double.infinity)),
  );
}

/// Around a horizontal scroll view: it fits into any width, so its min-content
/// width is 0, as CSS has it for `overflow-x: auto`. Flutter gives the width
/// of the content.
class ScrollsSideways extends SingleChildRenderObjectWidget {
  const ScrollsSideways({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScrollsSideways();
}

class _RenderScrollsSideways extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;
}

class _FlexRowData extends ContainerBoxParentData<RenderBox> {
  double grow = 0;
  bool spacer = false;
  bool shrink = true;
  bool zeroBasis = false;
  bool keepWords = false;
  FlexAlign? alignSelf;
  double Function(double available)? fixed;
}

typedef _Line = ({List<RenderBox> kids, List<double> widths, double height});

class RenderFlexRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FlexRowData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FlexRowData>,
        RelayoutWhenSystemFontsChangeMixin {
  RenderFlexRow({
    required this._gap,
    required this._justify,
    required this._align,
    this._wrap = false,
    this._childrenPerLine,
    required this._textDirection,
  });

  TextDirection _textDirection;
  set textDirection(TextDirection v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsLayout();
  }

  double _gap;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  FlexJustify _justify;
  set justify(FlexJustify v) {
    if (v == _justify) return;
    _justify = v;
    markNeedsLayout();
  }

  FlexAlign _align;
  set align(FlexAlign v) {
    if (v == _align) return;
    _align = v;
    markNeedsLayout();
  }

  bool _wrap;
  set wrap(bool v) {
    if (v == _wrap) return;
    _wrap = v;
    markNeedsLayout();
  }

  int? _childrenPerLine;
  set childrenPerLine(int? v) {
    if (v == _childrenPerLine) return;
    _childrenPerLine = v;
    markNeedsLayout();
  }

  /// A stretched child has a fixed size, so Flutter does not tell this row when
  /// the content of the child changes. It would overflow the old height.
  void _childrenRebuilt() {
    if (_children.any((c) => _alignOf(c) == FlexAlign.stretch)) {
      markNeedsLayout();
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FlexRowData) child.parentData = _FlexRowData();
  }

  List<RenderBox> get _children {
    final out = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      out.add(child);
      child = childAfter(child);
    }
    return out;
  }

  _FlexRowData _data(RenderBox c) => c.parentData! as _FlexRowData;

  /// Whether the row can give [c] less than its natural width, or a share of
  /// the free space instead of it.
  bool _isFlexible(RenderBox c) {
    final data = _data(c);
    return data.fixed == null &&
        !data.spacer &&
        (data.shrink || data.zeroBasis);
  }

  /// The width each child gets, from natural widths measured at [available].
  ///
  /// As CSS does with `min-width: auto`, the row gives no child less than its
  /// longest word, and takes the difference from the others.
  List<double> _widths(
    List<RenderBox> children,
    double available,
    List<double> natural,
  ) {
    if (!available.isFinite) return natural;
    final room = available - _gap * math.max(0, children.length - 1);
    final widths = [...natural];
    // One flexible child alone gets what the others leave, whatever it needs. A
    // spacer beside it would take a share of that.
    final keepsWords =
        children.where((c) => _isFlexible(c) || _data(c).spacer).length > 1;
    final atMinimum = <int>{};
    while (true) {
      var free = room;
      for (final (i, _) in children.indexed) {
        free -= atMinimum.contains(i) ? widths[i] : natural[i];
      }
      double weight(int i) {
        final data = _data(children[i]);
        if (atMinimum.contains(i) || data.fixed != null) return 0;
        if (free < 0) return data.shrink ? natural[i] : 0;
        return data.spacer ? 1 : data.grow;
      }

      final weights = [for (var i = 0; i < natural.length; i++) weight(i)];
      final sum = weights.fold(0.0, (a, b) => a + b);
      var changed = false;
      for (final (i, c) in children.indexed) {
        if (atMinimum.contains(i)) continue;
        widths[i] = sum == 0
            ? natural[i]
            : math.max(0, natural[i] + free * weights[i] / sum);
        if (!keepsWords || !_isFlexible(c)) continue;
        if (!_data(c).zeroBasis && widths[i] >= natural[i]) continue;
        final word = _data(c).zeroBasis
            ? minContentWidth(c)
            : math.min(natural[i], minContentWidth(c));
        if (widths[i] < word) {
          widths[i] = word;
          atMinimum.add(i);
          changed = true;
        }
      }
      if (!changed) break;
    }
    if (atMinimum.isNotEmpty) _capLongest(children, widths, natural, room);
    return widths;
  }

  /// Makes the widest flexible children narrower, all to one width, until
  /// [widths] fit into [room]: the longest words break before a short one.
  ///
  /// These words break in any case, so their children also give room to a child
  /// that has no long word, such as a map, until it has its [natural] width or
  /// is as wide as they are.
  void _capLongest(
    List<RenderBox> children,
    List<double> widths,
    List<double> natural,
    double room,
  ) {
    // Less is only a rounding error, and would cut the last letter of a word.
    if (widths.fold(0.0, (a, b) => a + b) <= room + 1e-6) return;
    var left = room;
    final flexible = <int>[];
    for (final (i, c) in children.indexed) {
      _isFlexible(c) ? flexible.add(i) : left -= widths[i];
    }
    left = math.max(0, left);
    flexible.sort((a, b) => widths[a].compareTo(widths[b]));
    var whole = 0;
    var wholeWidth = 0.0;
    while (whole < flexible.length &&
        widths[flexible[whole]] <=
            (left - wholeWidth) / (flexible.length - whole)) {
      wholeWidth += widths[flexible[whole++]];
    }
    // The children before [whole] keep their words, the others get [cap].
    double width(int k, double cap) => k < whole
        ? math.max(widths[flexible[k]], math.min(natural[flexible[k]], cap))
        : cap;
    var low = 0.0, high = left;
    for (var step = 0; step < 50; step++) {
      final cap = (low + high) / 2;
      var sum = 0.0;
      for (var k = 0; k < flexible.length; k++) {
        sum += width(k, cap);
      }
      sum > left ? high = cap : low = cap;
    }
    for (final (k, i) in flexible.indexed) {
      widths[i] = width(k, low);
    }
  }

  List<double> _natural(
    List<RenderBox> children,
    double available, {
    required bool dry,
  }) => [
    for (final c in children)
      _data(c).spacer || (_data(c).zeroBasis && available.isFinite)
          ? 0
          : _data(c).fixed != null && available.isFinite
          ? _data(c).fixed!(available)
          : dry && !available.isFinite
          // Not a dry layout: a child that fills the width would be endless.
          ? c.getMaxIntrinsicWidth(available)
          : dry
          ? c.getDryLayout(BoxConstraints(maxWidth: available)).width
          : (c..layout(
                  BoxConstraints(maxWidth: available),
                  parentUsesSize: true,
                ))
                .size
                .width,
  ];

  FlexAlign _alignOf(RenderBox c) => _data(c).alignSelf ?? _align;

  /// The least width of each child when the ones that cannot shrink, such as
  /// badges, fill more than half of a row without [wrap] and leave the others
  /// too little for their longest words. Null when they do not.
  ///
  /// CSS lets such a row overflow. Here a label beside two badges in large text
  /// would get no width at all, and nobody could read it.
  List<double>? _crowdedWidths(
    List<RenderBox> children,
    List<double> natural,
    double available,
  ) {
    if (_wrap || !available.isFinite) return null;
    var rigid = 0.0;
    for (final (i, c) in children.indexed) {
      if (_data(c).fixed != null) return null;
      if (!_isFlexible(c)) rigid += natural[i];
    }
    if (rigid <= available / 2 || !children.any(_isFlexible)) return null;
    final widths = [
      for (final (i, c) in children.indexed)
        !_isFlexible(c)
            ? natural[i]
            : _data(c).zeroBasis
            ? minContentWidth(c)
            : math.min(natural[i], minContentWidth(c)),
    ];
    final needed =
        widths.fold(0.0, (a, b) => a + b) +
        _gap * math.max(0, children.length - 1);
    return needed > available + 1e-6 ? widths : null;
  }

  /// Child indexes per flex line: one line, or with [wrap] as many as it
  /// takes for each line's natural widths and gaps to fit in [available].
  List<List<int>> _lines(
    List<RenderBox> children,
    List<double> natural,
    double available,
  ) {
    final count = _childrenPerLine;
    if (count != null && count > 0) {
      return [
        for (var start = 0; start < natural.length; start += count)
          [
            for (
              var i = start;
              i < math.min(start + count, natural.length);
              i++
            )
              i,
          ],
      ];
    }
    final crowded = _crowdedWidths(children, natural, available);
    if (!_wrap && crowded == null) {
      return [
        [for (var i = 0; i < natural.length; i++) i],
      ];
    }
    final lines = <List<int>>[];
    var used = 0.0;
    for (final (i, c) in children.indexed) {
      final width = crowded != null
          ? crowded[i]
          : _data(c).keepWords || _data(c).zeroBasis
          ? math.max(natural[i], minContentWidth(c))
          : natural[i];
      if (lines.isNotEmpty && used + _gap + width <= available) {
        lines.last.add(i);
        used += _gap + width;
      } else {
        lines.add([i]);
        used = width;
      }
    }
    return lines;
  }

  /// The lines of the last layout. A row around this one that stretches it lays
  /// it out a second time right after, with the same width and a limited height.
  ///
  /// They hold for one frame: a child that this row stretched does not tell the
  /// row when its content grows later.
  ({double available, Duration frame, List<_Line> lines})? _found;

  @override
  void markNeedsLayout() {
    _found = null;
    super.markNeedsLayout();
  }

  /// Lays out each child at the width it gets.
  List<_Line> _layoutLines(double available) {
    final children = _children;
    final natural = _natural(children, available, dry: false);
    final lines = <_Line>[];
    for (final line in _lines(children, natural, available)) {
      final kids = [for (final i in line) children[i]];
      final widths = _widths(kids, available, [
        for (final i in line) natural[i],
      ]);
      var height = 0.0;
      for (final (i, c) in kids.indexed) {
        c.layout(
          BoxConstraints(minWidth: widths[i], maxWidth: widths[i]),
          parentUsesSize: true,
        );
        height = math.max(height, c.size.height);
      }
      lines.add((kids: kids, widths: widths, height: height));
    }
    return lines;
  }

  @override
  void performLayout() {
    final available = constraints.maxWidth;
    final again = constraints.hasBoundedHeight;
    final frame = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final found = _found;
    final lines =
        again &&
            found != null &&
            found.available == available &&
            found.frame == frame
        ? found.lines
        : _layoutLines(available);
    _found = again ? null : (available: available, frame: frame, lines: lines);
    var top = 0.0;
    var widest = 0.0;
    for (final (k, line) in lines.indexed) {
      if (k > 0) top += _gap;
      final (:kids, :widths, height: ownHeight) = line;
      var height = ownHeight;
      double baselineOf(RenderBox c) => _alignOf(c) == FlexAlign.baseline
          ? c.getDistanceToBaseline(TextBaseline.alphabetic) ?? 0
          : 0;
      final baseline = kids.map(baselineOf).fold(0.0, math.max);
      for (final c in kids) {
        if (_alignOf(c) == FlexAlign.baseline) {
          height = math.max(height, baseline - baselineOf(c) + c.size.height);
        }
      }
      if (!_wrap) height = constraints.constrainHeight(height);
      for (final (i, c) in kids.indexed) {
        if (_alignOf(c) == FlexAlign.stretch) {
          c.layout(
            BoxConstraints.tightFor(width: widths[i], height: height),
            parentUsesSize: true,
          );
        }
      }
      final used =
          widths.fold(0.0, (a, b) => a + b) +
          _gap * math.max(0, kids.length - 1);
      widest = math.max(widest, used);
      final free = math.max(
        0.0,
        (available.isFinite ? available : used) - used,
      );
      var x = switch (_justify) {
        FlexJustify.center => free / 2,
        FlexJustify.end => free,
        _ => 0.0,
      };
      final between = _justify == FlexJustify.between && kids.length > 1
          ? free / (kids.length - 1)
          : 0.0;
      for (final c in kids) {
        final y = switch (_alignOf(c)) {
          FlexAlign.start || FlexAlign.stretch => 0.0,
          FlexAlign.baseline => baseline - baselineOf(c),
          FlexAlign.end => height - c.size.height,
          FlexAlign.center => (height - c.size.height) / 2,
        };
        _data(c).offset = Offset(x, top + y);
        x += c.size.width + _gap + between;
      }
      top += height;
    }
    size = constraints.constrain(
      Size(available.isFinite ? available : widest, top),
    );
    if (_textDirection == TextDirection.rtl) {
      for (final c in _children) {
        final data = _data(c);
        data.offset = Offset(
          size.width - data.offset.dx - c.size.width,
          data.offset.dy,
        );
      }
    }
  }

  /// CSS min-content: the children's min-content widths and gaps added up,
  /// or with [wrap] the widest of them.
  @override
  double computeMinIntrinsicWidth(double height) {
    final count = _childrenPerLine;
    if (count != null && count > 0) {
      return _intrinsicLineWidth(
        count,
        (c) => _data(c).fixed != null
            ? _data(c).fixed!(0)
            : c.getMinIntrinsicWidth(double.infinity),
      );
    }
    final widths = [
      for (final c in _children)
        _data(c).spacer
            ? 0.0
            : _data(c).fixed != null
            ? _data(c).fixed!(0)
            : c.getMinIntrinsicWidth(double.infinity),
    ];
    if (_wrap) return widths.fold(0.0, math.max);
    return widths.fold(0.0, (a, b) => a + b) +
        _gap * math.max(0, childCount - 1);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final count = _childrenPerLine;
    if (count != null && count > 0) {
      return _intrinsicLineWidth(count, (c) => c.getMaxIntrinsicWidth(height));
    }
    return _children.fold(0.0, (a, c) => a + c.getMaxIntrinsicWidth(height)) +
        _gap * math.max(0, childCount - 1);
  }

  double _intrinsicLineWidth(int count, double Function(RenderBox) widthOf) {
    final children = _children;
    var widest = 0.0;
    for (var start = 0; start < children.length; start += count) {
      final end = math.min(start + count, children.length);
      var width = _gap * math.max(0, end - start - 1);
      for (var i = start; i < end; i++) {
        width += widthOf(children[i]);
      }
      widest = math.max(widest, width);
    }
    return widest;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, min: true);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, min: false);

  double _intrinsicHeight(double width, {required bool min}) {
    final children = _children;
    final natural = _natural(children, width, dry: true);
    var total = 0.0;
    for (final (lineIndex, line) in _lines(children, natural, width).indexed) {
      if (lineIndex > 0) total += _gap;
      final kids = [for (final i in line) children[i]];
      final widths = _widths(kids, width, [for (final i in line) natural[i]]);
      var rowHeight = 0.0;
      for (final (i, child) in kids.indexed) {
        final height = min
            ? child.getMinIntrinsicHeight(widths[i])
            : child.getMaxIntrinsicHeight(widths[i]);
        rowHeight = math.max(rowHeight, height);
      }
      total += math.max(rowHeight, _baselineHeight(kids, widths));
    }
    return total;
  }

  /// The height of the children that stand on one baseline.
  double _baselineHeight(List<RenderBox> kids, List<double> widths) {
    var above = 0.0, below = 0.0;
    for (final (i, c) in kids.indexed) {
      if (_alignOf(c) != FlexAlign.baseline) continue;
      final constraints = BoxConstraints.tightFor(width: widths[i]);
      final baseline =
          c.getDryBaseline(constraints, TextBaseline.alphabetic) ?? 0;
      above = math.max(above, baseline);
      below = math.max(below, c.getDryLayout(constraints).height - baseline);
    }
    return above + below;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final children = _children;
    final available = constraints.maxWidth;
    final natural = _natural(children, available, dry: true);
    var top = 0.0;
    var widest = 0.0;
    for (final (k, line) in _lines(children, natural, available).indexed) {
      if (k > 0) top += _gap;
      final kids = [for (final i in line) children[i]];
      final widths = _widths(kids, available, [
        for (final i in line) natural[i],
      ]);
      var height = 0.0;
      for (final (i, c) in kids.indexed) {
        height = math.max(
          height,
          c.getDryLayout(BoxConstraints.tightFor(width: widths[i])).height,
        );
      }
      height = math.max(height, _baselineHeight(kids, widths));
      widest = math.max(
        widest,
        widths.fold(0.0, (a, b) => a + b) + _gap * math.max(0, kids.length - 1),
      );
      top += height;
    }
    return constraints.constrain(
      Size(available.isFinite ? available : widest, top),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
