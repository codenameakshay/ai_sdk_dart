import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:latlong2/latlong.dart' as ll;
import 'package:path_parsing/path_parsing.dart';

import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
// ignore: implementation_imports
import 'package:open_intelligent_ui_core/src/safe_bottom.dart';

/// Shapes and pins live inside a Map, which draws them; alone they are nothing.
Widget buildMapMarker(BuildContext context, OpenUiNode node) =>
    const SizedBox.shrink();

/// One place on the map, as plain data.
final class Place {
  const Place({
    required this.key,
    required this.label,
    required this.lat,
    required this.lng,
    required this.order,
    this.category,
    this.icon,
  });
  final String key;
  final String label;
  final double lat;
  final double lng;
  final int order;
  final String? category;
  final String? icon;

  ll.LatLng get point => ll.LatLng(lat, lng);
}

final _pictographic = RegExp(r'\p{Extended_Pictographic}', unicode: true);

/// The first character of [value] when it is an emoji, so a word from the
/// model cannot overflow the round pin.
String? pinEmoji(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final first = trimmed.characters.first;
  return _pictographic.hasMatch(first) ? first : null;
}

/// The markers as places. While streaming, only finished markers count, so
/// a half-written coordinate never moves a pin. Repeated labels get "(2)".
List<Place> placesOf(List<OpenUiElement> markers, {required bool streaming}) {
  final seen = <String, int>{};
  final out = <Place>[];
  for (final (order, el) in markers.indexed) {
    if (el.typeName != 'MapMarker' || (streaming && el.isPartial)) continue;
    final incomplete = el.props.incompleteProps;
    if (incomplete.contains('lat') || incomplete.contains('lng')) continue;
    final label = el.props.string('label');
    final lat = el.props.number('lat'), lng = el.props.number('lng');
    if (label == null ||
        label.trim().isEmpty ||
        lat == null ||
        lng == null ||
        lat.abs() > 90 ||
        lng.abs() > 180) {
      continue;
    }
    final count = seen[label] ?? 0;
    seen[label] = count + 1;
    final category = el.props.string('category')?.trim();
    out.add(
      Place(
        key: count > 0 ? '$label (${count + 1})' : label,
        label: label,
        lat: lat.toDouble(),
        lng: lng.toDouble(),
        order: order,
        category: category == null || category.isEmpty ? null : category,
        icon: pinEmoji(el.props['icon']),
      ),
    );
  }
  return out;
}

/// The first points of [points], cut at [progress] (0 to 1) of its length.
List<LatLng> partialLine(List<LatLng> points, double progress) {
  final lengths = [
    for (var i = 1; i < points.length; i++)
      math.sqrt(
        math.pow(points[i].lat - points[i - 1].lat, 2).toDouble() +
            math.pow(points[i].lng - points[i - 1].lng, 2).toDouble(),
      ),
  ];
  var remaining = lengths.fold(0.0, (a, b) => a + b) * progress;
  final out = <LatLng>[points.first];
  for (var i = 0; i < lengths.length; i++) {
    final a = points[i], b = points[i + 1];
    if (remaining >= lengths[i]) {
      out.add(b);
      remaining -= lengths[i];
      continue;
    }
    final t = lengths[i] > 0 ? remaining / lengths[i] : 0.0;
    out.add((
      lat: a.lat + (b.lat - a.lat) * t,
      lng: a.lng + (b.lng - a.lng) * t,
    ));
    break;
  }
  return out;
}

/// MapLibre's flyTo path (van Wijk and Nuij 2003; maplibre-gl 6.14
/// `Camera.flyTo`, curve 1.42): a flight of [u1] pixels at the start zoom
/// [z0] to zoom [z1], in a viewport whose larger side is [w0]. [length] is S
/// in ρ-screenfuls (the default duration is 1000·S/1.2 ms); [at] gives the
/// zoom and the fraction of the ground path at eased progress k. Null when
/// the camera would not move.
({double length, ({double zoom, double along}) Function(double k) at})?
flyPath({
  required double w0,
  required double u1,
  required double z0,
  required double z1,
  required double minZoom,
}) {
  double cosh(double n) => (math.exp(n) + math.exp(-n)) / 2;
  double sinh(double n) => (math.exp(n) - math.exp(-n)) / 2;
  double tanh(double n) => sinh(n) / cosh(n);
  final w1 = w0 / math.pow(2, z1 - z0);
  final wMax = w0 / math.pow(2, math.min(minZoom, math.min(z0, z1)) - z0);
  final rho = math.min(1.42, math.sqrt(wMax / u1 * 2));
  final rho2 = rho * rho;
  double zoomOut(bool descent) {
    final b =
        (w1 * w1 - w0 * w0 + (descent ? -1 : 1) * rho2 * rho2 * u1 * u1) /
        (2 * (descent ? w1 : w0) * rho2 * u1);
    return math.log(math.sqrt(b * b + 1) - b);
  }

  final r0 = zoomOut(false);
  var w = (double s) => cosh(r0) / cosh(r0 + rho * s);
  var u = (double s) =>
      w0 * ((cosh(r0) * tanh(r0 + rho * s) - sinh(r0)) / rho2) / u1;
  var length = (zoomOut(true) - r0) / rho;
  if (u1.abs() < 0.000002 || !length.isFinite) {
    if ((w0 - w1).abs() < 0.000001) return null;
    final k = w1 < w0 ? -1 : 1;
    length = math.log(w1 / w0).abs() / rho;
    u = (_) => 0;
    w = (s) => math.exp(k * rho * s);
  }
  final total = length;
  return (
    length: total,
    at: (double k) => k == 1
        ? (zoom: z1, along: 1.0)
        : (
            zoom: z0 + math.log(1 / w(k * total)) / math.ln2,
            along: u(k * total),
          ),
  );
}

/// The headers of the requests for [tiles]. A browser sends its own User-Agent,
/// and some would first ask the server whether they may send another, which it
/// can refuse.
Map<String, String> tileHeaders(MapTiles tiles) => {
  if (!kIsWeb) 'User-Agent': ?tiles.userAgent,
};

