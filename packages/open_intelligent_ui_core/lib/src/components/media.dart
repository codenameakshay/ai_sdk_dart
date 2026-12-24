import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services.dart';
import '../theme.dart';
import '../view.dart';
import 'glyph.dart';

const _iconSizes = {'sm': 14.0, 'md': 18.0, 'lg': 24.0, 'xl': 32.0};

/// `Icon(name, size?, color?)`. Like an svg with a width and a height, it keeps
/// its size at the start of a column or a cell that stretches its children.
Widget buildIcon(BuildContext context, OpenUiNode node) => Align(
  alignment: AlignmentDirectional.topStart,
  widthFactor: 1,
  heightFactor: 1,
  child: Glyph(
    node.props.string('name'),
    size: _iconSizes[node.props.string('size') ?? 'md'] ?? 18,
    color: node.theme.fg(node.props['color']),
  ),
);

/// Whether a `SearchImage` has a way to find a photo.
bool canSearchPhotos(OpenUiServices services) => services.searchImages != null;

/// `SearchImage(query, aspectRatio?, radius?, fit?)`.
Widget buildSearchImage(BuildContext context, OpenUiNode node) {
  if (!canSearchPhotos(node.services)) return const SizedBox.shrink();
  final incomplete =
      (node.isStreaming && node.element.isPartial) ||
      node.props.incompleteProps.contains('query');
  return Photo(
    query: incomplete ? '' : (node.props.string('query') ?? ''),
    aspectRatio: node.props.number('aspectRatio'),
    radius: node.props['radius'],
    fit: node.props.string('fit'),
  );
}

/// `Image(src, alt, aspectRatio?, radius?, fit?)`.
Widget buildImage(BuildContext context, OpenUiNode node) {
  final partial = node.isStreaming && node.element.isPartial;
  final incompleteSrc = partial || node.props.incompleteProps.contains('src');
  final incompleteAlt = partial || node.props.incompleteProps.contains('alt');
  return Photo(
    query: incompleteAlt ? '' : (node.props.string('alt') ?? ''),
    src: incompleteSrc ? null : node.props.string('src'),
    aspectRatio: node.props.number('aspectRatio'),
    radius: node.props['radius'],
    fit: node.props.string('fit'),
  );
}

/// Searches made through each [OpenUiServices.searchImages], by query. A
/// failure or an empty answer is retried next time.
final Expando<Map<String, Future<List<Uri>>>> _searches = Expando();

Future<List<Uri>> _search(OpenUiServices services, String query) {
  final search = services.searchImages!;
  final cache = _searches[search] ??= {};
  final hit = cache[query];
  if (hit != null) return hit;
  final request = search(query).then(
    (urls) {
      final https = [
        for (final u in urls)
          if (u.scheme == 'https' || u.scheme == 'http') u,
      ];
      final unique = [
        ...{...https},
      ];
      if (unique.isEmpty) cache.remove(query);
      return unique;
    },
    onError: (Object _) {
      cache.remove(query);
      return <Uri>[];
    },
  );
  if (cache.length > 200) cache.remove(cache.keys.first);
  return cache[query] = request;
}

