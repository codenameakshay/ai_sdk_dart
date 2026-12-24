import 'dart:math' as math;

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_parsing/path_parsing.dart';

import '../theme.dart';
import '../view.dart';
import 'flex_row.dart' show RoomBuilder;

// Every attribute is checked here, as in the reference: nothing malformed
// reaches the painter.
double? _n(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
double? _opacity(Object? v) => _n(v)?.clamp(0, 1).toDouble();
final _points = RegExp(r'^[\d\s,.eE+-]*$');
final _path = RegExp(r'^[MmLlHhVvCcSsQqTtAaZz\d\s,.eE+-]*$');
final _viewBox = RegExp(r'^\s*[-\d.]+(\s*[\s,]\s*[-\d.]+){3}\s*$');
const _transformArgs = {
  'translate': [1, 2],
  'rotate': [1, 3],
  'scale': [1, 2],
  'skewX': [1],
  'skewY': [1],
  'matrix': [6],
};

String? _ok(Object? v, RegExp pattern) =>
    v is String && v.length < 20000 && pattern.hasMatch(v) ? v : null;

/// A G's transform, parsed like the reference: an invalid list is dropped.
Matrix4? parseTransform(Object? value) {
  if (value is! String || value.length > 500) return null;
  final parts = RegExp(
    r'\s*([a-zA-Z]+)\(([^()]*)\)\s*',
  ).allMatches(value).toList();
  if (parts.isEmpty || parts.map((p) => p[0]).join() != value) return null;
  final m = Matrix4.identity();
  for (final p in parts) {
    final name = p[1]!;
    final args = p[2]!
        .trim()
        .split(RegExp(r'\s*,\s*|\s+'))
        .where((s) => s.isNotEmpty)
        .map(double.tryParse)
        .toList();
    if (!(_transformArgs[name]?.contains(args.length) ?? false) ||
        args.any((a) => a == null || !a.isFinite)) {
      return null;
    }
    final a = args.cast<double>();
    switch (name) {
      case 'translate':
        m.translateByDouble(a[0], a.length > 1 ? a[1] : 0, 0, 1);
      case 'rotate':
        final r = a[0] * math.pi / 180;
        if (a.length == 3) {
          m
            ..translateByDouble(a[1], a[2], 0, 1)
            ..rotateZ(r)
            ..translateByDouble(-a[1], -a[2], 0, 1);
        } else {
          m.rotateZ(r);
        }
      case 'scale':
        m.scaleByDouble(a[0], a.length > 1 ? a[1] : a[0], 1, 1);
      case 'skewX':
        m.multiply(Matrix4.skewX(a[0] * math.pi / 180));
      case 'skewY':
        m.multiply(Matrix4.skewY(a[0] * math.pi / 180));
      case 'matrix':
        m.multiply(
          Matrix4(
            a[0],
            a[1],
            0,
            0,
            a[2],
            a[3],
            0,
            0,
            0,
            0,
            1,
            0,
            a[4],
            a[5],
            0,
            1,
          ),
        );
    }
  }
  return m;
}

/// Shapes draw only inside an Svg, which paints them; alone they are nothing.
Widget _shapeOutsideSvg(BuildContext context, OpenUiNode node) =>
    const SizedBox.shrink();

Widget buildCircle(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildEllipse(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildRect(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildLine(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildPath(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildPolyline(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildPolygon(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildG(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);
Widget buildSvgText(BuildContext context, OpenUiNode node) =>
    _shapeOutsideSvg(context, node);

Rect _parseViewBox(Object? value) {
  const fallback = Rect.fromLTWH(0, 0, 100, 100);
  final raw = _ok(value, _viewBox);
  if (raw == null) return fallback;
  final parts = raw.trim().split(RegExp(r'[\s,]+'));
  if (parts.length != 4) return fallback;
  final box = [for (final p in parts) double.tryParse(p)];
  if (box.any((n) => n == null || !n.isFinite)) return fallback;
  return Rect.fromLTWH(box[0]!, box[1]!, box[2]!, box[3]!);
}

/// `Svg(children, viewBox, width?, height?)`.
Widget buildSvg(BuildContext context, OpenUiNode node) {
  final theme = node.theme;
  final ink = DefaultTextStyle.of(context).style.color ?? theme.ink;
  final fontSize =
      DefaultTextStyle.of(context).style.fontSize ??
      theme.fontSizeOf('Svg', 14);
  final viewport = MediaQuery.sizeOf(context);
  final viewBox = _parseViewBox(node.props['viewBox']);
  final scene = [
    for (final e in node.props.elements('children')) ?_shape(e, theme, ink),
  ];
  final width = OpenUiTheme.length(
    node.props['width'],
    fontSize: fontSize,
    viewport: viewport,
  );
  final height = OpenUiTheme.length(
    node.props['height'],
    fontSize: fontSize,
    viewport: viewport,
  ).px;
  final maxWidth = node.props['width'] == null && viewBox.width > 0
      ? math.max(280.0, viewBox.width * 1.5)
      : double.infinity;
  return Directionality(
    textDirection: TextDirection.ltr,
    child: RoomBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final w = math.min(
          math.min(width.px ?? available * (width.fraction ?? 1), maxWidth),
          available,
        );
        final scaled = viewBox.width > 0 && viewBox.height > 0
            ? w * viewBox.height / viewBox.width
            : w;
        final h = height ?? (scaled.isFinite ? scaled : w);
        return Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: Semantics(
            image: true,
            child: SizedBox(
              width: w,
              height: h,
              child: CustomPaint(painter: SvgScenePainter(viewBox, scene)),
            ),
          ),
        );
      },
    ),
  );
}

sealed class SvgShape {
  const SvgShape(this.paint);
  final SvgPaint paint;
}

final class SvgPaint {
  const SvgPaint({this.fill, this.stroke, this.strokeWidth, this.opacity});
  final Color? fill;
  final Color? stroke;
  final double? strokeWidth;
  final double? opacity;
}

final class _PathShape extends SvgShape {
  const _PathShape(this.path, super.paint);
  final Path path;
}

final class _TextShape extends SvgShape {
  const _TextShape(
    this.text,
    this.at,
    this.size,
    this.anchor,
    this.weight,
    this.fontFamily,
    super.paint,
  );
  final String text;
  final Offset at;
  final double size;
  final String anchor;
  final FontWeight weight;
  final String? fontFamily;
}

final class _GroupShape extends SvgShape {
  const _GroupShape(this.children, this.transform, super.paint);
  final List<SvgShape> children;
  final Matrix4? transform;
}

/// Filled shapes default to the text color; with only a stroke they stay
/// unfilled. Lines and polylines stroke in the text color, 2 wide.
/// A paint color; `currentColor` is the text color.
Color? _color(Object? v, OpenUiTheme theme, Color ink) =>
    v is String && v.trim().toLowerCase() == 'currentcolor' ? ink : theme.fg(v);

SvgPaint _paintOf(
  Props p,
  OpenUiTheme theme,
  Color ink, {
  required bool filled,
}) {
  final hasFill = p['fill'] != null, hasStroke = p['stroke'] != null;
  return SvgPaint(
    fill: hasFill
        ? _color(p['fill'], theme, ink)
        : (filled && !hasStroke ? ink : null),
    stroke: hasStroke ? _color(p['stroke'], theme, ink) : (filled ? null : ink),
    strokeWidth: _n(p['strokeWidth']) ?? (filled ? null : 2),
    opacity: _opacity(p['opacity']),
  );
}

/// SVG points, read with the path grammar ("M" then coordinate pairs), so
/// "10-20" is two numbers and a bad number or odd count keeps the points
/// before it, as browsers draw them.
Path? _pointsPath(Object? v, {required bool close}) {
  final s = _ok(v, _points);
  if (s == null) return null;
  final path = Path();
  try {
    writeSvgPathDataToPath('M$s', _PathProxy(path));
  } on StateError {
    // The points before the error still draw.
  }
  if (close) path.close();
  return path;
}

SvgShape? _shape(OpenUiElement e, OpenUiTheme theme, Color ink) {
  final p = e.props;
  double v(String name) => _n(p[name]) ?? 0;
  double pos(String name) => math.max(0, v(name));
  switch (e.typeName) {
    case 'Circle':
      return _PathShape(
        Path()..addOval(
          Rect.fromCircle(center: Offset(v('cx'), v('cy')), radius: pos('r')),
        ),
        _paintOf(p, theme, ink, filled: true),
      );
    case 'Ellipse':
      return _PathShape(
        Path()..addOval(
          Rect.fromCenter(
            center: Offset(v('cx'), v('cy')),
            width: pos('rx') * 2,
            height: pos('ry') * 2,
          ),
        ),
        _paintOf(p, theme, ink, filled: true),
      );
    case 'Rect':
      final rect = Rect.fromLTWH(v('x'), v('y'), pos('width'), pos('height'));
      final rx = math.max(0.0, _n(p['rx']) ?? 0);
      return _PathShape(
        Path()..addRRect(
          RRect.fromRectAndRadius(
            rect,
            Radius.elliptical(
              math.min(rx, rect.width / 2),
              math.min(rx, rect.height / 2),
            ),
          ),
        ),
        _paintOf(p, theme, ink, filled: true),
      );
    case 'Line':
      return _PathShape(
        Path()
          ..moveTo(v('x1'), v('y1'))
          ..lineTo(v('x2'), v('y2')),
        _paintOf(p, theme, ink, filled: false),
      );
    case 'Path':
      final d = _ok(p['d'], _path);
      if (d == null) return null;
      final path = Path();
      try {
        writeSvgPathDataToPath(d, _PathProxy(path));
      } on StateError {
        // Browsers draw a path up to its first error.
      }
      return _PathShape(
        path,
        _paintOf(p, theme, ink, filled: p['fill'] != null),
      );
    case 'Polyline' || 'Polygon':
      final path = _pointsPath(p['points'], close: e.typeName == 'Polygon');
      if (path == null) return null;
      return _PathShape(
        path,
        _paintOf(p, theme, ink, filled: e.typeName == 'Polygon'),
      );
    case 'G':
      return _GroupShape(
        [
          for (final child in p.elements('children'))
            ?_shape(child, theme, ink),
        ],
        parseTransform(p['transform']),
        SvgPaint(opacity: _opacity(p['opacity'])),
      );
    case 'SvgText':
      final rawSize = _n(p['size']);
      return _TextShape(
        jsString(p['text'] ?? ''),
        Offset(v('x'), v('y')),
        rawSize != null && rawSize >= 0
            ? rawSize
            : theme.fontSizeOf('SvgText', 12),
        p.string('anchor') ?? 'start',
        switch (p.string('weight')) {
          'semibold' => theme.typography.semibold,
          'medium' => theme.typography.medium,
          _ => theme.typography.normal,
        },
        theme.fontFamily,
        SvgPaint(fill: _color(p['fill'], theme, ink) ?? ink),
      );
  }
  return null;
}

final class _PathProxy extends PathProxy {
  _PathProxy(this.path);
  final Path path;
  @override
  void close() => path.close();
  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);
  @override
  void lineTo(double x, double y) => path.lineTo(x, y);
  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
}

/// Paints an Svg scene into its box, fitting the viewBox (xMidYMid meet).
class SvgScenePainter extends CustomPainter {
  SvgScenePainter(this.viewBox, this.scene);
  final Rect viewBox;
  final List<SvgShape> scene;

  @override
  void paint(Canvas canvas, Size size) {
    if (viewBox.width <= 0 || viewBox.height <= 0) return;
    final scale = math.min(
      size.width / viewBox.width,
      size.height / viewBox.height,
    );
    final dx = (size.width - viewBox.width * scale) / 2,
        dy = (size.height - viewBox.height * scale) / 2;
    canvas
      ..save()
      ..translate(dx, dy)
      ..scale(scale)
      ..translate(-viewBox.left, -viewBox.top);
    for (final s in scene) {
      _draw(canvas, s);
    }
    canvas.restore();
  }

  /// Opacity is a layer, as an SVG group's is: the shape or group draws at
  /// full alpha inside it.
  void _draw(Canvas canvas, SvgShape shape) {
    final opacity = shape.paint.opacity ?? 1;
    final layered = opacity < 1;
    if (layered) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    }
    switch (shape) {
      case _GroupShape(:final children, :final transform):
        canvas.save();
        if (transform != null) canvas.transform(transform.storage);
        for (final c in children) {
          _draw(canvas, c);
        }
        canvas.restore();
      case _PathShape(:final path, paint: final p):
        if (p.fill != null) {
          canvas.drawPath(path, Paint()..color = p.fill!);
        }
        if (p.stroke != null && (p.strokeWidth ?? 1) > 0) {
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = p.stroke!
              ..strokeWidth = p.strokeWidth ?? 1
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
      case _TextShape(
        :final text,
        :final at,
        :final size,
        :final anchor,
        :final weight,
        :final fontFamily,
        paint: final p,
      ):
        final fill = p.fill;
        if (fill == null) break;
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              fontSize: size,
              fontWeight: weight,
              fontFamily: fontFamily,
              color: fill,
              height: 1,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final x = switch (anchor) {
          'middle' => at.dx - painter.width / 2,
          'end' => at.dx - painter.width,
          _ => at.dx,
        };
        painter.paint(
          canvas,
          Offset(
            x,
            at.dy -
                painter.computeDistanceToActualBaseline(
                  TextBaseline.alphabetic,
                ),
          ),
        );
        painter.dispose();
    }
    if (layered) canvas.restore();
  }

  @override
  bool shouldRepaint(SvgScenePainter old) => true;
}