/// `Map(markers, route?, selected?, height?)`.
Widget buildMap(BuildContext context, OpenUiNode node) => StreetMap(
  places: placesOf(node.props.elements('markers'), streaming: node.isStreaming),
  route: node.props.boolean('route') ?? false,
  selection: node.field('selected', name: node.element.statementId),
  height: node.props.number('height')?.toDouble(),
  streaming: node.isStreaming,
);

class StreetMap extends StatefulWidget {
  const StreetMap({
    super.key,
    required this.places,
    required this.route,
    required this.selection,
    required this.streaming,
    this.height,
  });
  final List<Place> places;
  final bool route;
  final FieldState selection;
  final bool streaming;
  final double? height;

  @override
  State<StreetMap> createState() => _StreetMapState();
}

const _glassShadow = [
  BoxShadow(color: Color(0x14000000), offset: Offset(0, 2), blurRadius: 12),
];

/// CSS `saturate(1.4)`.
const _saturate = <double>[
  1.3148,
  -0.286,
  -0.0288,
  0,
  0,
  -0.0852,
  1.114,
  -0.0288,
  0,
  0,
  -0.0852,
  -0.286,
  1.3712,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];

/// `backdrop-filter: blur(12px) saturate(1.4)`.
final _glassFilter = ui.ImageFilter.compose(
  outer: const ColorFilter.matrix(_saturate),
  inner: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
);

const _flyDuration = Duration(milliseconds: 920);

// flutter_map zooms are MapLibre's plus one: 256px tiles against 512px.
const _zoomOffset = 1.0;
const _minZoom = 0 + _zoomOffset;
const _maxZoom = 22 + _zoomOffset;
const _worldZoom = 1 + _zoomOffset;
const _anchorZoom = 10.5 + _zoomOffset;
const _frameMaxZoom = 13 + _zoomOffset;
const _recenterMaxZoom = 14 + _zoomOffset;

/// map.tsx FRAME_PADDING: room for the controls and the pin labels. Camera
/// geometry for the LTR map canvas, so it stays EdgeInsets (flutter_map's type).
const _framePadding = EdgeInsets.fromLTRB(72, 70, 72, 50);

/// The "Show every place" padding (LTR map canvas, as [_framePadding]).
const _recenterPadding = EdgeInsets.fromLTRB(34, 55, 40, 35);

/// MapLibre's NavigationControl icons (maplibre-gl.css), in a 29px box.
const _zoomInIcon =
    'M14.5 8.5c-.75 0-1.5.75-1.5 1.5v3h-3c-.75 0-1.5.75-1.5 1.5S9.25 16 10 16h3v3c0 .75.75 1.5 1.5 1.5S16 19.75 16 19v-3h3c.75 0 1.5-.75 1.5-1.5S19.75 13 19 13h-3v-3c0-.75-.75-1.5-1.5-1.5';
const _zoomOutIcon =
    'M10 13c-.75 0-1.5.75-1.5 1.5S9.25 16 10 16h9c.75 0 1.5-.75 1.5-1.5S19.75 13 19 13z';

class _StreetMapState extends State<StreetMap> with TickerProviderStateMixin {
  final fm.MapController _controller = fm.MapController();

  /// The expanded map: a dialog route, so its barrier hides the page from
  /// screen readers as aria-modal does.
  ModalRoute<void>? _route;
  final _overlayTick = ValueNotifier(0);
  bool _active = true;
  final _mapKey = GlobalKey();
  late final AnimationController _line;
  late final AnimationController _fly = AnimationController(
    vsync: this,
    duration: _flyDuration,
  );
  bool _expanded = false;
  final Set<String> _popped = {};
  FocusNode? _restoreFocus;
  bool _userMoved = false;

  /// The camera is where the map put it, or flies there, and not where the
  /// user moved or zoomed.
  bool _atFrame = false;
  Timer? _flyDone;
  VoidCallback? _flight;
  bool _anchored = false;
  bool _atMin = false;
  bool _atMax = false;
  bool _mouseOver = false;
  bool _touchOver = false;
  bool _focusWithin = false;
  final Map<int, Offset> _touches = {};
  String _group = 'all';
  bool _info = false;
  bool _ready = false;
  bool _hint = false;
  bool _lineDrawn = false;
  bool _routeVisible = false;

  /// The program is complete and the camera has reached its first frame.
  /// Before that the map loads no tiles: a flight would ask the server for
  /// every place it passes.
  bool _landed = false;

  /// The map waits for the camera to reach its frame.
  bool _framing = false;

  /// The camera flies to a frame. Tiles wait for its end.
  bool _flying = false;

  late final _tileUpdates = fm.TileUpdateTransformer.fromHandlers(
    handleData: (event, sink) {
      if (!_flying && !event.wasTriggeredByTap()) sink.add(event);
    },
  );
  String _framed = '';
  String? _routeKey;
  int _routeGeneration = 0;
  Future<List<LatLng>?> Function(List<LatLng>)? _routeService;
  List<LatLng>? _street;
  bool _routeFailed = false;
  String? _failedTiles;
  Timer? _routeDebounce;
  Timer? _hintTimer;

  List<Place> get _visible => [
    for (final p in widget.places)
      if (_group == 'all' || p.category == _group) p,
  ];

  List<String> get _categories => [
    ...{for (final p in widget.places) ?p.category},
  ];

  String get _routingKey => _visible.map((p) => '${p.lng},${p.lat}').join(';');

  List<LatLng> get _routePositions {
    if (!widget.route || _visible.length < 2) return const [];
    return _street ?? [for (final p in _visible) (lat: p.lat, lng: p.lng)];
  }