/// Marks a photo as a media row's photo, which the reference shows at 4:3.
class MediaRowSlot extends InheritedWidget {
  const MediaRowSlot({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MediaRowSlot>() != null;

  @override
  bool updateShouldNotify(MediaRowSlot old) => false;
}

/// A photo from [src], or, without one or when it fails, the best search
/// result for [query]. The query waits 500ms to settle: it may still stream.
class Photo extends StatefulWidget {
  const Photo({
    super.key,
    required this.query,
    this.src,
    this.aspectRatio,
    this.radius,
    this.fit,
  });
  final String query;
  final String? src;
  final num? aspectRatio;
  final Object? radius;
  final String? fit;

  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  final Set<Uri> _failed = {};
  String? _searched;
  List<Uri>? _found;
  Timer? _debounce;
  Future<List<Uri>> Function(String query)? _searchService;
  OpenUiImageLoader? _imageLoader;
  int _searchGeneration = 0;
  int _imageLoaderGeneration = 0;
  bool _servicesInitialized = false;

  Uri? get _src => webUri(widget.src);
  String get _alt => widget.query.trim();
  ImageProvider? _load(Uri u) =>
      OpenUiScope.servicesOf(context).imageLoader?.call(u);
  bool get _needSearch =>
      (_src == null || _failed.contains(_src) || _load(_src!) == null) &&
      _alt.length > 2;

  ({Uri url, ImageProvider image})? _firstLoadable(Iterable<Uri> candidates) {
    for (final u in candidates) {
      if (_failed.contains(u)) continue;
      final image = _load(u);
      if (image != null) return (url: u, image: image);
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = OpenUiScope.servicesOf(context);
    if (_servicesInitialized) {
      if (!identical(services.searchImages, _searchService)) {
        _searchGeneration++;
        _searched = null;
        _found = null;
      }
      if (!identical(services.imageLoader, _imageLoader)) {
        _imageLoaderGeneration++;
        _failed.clear();
      }
    }
    _servicesInitialized = true;
    _searchService = services.searchImages;
    _imageLoader = services.imageLoader;
    _schedule();
  }

  @override
  void didUpdateWidget(Photo old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.src != widget.src) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = null;
    final services = OpenUiScope.servicesOf(context);
    if (!_needSearch || services.searchImages == null || _searched == _alt) {
      return;
    }
    final query = _alt;
    final searchGeneration = _searchGeneration;
    _debounce = Timer(const Duration(milliseconds: 500), () async {
      final found = await _search(services, query);
      if (mounted &&
          _alt == query &&
          searchGeneration == _searchGeneration &&
          identical(_searchService, services.searchImages)) {
        setState(() {
          _searched = query;
          _found = found;
        });
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final services = OpenUiScope.servicesOf(context);
    final found = _searched == _alt ? _found : null;
    final candidates = [?_src, ...?found];
    final loaded = _firstLoadable(candidates);
    final settled =
        loaded == null &&
        (!_needSearch || services.searchImages == null || found != null);
    final ratio = MediaRowSlot.of(context)
        ? 4 / 3
        : widget.aspectRatio != null &&
              widget.aspectRatio! > 0.2 &&
              widget.aspectRatio! < 5
        ? widget.aspectRatio!.toDouble()
        : 1.5;
    final radius = theme.radiusOf(widget.radius ?? 'lg') ?? theme.radii.lg;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final Widget content;
    if (loaded != null) {
      final url = loaded.url;
      final imageLoaderGeneration = _imageLoaderGeneration;
      content = Image(
        image: loaded.image,
        key: ValueKey(url),
        fit: widget.fit == 'contain' ? BoxFit.contain : BoxFit.cover,
        semanticLabel: _alt,
        frameBuilder: (context, child, frame, sync) {
          final loaded = sync || frame != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (!loaded && !reduce)
                const _Shimmer(key: ValueKey('iui-shimmer')),
              AnimatedOpacity(
                opacity: loaded ? 1 : 0,
                duration: reduce
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                curve: Curves.ease,
                child: child,
              ),
            ],
          );
        },
        errorBuilder: (context, error, stack) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                imageLoaderGeneration == _imageLoaderGeneration &&
                identical(_imageLoader, services.imageLoader)) {
              setState(() => _failed.add(url));
              _schedule();
            }
          });
          return const SizedBox.expand();
        },
      );
    } else {
      content = Semantics(
        label: _alt,
        image: true,
        child: settled
            ? Center(
                child: Glyph(
                  'image',
                  size: 26,
                  color: theme.borderStrong,
                  strokeWidth: 1.5,
                ),
              )
            : reduce
            ? const SizedBox.expand()
            : const _Shimmer(key: ValueKey('iui-shimmer')),
      );
    }
    return AspectRatio(
      aspectRatio: ratio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: theme.surface,
          child: SizedBox.expand(child: content),
        ),
      ),
    );
  }
}

/// The sweep of light across a photo that is still loading.
class _Shimmer extends StatefulWidget {
  const _Shimmer({super.key});

  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ShimmerPainter(_sweep, OpenUiTheme.of(context).canvas),
    size: Size.infinite,
  );
}

class _ShimmerPainter extends CustomPainter {
  _ShimmerPainter(this.progress, this.canvas) : super(repaint: progress);
  final Animation<double> progress;
  final Color canvas;

  @override
  void paint(Canvas target, Size size) {
    final p = 1.2 - 2.4 * progress.value;
    final band = Rect.fromLTWH(
      -1.2 * size.width * p,
      0,
      2.2 * size.width,
      size.height,
    );
    // Clear ends in the canvas colour so the fade does not pass through black.
    final shader = LinearGradient(
      colors: [
        canvas.withValues(alpha: 0),
        canvas.withValues(alpha: 0.55),
        canvas.withValues(alpha: 0),
      ],
      stops: const [0.3, 0.5, 0.7],
    ).createShader(band);
    target.drawRect(band, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ShimmerPainter old) => old.canvas != canvas;
}