  @override
  void initState() {
    super.initState();
    _line = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
      value: 1,
    );
    _anchored = widget.places.isNotEmpty;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRoute();
    _overlayChanged();
  }

  @override
  void didUpdateWidget(StreetMap old) {
    super.didUpdateWidget(old);
    _overlayChanged();
    if (!_categories.contains(_group)) _group = 'all';
    _syncRoute();
    _anchor();
    _frame();
  }

  /// The expanded map is built by its route, so it rebuilds with this state.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _overlayTick.value++;
  }

  /// A rebuild from above (new places, theme) reaches the route a frame
  /// later: marking it dirty during this build is not allowed.
  void _overlayChanged() {
    if (_route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _overlayTick.value++;
    });
  }

  // The navigator can rebuild the route while this state is inactive (moving,
  // or about to be disposed); it shows nothing until the state is back.
  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _overlayChanged();
  }

  @override
  void dispose() {
    if (_expanded) _refocus();
    final route = _route;
    if (route != null) {
      // The navigator cannot change while the tree is being finalized.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator!.removeRoute(route);
      });
    }
    _overlayTick.dispose();
    _routeDebounce?.cancel();
    _hintTimer?.cancel();
    _flyDone?.cancel();
    _fly.dispose();
    _line.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _syncRoute() {
    final key = _routingKey;
    final service = OpenUiScope.servicesOf(context).streetRoute;
    if (!widget.route || key != _routeKey || service != _routeService) {
      _routeService = service;
      _routeGeneration++;
      _routeDebounce?.cancel();
      _routeKey = null;
      _street = null;
      _routeFailed = false;
    }
    if (!widget.route ||
        widget.streaming ||
        key == _routeKey ||
        !key.contains(';')) {
      return;
    }
    _routeKey = key;
    _street = null;
    _routeFailed = service == null;
    if (service == null) return;
    _routeDebounce?.cancel();
    final stops = [for (final p in _visible) (lat: p.lat, lng: p.lng)];
    final generation = _routeGeneration;
    _routeDebounce = Timer(const Duration(milliseconds: 700), () async {
      List<LatLng>? points;
      try {
        points = await service(stops);
      } on Object {
        points = null;
      }
      if (!mounted || _routeGeneration != generation || _routeKey != key) {
        return;
      }
      setState(() {
        _street = points != null && points.length >= 2 ? points : null;
        _routeFailed = _street == null;
      });
    });
  }

  /// Once streaming ends (or the filter changes), fit the markers.
  void _frame() {
    if (!_ready) return;
    if (widget.streaming || _visible.isEmpty) {
      _flyDone?.cancel();
      _flyDone = null;
      _framing = false;
      if (!widget.streaming) _land();
      return;
    }
    final signature = jsonEncode([_group, _routingKey]);
    if (signature == _framed) {
      // The answer went on during the flight, so nothing else shows the tiles.
      if (!_framing) _land();
      return;
    }
    _framed = signature;
    _framing = true;
    _flyDone?.cancel();
    _flyDone = null;
    _routeVisible = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.streaming ||
          _visible.isEmpty ||
          _framed != signature ||
          jsonEncode([_group, _routingKey]) != signature) {
        return;
      }
      _atFrame = !_userMoved;
      if (_userMoved || MediaQuery.disableAnimationsOf(context)) {
        if (!_userMoved) {
          _fit(_framePadding, maxZoom: _frameMaxZoom);
        }
        _arrived();
        return;
      }
      _flyTo(_framePadding, maxZoom: _frameMaxZoom, duration: _flyDuration);
      _flyDone = Timer(_flyDuration + const Duration(milliseconds: 40), () {
        if (!mounted ||
            widget.streaming ||
            _visible.isEmpty ||
            _framed != signature ||
            jsonEncode([_group, _routingKey]) != signature) {
          return;
        }
        _arrived();
      });
    });
  }

  /// The camera is at its frame: shows the tiles and the route.
  void _arrived() {
    _framing = false;
    if (!_routeVisible || !_landed) {
      setState(() => _routeVisible = _landed = true);
    }
    _drawLine();
  }

  /// Shows the tiles of a complete map that has no frame to wait for.
  void _land() {
    if (_landed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.streaming) setState(() => _landed = true);
    });
  }

  /// The camera that fits the visible places (MapLibre cameraForBounds), or
  /// null with none or when the padding leaves no room.
  fm.MapCamera? _fitted(EdgeInsets padding, {required double maxZoom}) {
    final points = [for (final p in _visible) p.point];
    final camera = _controller.camera;
    final size = camera.nonRotatedSize;
    if (points.isEmpty ||
        size.width < padding.horizontal ||
        size.height < padding.vertical) {
      return null;
    }
    return fm.CameraFit.coordinates(
      coordinates: points,
      padding: padding,
      maxZoom: maxZoom,
    ).fit(camera);
  }

  /// MapLibre's flyTo to the fitted camera; without a [duration] it flies at
  /// MapLibre's default speed (1.2 screenfuls a second).
  void _flyTo(
    EdgeInsets padding, {
    required double maxZoom,
    Duration? duration,
  }) {
    final target = _fitted(padding, maxZoom: maxZoom);
    if (target == null) return;
    final start = _controller.camera;
    final from = start.projectAtZoom(start.center, start.zoom);
    final delta = start.projectAtZoom(target.center, start.zoom) - from;
    final size = start.nonRotatedSize;
    final path = flyPath(
      w0: math.max(size.width, size.height),
      u1: delta.distance,
      z0: start.zoom,
      z1: target.zoom,
      minZoom: _minZoom,
    );
    if (path == null) {
      _endFlight();
      _controller.move(target.center, target.zoom);
      return;
    }
    _animate(
      duration ?? Duration(microseconds: (path.length / 1.2 * 1e6).round()),
      (k) {
        if (k == 1) {
          _flying = false;
          _controller.move(target.center, target.zoom);
          return;
        }
        final at = path.at(k);
        _controller.move(
          start.unprojectAtZoom(from + delta * at.along, start.zoom),
          at.zoom,
        );
      },
      flying: true,
    );
  }

  /// Runs one camera animation with MapLibre's ease curve, replacing any
  /// running one.
  void _animate(
    Duration duration,
    void Function(double k) frame, {
    bool flying = false,
  }) {
    _endFlight();
    _flying = flying;
    void tick() => frame(Curves.ease.transform(_fly.value));
    _fly
      ..duration = duration
      ..value = 0
      ..addListener(tick);
    _flight = tick;
    _fly.forward();
  }

  void _endFlight() {
    _fly.stop();
    final flight = _flight;
    if (flight != null) _fly.removeListener(flight);
    _flight = null;
    _flying = false;
  }

  /// map.tsx: the camera jumps to the first place once, as soon as it exists.
  void _anchor() {
    if (_anchored || !_ready || _visible.isEmpty) return;
    _anchored = true;
    _endFlight();
    _controller.move(_visible.first.point, _anchorZoom);
  }

  void _mapEvent(fm.MapEvent event) {
    const userStarts = {
      fm.MapEventSource.dragStart,
      fm.MapEventSource.multiFingerGestureStart,
    };
    if (event is fm.MapEventMoveStart && userStarts.contains(event.source)) {
      _userMoved = true;
      _endFlight();
    }
    if (event is fm.MapEventWithMove &&
        event.source != fm.MapEventSource.mapController &&
        event.source != fm.MapEventSource.nonRotatedSizeChange) {
      _atFrame = false;
    }
    final zoom = event.camera.zoom;
    final atMin = zoom <= _minZoom, atMax = zoom >= _maxZoom;
    if (atMin != _atMin || atMax != _atMax) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _atMin = atMin;
            _atMax = atMax;
          });
        }
      });
    }
  }

  void _setExpanded(bool expanded) {
    if (expanded == _expanded) return;
    if (expanded) {
      // use-dialog: remember what had focus, then focus the dialog itself.
      _restoreFocus = FocusManager.instance.primaryFocus;
      _restoreFocus?.unfocus();
      final route = _route = RawDialogRoute<void>(
        barrierColor: null,
        transitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => ListenableBuilder(
          listenable: _overlayTick,
          builder: (context, _) =>
              _active ? _overlay(context) : const SizedBox.shrink(),
        ),
      );
      Navigator.of(context).push(route);
      // Popped by anything else (Navigator.pop, popUntil): back to the page.
      route.popped.whenComplete(() {
        if (mounted && _route == route) _setExpanded(false);
      });
    } else {
      _refocus();
      final route = _route;
      _route = null;
      if (route != null && route.isActive) route.navigator!.removeRoute(route);
    }
    setState(() => _expanded = expanded);
    // Frames the places again in the new size, unless the user has moved the
    // map: the larger map has room to show them further apart.
    if (!_atFrame) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _atFrame && _expanded == expanded) {
          _fit(_framePadding, maxZoom: _frameMaxZoom);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _refocus() {
    final node = _restoreFocus;
    _restoreFocus = null;
    if (node == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context != null && node.canRequestFocus) node.requestFocus();
    });
  }

  /// Draws the route once, after framing; later changes update it in place.
  void _drawLine() {
    if (_lineDrawn || _routePositions.length < 2) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _line.value = 1;
      _lineDrawn = true;
      return;
    }
    _line.forward(from: 0).then((_) {
      _lineDrawn = true;
    });
  }

  void _fit(EdgeInsets padding, {required double maxZoom}) {
    final target = _fitted(padding, maxZoom: maxZoom);
    if (target == null) return;
    _endFlight();
    _controller.move(target.center, target.zoom);
  }

  /// NavigationControl: easeTo one level in or out over 500ms.
  void _zoom(double by) {
    _atFrame = false;
    final camera = _controller.camera;
    final target = (camera.zoom + by).clamp(_minZoom, _maxZoom).toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _endFlight();
      _controller.move(camera.center, target);
      return;
    }
    final center = camera.center, from = camera.zoom;
    _animate(
      const Duration(milliseconds: 500),
      (k) => _controller.move(center, from + (target - from) * k),
    );
  }

  void _tilesFailed(String url) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _failedTiles != url) setState(() => _failedTiles = url);
    });
  }

  void _touchDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _touches[event.pointer] = event.position;
    _hintTimer?.cancel();
  }

  void _touchMove(PointerMoveEvent event) {
    final start = _touches[event.pointer];
    if (event.kind != PointerDeviceKind.touch ||
        start == null ||
        _hint ||
        _touches.length != 1 ||
        (event.position - start).distance <= 18) {
      return;
    }
    setState(() => _hint = true);
  }

  void _touchUp(PointerEvent event) {
    if (_touches.remove(event.pointer) == null ||
        _touches.isNotEmpty ||
        !_hint) {
      return;
    }
    _hintTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  Widget _filter(OpenUiTheme theme, List<String> categories) => Semantics(
    label: OpenUiLocalizations.of(context).filterPlaces,
    container: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 180),
      child: _Glass(
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 30, 8),
              // As wide as its text, which ends in "…" at the limit above.
              child: IntrinsicWidth(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _group,
                    isDense: true,
                    isExpanded: true,
                    icon: const SizedBox.shrink(),
                    style: TextStyle(
                      fontSize: theme.typography.size(12),
                      height: 1.5,
                      color: theme.ink,
                    ),
                    dropdownColor: theme.canvas,
                    items: [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text(
                          OpenUiLocalizations.of(context).allPlaces,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final c in categories)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            c,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _group = v ?? 'all');
                      _syncRoute();
                      _anchor();
                      _frame();
                    },
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              end: 10,
              top: 0,
              bottom: 0,
              child: Center(
                child: Glyph(
                  'chevron-down',
                  size: 14,
                  color: theme.ink,
                  strokeWidth: 2.4,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// The map and its controls, in the page or in the expanded route; it
  /// always reads this state's [context].
  Widget _surface() {
    final context = this.context;
    final theme = OpenUiTheme.of(context);
    final strings = OpenUiLocalizations.of(context);
    final services = OpenUiScope.servicesOf(context);
    final tiles = services.mapTiles;
    final tileUrl = tiles == null
        ? null
        : theme.brightness == Brightness.dark
        ? tiles.dark
        : tiles.light;
    final tilesFailed = tileUrl != null && _failedTiles == tileUrl;
    final selected = widget.selection.value is String
        ? widget.selection.value as String
        : null;
    final visible = _visible;
    final categories = _categories;
    final positions = _routePositions;
    final routeKind = !widget.route
        ? 'none'
        : _street != null
        ? 'street'
        : (_routeFailed ? 'overview' : 'loading');
    final routeNote = switch (routeKind) {
      'street' => strings.routeNoteStreets,
      'none' => '',
      _ => strings.routeNoteDirect,
    };
    final routeStatus = switch (routeKind) {
      'street' => strings.streetRouteLoaded,
      'overview' => strings.streetRouteUnavailable,
      'loading' => strings.streetRouteLoading,
      _ => '',
    };
    final touch = switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.fuchsia => true,
      _ => false,
    };
    // Touch platforms scroll the page with one finger; two fingers move the map.
    final flags = touch
        ? fm.InteractiveFlag.all &
              ~fm.InteractiveFlag.drag &
              ~fm.InteractiveFlag.flingAnimation &
              ~fm.InteractiveFlag.rotate &
              ~fm.InteractiveFlag.scrollWheelZoom
        : fm.InteractiveFlag.all &
              ~fm.InteractiveFlag.rotate &
              ~fm.InteractiveFlag.scrollWheelZoom;
    // Pins with the selected one last, so it paints over its neighbours.
    final ordered = [
      ...visible.where((p) => p.label != selected),
      ...visible.where((p) => p.label == selected),
    ];
    final pinOrder = {for (final (i, p) in visible.indexed) p.key: i};
    _popped.retainAll(pinOrder.keys);
    final map = fm.FlutterMap(
      mapController: _controller,
      options: fm.MapOptions(
        initialCenter: visible.isEmpty
            ? const ll.LatLng(20, 0)
            : visible.first.point,
        initialZoom: visible.isEmpty ? _worldZoom : _anchorZoom,
        minZoom: _minZoom,
        maxZoom: _maxZoom,
        // Transparent: flutter_map 8.4.0 draws a grid over any other colour.
        backgroundColor: const Color(0x00000000),
        interactionOptions: fm.InteractionOptions(
          flags: flags,
          keyboardOptions: const fm.KeyboardOptions(autofocus: false),
        ),
        onMapEvent: _mapEvent,
        onMapReady: () {
          _ready = true;
          _anchor();
          _frame();
        },
      ),
      children: [
        if (tileUrl != null && _landed)
          fm.TileLayer(
            urlTemplate: tileUrl,
            userAgentPackageName: 'dev.ai_sdk_dart.open_intelligent_ui',
            tileProvider: fm.NetworkTileProvider(headers: tileHeaders(tiles!)),
            tileUpdateTransformer: _tileUpdates,
            errorTileCallback: (tile, error, stackTrace) =>
                _tilesFailed(tileUrl),
          ),
        if (positions.length > 1 && _routeVisible)
          ListenableBuilder(
            listenable: _line,
            builder: (context, _) => fm.PolylineLayer(
              polylines: [
                fm.Polyline(
                  points: _drawn(positions),
                  color: theme.ink,
                  strokeWidth: 3.2,
                  strokeCap: StrokeCap.round,
                ),
              ],
            ),
          ),
        Builder(
          builder: (context) {
            final style = _PinStyle.of(context);
            final camera = fm.MapCamera.of(context);
            final world = camera.getWorldWidthAtZoom();
            // A map that is wider than the world repeats its pins, and two
            // with one key are an error.
            final repeats = world < camera.size.width + style.size.width;
            final shown = shownLabels(
              [
                for (final p in visible)
                  style.labelRect(
                    p.label,
                    camera.latLngToScreenOffset(p.point),
                  ),
              ],
              first: visible.indexWhere((p) => p.label == selected),
              world: world,
            );
            // A node of their own: the order of the pins counts only among
            // neighbours, and the buttons of the map lie between them.
            return Semantics(
              container: true,
              explicitChildNodes: true,
              child: fm.MarkerLayer(
                markers: [
                  for (final p in ordered)
                    fm.Marker(
                      key: repeats ? null : ValueKey('pin:${p.key}'),
                      point: p.point,
                      width: style.size.width,
                      height: style.size.height,
                      // The place is under the middle of the 34px face.
                      alignment: Alignment(0, 1 - 34 / style.size.height),
                      child: FocusTraversalOrder(
                        order: NumericFocusOrder(pinOrder[p.key]!.toDouble()),
                        child: _Pin(
                          place: p,
                          style: style,
                          selected: selected == p.label,
                          showLabel: shown.contains(pinOrder[p.key]),
                          popIn: _popped.add(p.key),
                          onTap: () {
                            widget.selection.set(p.label);
                            _setExpanded(false);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
    return KeyedSubtree(
      key: _mapKey,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focusWithin = focused),
        child: TapRegion(
          onTapInside: (e) {
            if (e.kind != PointerDeviceKind.mouse && !_touchOver) {
              setState(() => _touchOver = true);
            }
          },
          onTapOutside: (e) {
            if (e.kind != PointerDeviceKind.mouse && _touchOver) {
              setState(() => _touchOver = false);
            }
          },
          child: MouseRegion(
            onEnter: (_) => setState(() => _mouseOver = true),
            onExit: (_) => setState(() => _mouseOver = false),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(theme.radii.xxl),
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Listener(
                        onPointerDown: _touchDown,
                        onPointerMove: _touchMove,
                        onPointerUp: _touchUp,
                        onPointerCancel: _touchUp,
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(-1),
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: ColoredBox(
                              color: theme.mapWater,
                              child: map,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_hint)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Color(0x66000000),
                            child: Center(
                              child: Text(
                                strings.twoFingerPan,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: theme.typography.size(20),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    PositionedDirectional(
                      top: 12,
                      start: 12,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          if (categories.length > 1)
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(2000),
                              child: _filter(theme, categories),
                            ),
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(2001),
                            child: SizedBox.square(
                              dimension: 34,
                              child: _Glass(
                                circle: true,
                                tooltip: strings.showEveryPlace,
                                readAt: 1,
                                onTap: () =>
                                    MediaQuery.disableAnimationsOf(context)
                                    ? _fit(
                                        _recenterPadding,
                                        maxZoom: _recenterMaxZoom,
                                      )
                                    : _flyTo(
                                        _recenterPadding,
                                        maxZoom: _recenterMaxZoom,
                                      ),
                                child: Glyph(
                                  'navigation',
                                  size: 22,
                                  color: theme.ink,
                                  strokeWidth: 1.6,
                                ),
                              ),
                            ),
                          ),
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(2002),
                            child: SizedBox.square(
                              dimension: 34,
                              child: _Glass(
                                circle: true,
                                tooltip: strings.aboutThisMap,
                                readAt: 2,
                                expanded: _info,
                                onTap: () => setState(() => _info = !_info),
                                child: Glyph(
                                  'info',
                                  size: 18,
                                  color: theme.ink,
                                  strokeWidth: 1.8,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PositionedDirectional(
                      top: 12,
                      end: 12,
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(3000),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 28),
                          child: _Glass(
                            readAt: 3,
                            expanded: _expanded,
                            onTap: () => _setExpanded(!_expanded),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Text(
                                  _expanded ? strings.collapse : strings.expand,
                                  style: TextStyle(
                                    fontSize: theme.typography.size(12),
                                    height: 1.5,
                                    fontWeight: theme.typography.medium,
                                    color: theme.ink,
                                  ),
                                ),
                                Glyph(
                                  'expand',
                                  size: 14,
                                  color: theme.ink,
                                  strokeWidth: 1.92,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      end: 10,
                      bottom: 10,
                      child: AnimatedOpacity(
                        opacity: _mouseOver || _touchOver || _focusWithin
                            ? 1
                            : 0,
                        duration: const Duration(milliseconds: 150),
                        curve: Curves.ease,
                        alwaysIncludeSemantics: true,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            boxShadow: _glassShadow,
                          ),
                          child: ClipRRect(
                            borderRadius: const BorderRadius.all(
                              Radius.circular(10),
                            ),
                            child: BackdropFilter(
                              filter: _glassFilter,
                              child: Material(
                                color: theme.glass,
                                clipBehavior: Clip.antiAlias,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    theme.radii.md,
                                  ),
                                  side: BorderSide(color: theme.glassRing),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FocusTraversalOrder(
                                      order: const NumericFocusOrder(1000),
                                      child: _ZoomButton(
                                        label: strings.zoomIn,
                                        icon: _zoomInIcon,
                                        divider: false,
                                        enabled: !_atMax,
                                        onTap: () => _zoom(1),
                                      ),
                                    ),
                                    FocusTraversalOrder(
                                      order: const NumericFocusOrder(1001),
                                      child: _ZoomButton(
                                        label: strings.zoomOut,
                                        icon: _zoomOutIcon,
                                        divider: true,
                                        enabled: !_atMin,
                                        onTap: () => _zoom(-1),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_info)
                      PositionedDirectional(
                        top: 56,
                        start: 12,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 275),
                          child: _Card(
                            child: Text(
                              strings.mapHelp(routeNote),
                              style: TextStyle(
                                fontSize: theme.typography.size(12),
                                height: 1.5,
                                color: theme.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    PositionedDirectional(
                      start: 0,
                      // Leaves the corner to the zoom buttons.
                      end: 50,
                      bottom: 0,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (tilesFailed)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: 12,
                                bottom: 6,
                              ),
                              child: Semantics(
                                liveRegion: true,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 275,
                                  ),
                                  child: _Card(
                                    child: Text(
                                      strings.mapTilesUnavailable,
                                      style: TextStyle(
                                        fontSize: theme.typography.size(12),
                                        height: 1.5,
                                        color: theme.muted,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (routeKind == 'overview')
                            Padding(
                              padding: EdgeInsetsDirectional.only(
                                start: 12,
                                bottom: tiles == null ? 22 : 5,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: theme.canvas.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(
                                    theme.radii.sm,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    strings.routeOverview,
                                    style: TextStyle(
                                      fontSize: theme.typography.size(10),
                                      height: 1.6,
                                      color: theme.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (tiles != null)
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(4000),
                              child: _Credit(tiles),
                            ),
                        ],
                      ),
                    ),
                    PositionedDirectional(
                      start: 0,
                      top: 0,
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        label: routeStatus,
                        child: const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final requested = (widget.height ?? 400).clamp(200.0, 720.0);
    // Phones get a shorter map so it never fills the whole screen.
    final height = math.min(
      requested,
      math.max(280.0, MediaQuery.sizeOf(context).width * 0.82),
    );
    return Semantics(
      container: true,
      label: OpenUiLocalizations.of(context).map,
      child: SizedBox(height: height, child: _expanded ? null : _surface()),
    );
  }

  /// The expanded map, built in its route under the page's themes and media
  /// query (as an OverlayPortal child would be), with the route's insets.
  Widget _overlay(BuildContext context) {
    final page = this.context;
    final theme = OpenUiTheme.of(page);
    final inset = MediaQuery.sizeOf(context).width <= 520 ? 12.0 : 24.0;
    // A phone's status bar and home indicator sit inside the reference's inset.
    final safe = MediaQuery.paddingOf(
      context,
    ).copyWith(bottom: safeBottom(context));
    final overlay = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _setExpanded(false);
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: AbsorbPointer(
              child: ColoredBox(color: theme.canvas.withValues(alpha: 0.9)),
            ),
          ),
          // Safe-area insets are physical, so they stay left and right.
          Positioned.fill(
            left: inset + safe.left,
            top: inset + safe.top,
            right: inset + safe.right,
            bottom: inset + safe.bottom,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _setExpanded(false),
              },
              child: FocusScope(
                autofocus: true,
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  explicitChildNodes: true,
                  label: OpenUiLocalizations.of(page).map,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(theme.radii.xxl),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x2E000000),
                          offset: Offset(0, 12),
                          blurRadius: 64,
                        ),
                      ],
                    ),
                    child: _surface(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return InheritedTheme.capture(
      from: page,
      to: Navigator.of(page).context,
    ).wrap(
      MediaQuery(
        data: MediaQuery.of(page).copyWith(
          padding: safe,
          viewPadding: MediaQuery.viewPaddingOf(context),
          viewInsets: MediaQuery.viewInsetsOf(context),
        ),
        child: overlay,
      ),
    );
  }

  List<ll.LatLng> _drawn(List<LatLng> positions) {
    final t = _line.value;
    final points = t >= 1
        ? positions
        : partialLine(
            positions,
            t < 0.5 ? 2 * t * t : 1 - (2 - 2 * t) * (2 - 2 * t) / 2,
          );
    return [for (final p in points) ll.LatLng(p.lat, p.lng)];
  }
}

class _Glass extends StatefulWidget {
  const _Glass({
    required this.child,
    this.onTap,
    this.tooltip,
    this.expanded,
    this.circle = false,
    this.padding = EdgeInsets.zero,
    this.readAt,
  });
  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;

  /// `aria-expanded`: null for a control that opens nothing.
  final bool? expanded;
  final bool circle;
  final EdgeInsetsGeometry padding;

  /// The place among the buttons at the top for a screen reader. By its own
  /// rules it would read the one in the other corner between them.
  final double? readAt;

  @override
  State<_Glass> createState() => _GlassState();
}

class _GlassState extends State<_Glass> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final ring = _hover ? theme.glassRingHover : theme.glassRing;
    final OutlinedBorder shape = widget.circle
        ? CircleBorder(side: BorderSide(color: ring))
        : StadiumBorder(side: BorderSide(color: ring));
    Widget box = DecoratedBox(
      decoration: BoxDecoration(
        shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: widget.circle ? null : BorderRadius.circular(999),
        boxShadow: _glassShadow,
      ),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: BackdropFilter(
            filter: _glassFilter,
            child: Material(
              color: _hover ? theme.glassHover : theme.glass,
              shape: shape,
              child: InkWell(
                customBorder: shape,
                onTap: widget.onTap,
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(padding: widget.padding, child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    box = MergeSemantics(
      child: Semantics(
        button: true,
        expanded: widget.expanded,
        label: widget.tooltip,
        sortKey: widget.readAt == null ? null : OrdinalSortKey(widget.readAt!),
        child: box,
      ),
    );
    if (widget.tooltip != null) {
      // The label above has the name. In semantics, the tooltip of the first
      // button would become the one of the whole map.
      box = Tooltip(
        message: widget.tooltip!,
        excludeFromSemantics: true,
        child: box,
      );
    }
    return box;
  }
}

/// The credit of the tiles, a link if they have an address for it.
class _Credit extends StatelessWidget {
  const _Credit(this.tiles);
  final MapTiles tiles;

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final url = Uri.tryParse(tiles.attributionUrl ?? '');
    final link = url != null && (url.isScheme('https') || url.isScheme('http'));
    final credit = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Text(
        tiles.attribution,
        style: TextStyle(
          fontSize: theme.typography.size(11),
          height: 15 / 11,
          color: link ? theme.ink : theme.muted,
          decoration: link ? TextDecoration.underline : null,
          fontFamily: theme.fontFamily ?? 'Helvetica Neue',
          fontFamilyFallback: theme.fontFamily == null
              ? const ['Arial', 'Helvetica']
              : null,
        ),
      ),
    );
    // Large text would hide the map below: 300% needs a quarter of a phone's.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Material(
        color: theme.canvas.withValues(alpha: theme.canvas.a * 0.9),
        child: link
            ? Semantics(
                link: true,
                linkUrl: url,
                child: InkWell(
                  onTap: () => OpenUiScope.servicesOf(context).openUrl(url),
                  child: credit,
                ),
              )
            : credit,
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.canvas,
        border: Border.all(color: theme.border),
        borderRadius: BorderRadius.circular(theme.radii.lg),
        boxShadow: theme.shadow,
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    );
  }
}

/// The labels to show, by index, so that none covers another: [labels] are
/// their places on the map, in order. The label at [first] (the selected
/// pin's, or -1) always shows, and of two others the earlier one. The map
/// repeats itself after [world] pixels, so places on both sides of the date
/// line can be neighbours.
Set<int> shownLabels(
  List<Rect> labels, {
  int first = -1,
  double world = double.infinity,
}) {
  bool collide(Rect a, Rect b) {
    final apart = (a.center.dx - b.center.dx).abs();
    final around = world.isFinite ? apart % world : apart;
    return math.min(around, world - around) < (a.width + b.width) / 2 &&
        a.top < b.bottom &&
        b.top < a.bottom;
  }

  final shown = <int>{if (first >= 0) first};
  for (final (i, label) in labels.indexed) {
    if (shown.every((other) => !collide(labels[other], label))) shown.add(i);
  }
  return shown;
}

/// The measures of the pins, at the text size of the user.
class _PinStyle {
  _PinStyle._(this.label, this.scaler, this.maxLabel, this.lineHeight);

  factory _PinStyle.of(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final compact = MediaQuery.sizeOf(context).width <= 520;
    final scaler = MediaQuery.textScalerOf(context);
    final fontSize = compact ? 10.0 : 12.0;
    final size = theme.typography.size(fontSize);
    final growth = scaler.scale(size) / size;
    return _PinStyle._(
      TextStyle(
        fontFamily: theme.fontFamily ?? 'Arial',
        fontFamilyFallback: theme.fontFamily == null
            ? const ['Helvetica']
            : null,
        fontSize: size,
        height: 15 / fontSize,
        fontWeight: theme.typography.semibold,
        color: theme.ink,
        shadows: [
          for (final offset in const [
            Offset(0, 1),
            Offset(0, -1),
            Offset(1, 0),
            Offset(-1, 0),
          ])
            Shadow(color: theme.canvas, offset: offset, blurRadius: 2),
        ],
      ),
      scaler,
      // Up to twice as wide: a wider label would leave the map.
      (compact ? 120 : 160) * growth.clamp(1.0, 2.0),
      scaler.scale(size) * 15 / fontSize,
    );
  }

  final TextStyle label;
  final TextScaler scaler;
  final double maxLabel, lineHeight;

  /// The face of the pin is 34px high, and its label starts 3px below it.
  static const labelTop = 37.0;

  Size get size => Size(
    math.max(160, maxLabel),
    math.max(52, (labelTop + lineHeight).ceilToDouble()),
  );

  static final _widths = <(String, TextStyle, TextScaler), double>{};

  /// Where the label of a pin at [point] is.
  Rect labelRect(String text, Offset point) {
    if (_widths.length > 500) _widths.clear();
    final width = _widths.putIfAbsent((text, label, scaler), () {
      final painter = TextPainter(
        text: TextSpan(text: text, style: label),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    });
    return Rect.fromCenter(
      center: point + Offset(0, labelTop - 17 + lineHeight / 2),
      width: math.min(width, maxLabel),
      height: lineHeight,
    );
  }
}

class _Pin extends StatefulWidget {
  const _Pin({
    required this.place,
    required this.style,
    required this.selected,
    required this.showLabel,
    required this.popIn,
    required this.onTap,
  });
  final Place place;
  final _PinStyle style;
  final bool selected;

  /// False when another label is in the way. The tooltip and screen readers
  /// have the name all the same.
  final bool showLabel;

  /// The pin is new: run the reference's pop-in.
  final bool popIn;
  final VoidCallback onTap;

  @override
  State<_Pin> createState() => _PinState();
}

class _PinState extends State<_Pin> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 104),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _in,
    curve: const Cubic(0.2, 0.7, 0.3, 1),
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 0.75,
    end: 1,
  ).animate(_curve);
  bool _started = false;
  bool _focused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.popIn && !MediaQuery.disableAnimationsOf(context)) {
      _in.forward();
    } else {
      _in.value = 1;
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final place = widget.place;
    final selected = widget.selected;
    final numbered = place.icon == null;
    final face = numbered
        ? SizedBox.square(
            dimension: 26,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.ink,
                border: Border.all(color: theme.canvas, width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x24000000),
                    offset: Offset(0, 2),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Center(
                child: Text(
                  '${place.order + 1}',
                  style: TextStyle(
                    fontSize: theme.typography.size(12),
                    height: 1,
                    fontWeight: theme.typography.semibold,
                    color: theme.onInk,
                    fontFeatures: theme.typography.tabular,
                  ),
                ),
              ),
            ),
          )
        : SizedBox.square(
            dimension: 34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.canvas,
                border: Border.all(color: theme.glassRing),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x24000000),
                    offset: Offset(0, 2),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Center(
                child: Text(
                  place.icon!,
                  style: TextStyle(
                    fontSize: theme.typography.size(18),
                    height: 1,
                  ),
                ),
              ),
            ),
          );
    final pin = Stack(
      clipBehavior: Clip.none,
      children: [
        face,
        if (selected)
          // Pin geometry inside the LTR map canvas.
          Positioned(
            left: -4,
            top: -4,
            right: -4,
            bottom: -4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: theme.ink, width: 3),
              ),
            ),
          ),
      ],
    );
    final style = widget.style;
    final content = SizedBox.fromSize(
      size: style.size,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The face keeps its size, so its number or emoji grows only a bit.
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: numbered
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: pin,
                  )
                : pin,
          ),
          if (widget.showLabel) ...[
            const SizedBox(height: 3),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: style.maxLabel),
              child: Text(
                place.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: style.label,
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      // With the number that the pin shows. An emoji has none.
      label: numbered ? '${place.order + 1}, ${place.label}' : place.label,
      sortKey: OrdinalSortKey(place.order.toDouble()),
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: Tooltip(
          message: place.label,
          excludeFromSemantics: true,
          triggerMode: TooltipTriggerMode.manual,
          waitDuration: const Duration(milliseconds: 500),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                FadeTransition(
                  opacity: _curve,
                  child: ScaleTransition(
                    scale: _scale,
                    // transform-origin: 50% 17px of the content.
                    alignment: Alignment(0, 17 / (style.size.height / 2) - 1),
                    child: content,
                  ),
                ),
                // :focus-visible: 2px at a 3px offset around the 34x52 marker.
                if (_focused)
                  // Pin geometry inside the LTR map canvas.
                  Positioned(
                    left: style.size.width / 2 - 17 - 5,
                    top: -5,
                    width: 44,
                    height: style.size.height + 10,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: theme.ink, width: 2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One button of MapLibre's zoom control.
class _ZoomButton extends StatefulWidget {
  const _ZoomButton({
    required this.label,
    required this.icon,
    required this.divider,
    required this.enabled,
    required this.onTap,
  });
  final String label;
  final String icon;
  final bool divider;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_ZoomButton> createState() => _ZoomButtonState();
}

class _ZoomButtonState extends State<_ZoomButton> {
  bool _hover = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final dark = theme.brightness == Brightness.dark;
    Widget button = Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: widget.enabled && (_hover || _pressed)
            ? const Color(0x0D000000)
            : null,
        border: widget.divider
            ? Border(
                top: BorderSide(
                  color: dark ? theme.borderStrong : const Color(0xFFDDDDDD),
                ),
              )
            : null,
      ),
      child: Center(
        child: OverflowBox(
          maxWidth: 29,
          maxHeight: 29,
          child: Opacity(
            opacity: widget.enabled ? 1 : 0.25,
            child: CustomPaint(
              size: const Size.square(29),
              painter: _IconPainter(
                widget.icon,
                dark ? const Color(0xFFCCCCCC) : const Color(0xFF333333),
              ),
            ),
          ),
        ),
      ),
    );
    if (_focused) {
      button = Stack(
        clipBehavior: Clip.none,
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Color(0xFF0096FF),
                    blurRadius: 2,
                    spreadRadius: 2,
                  ),
                ],
              ),
            ),
          ),
          button,
          PositionedDirectional(
            start: -5,
            top: -5,
            end: -5,
            bottom: -5,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: theme.ink, width: 2),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: widget.enabled,
        mouseCursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.forbidden,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              if (widget.enabled) widget.onTap();
              return null;
            },
          ),
        },
        child: Tooltip(
          message: widget.label,
          excludeFromSemantics: true,
          child: GestureDetector(
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.enabled ? widget.onTap : null,
            child: button,
          ),
        ),
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.d, this.color);
  final String d;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    writeSvgPathDataToPath(d, _ToPath(path));
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.d != d || old.color != color;
}

final class _ToPath extends PathProxy {
  _ToPath(this.path);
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
