import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'image_host_provider.dart';

/// A place on a map.
typedef LatLng = ({double lat, double lng});

/// Draws icon [name] (lucide kebab-case: "map-pin") at [size] in [color], or
/// returns null when it has no such icon.
typedef OpenUiIconResolver =
    Widget? Function(String name, double size, Color color, double strokeWidth);

/// Returns the image for [url], or null to block it.
typedef OpenUiImageLoader = ImageProvider? Function(Uri url);

/// A fenced code block in Markdown: ```<info>\n<body>\n```.
@immutable
final class MarkdownFence {
  const MarkdownFence({
    required this.info,
    required this.body,
    required this.isComplete,
  });

  /// Everything after the opening backticks, trimmed: "chart" or
  /// "dart title=main.dart".
  final String info;

  final String body;

  /// Whether the closing fence has arrived. False while a fence is still
  /// streaming: its builder still runs, so it can show a skeleton or a partial
  /// render, or return null to keep the plain block until the fence closes.
  final bool isComplete;

  /// The first word of [info], the key builders are registered under; empty
  /// when the fence has no info string.
  String get tag {
    final end = info.indexOf(RegExp(r'\s'));
    return end < 0 ? info : info.substring(0, end);
  }
}

/// Draws [fence], or returns null to show the plain code block. It also runs
/// for a fence that is still streaming ([MarkdownFence.isComplete] false);
/// returning null there, or for a body that fails to parse, keeps the plain
/// block.
typedef MarkdownFenceBuilder =
    Widget? Function(BuildContext context, MarkdownFence fence);

/// What components need from the host app. Nothing here calls a server the
/// host did not choose: by default there are no map tiles and no images.
@immutable
final class OpenUiServices {
  const OpenUiServices({
    this._openUrl,
    this._copyText,
    this.searchImages,
    this.streetRoute,
    this.mapTiles,
    this.imageLoader,
    this.embedReferrer,
    this.icons,
    this.fontFamily,
    this.markdownFences,
  });

  /// The Referer native YouTube embeds send, such as https://com.example.app.
  final String? embedReferrer;

  final Future<void> Function(Uri url)? _openUrl;
  final Future<void> Function(String text)? _copyText;

  /// Photo URLs for a query such as "Belém Tower Lisbon", best first. Without
  /// it, `SearchImage` takes no space.
  final Future<List<Uri>> Function(String query)? searchImages;

  /// The street path through [stops] in order, or null when routing fails.
  /// Without it, a `Map` route draws straight segments.
  final Future<List<LatLng>?> Function(List<LatLng> stops)? streetRoute;

  /// Raster tiles for `Map`, chosen by brightness. Null (the default) draws no
  /// tiles; pass [esriStreetTiles] to opt in.
  final MapTiles? mapTiles;

  /// Images for `Image`, `SearchImage` and YouTube thumbnails. Null (the
  /// default) blocks them all; see [networkImages] and [allowImageHosts].
  ///
  /// It does not reach inside an `HtmlView` page from open_intelligent_ui_web:
  /// that page may load images from any https host. Leave that package out to
  /// keep every image behind this loader.
  final OpenUiImageLoader? imageLoader;

  /// Icons by name, tried before the built-in set. Null or a null result
  /// falls back to the built-in icons, and a name neither draws shows nothing.
  final OpenUiIconResolver? icons;

  /// The text font when the view's theme sets none, like [icons] a bundled
  /// resource: the open_intelligent_ui package supplies its Inter here.
  final String? fontFamily;

  /// Builders by fence tag for every Markdown block below the scope, the
  /// chat's prose fallback included. Compared by identity like the function
  /// members, so pass a const or long-lived map.
  final Map<String, MarkdownFenceBuilder>? markdownFences;

  /// Gives [url] to the host's openUrl function; without one it does nothing.
  ///
  /// Links and actions in an answer only ever pass http(s) URLs. A host's own
  /// component can pass any scheme, such as `mailto:`, and the function decides
  /// what to do with it. open_intelligent_ui's default opens it outside the app.
  Future<void> openUrl(Uri url) => _openUrl?.call(url) ?? Future<void>.value();

  /// Copies text; the default uses the system clipboard.
  Future<void> copyText(String text) =>
      _copyText?.call(text) ?? Clipboard.setData(ClipboardData(text: text));

  /// Equal when every member is equal. Function members compare as Dart
  /// functions do: the same top-level, static or bound-method tear-off is
  /// equal, a closure written inline in `build` is not.
  @override
  bool operator ==(Object other) =>
      other is OpenUiServices &&
      other._openUrl == _openUrl &&
      other._copyText == _copyText &&
      other.searchImages == searchImages &&
      other.streetRoute == streetRoute &&
      other.mapTiles == mapTiles &&
      other.imageLoader == imageLoader &&
      other.embedReferrer == embedReferrer &&
      other.icons == icons &&
      other.fontFamily == fontFamily &&
      other.markdownFences == markdownFences;

  @override
  int get hashCode => Object.hash(
    _openUrl,
    _copyText,
    searchImages,
    streetRoute,
    mapTiles,
    imageLoader,
    embedReferrer,
    icons,
    fontFamily,
    markdownFences,
  );

  /// These services, with [fallback]'s openUrl, copyText, searchImages,
  /// streetRoute, imageLoader, embedReferrer, icons, fontFamily and
  /// markdownFences wherever this sets none.
  /// mapTiles is always this one's. Returns this when [fallback] fills nothing.
  OpenUiServices orElse(OpenUiServices fallback) {
    final fills =
        (_openUrl == null && fallback._openUrl != null) ||
        (_copyText == null && fallback._copyText != null) ||
        (searchImages == null && fallback.searchImages != null) ||
        (streetRoute == null && fallback.streetRoute != null) ||
        (imageLoader == null && fallback.imageLoader != null) ||
        (embedReferrer == null && fallback.embedReferrer != null) ||
        (icons == null && fallback.icons != null) ||
        (fontFamily == null && fallback.fontFamily != null) ||
        (markdownFences == null && fallback.markdownFences != null);
    if (!fills) return this;
    return OpenUiServices(
      openUrl: _openUrl ?? fallback._openUrl,
      copyText: _copyText ?? fallback._copyText,
      searchImages: searchImages ?? fallback.searchImages,
      streetRoute: streetRoute ?? fallback.streetRoute,
      mapTiles: mapTiles,
      imageLoader: imageLoader ?? fallback.imageLoader,
      embedReferrer: embedReferrer ?? fallback.embedReferrer,
      icons: icons ?? fallback.icons,
      fontFamily: fontFamily ?? fallback.fontFamily,
      markdownFences: markdownFences ?? fallback.markdownFences,
    );
  }
}

/// Loads every http(s) image.
ImageProvider? networkImages(Uri url) => _httpImage(url);

/// Loads images only from [hosts] and their subdomains; other hosts are
/// blocked. Host names are case-insensitive. Redirects are rejected so an
/// allowed server cannot load an image from a different host. Only HTTP and
/// HTTPS URLs are accepted. On web, the image server must allow the app's
/// origin with CORS; otherwise the image fails closed. An image larger than
/// [maxBytes], or whose fetch takes longer than [timeout], fails.
OpenUiImageLoader allowImageHosts(
  Iterable<String> hosts, {
  int maxBytes = defaultImageMaxBytes,
  Duration timeout = defaultImageTimeout,
}) {
  final allowed = {for (final h in hosts) h.toLowerCase()};
  return (url) {
    if (url.scheme != 'http' && url.scheme != 'https') return null;
    final host = url.host.toLowerCase();
    final ok = allowed.any((h) => host == h || host.endsWith('.$h'));
    return ok
        ? AllowlistedImageProvider(url, maxBytes: maxBytes, timeout: timeout)
        : null;
  };
}

ImageProvider? _httpImage(Uri url) => switch (url.scheme) {
  'http' || 'https' => NetworkImage(url.toString()),
  _ => null,
};

/// A raster tile source: a URL template with `{z}`, `{x}` and `{y}`.
@immutable
final class MapTiles {
  const MapTiles({
    required this.light,
    required this.dark,
    required this.attribution,
    this.attributionUrl,
    this.userAgent,
  });
  final String light;
  final String dark;

  /// The credit that the map shows for its tiles.
  final String attribution;

  /// The page that [attribution] links to. A tap gives it to
  /// [OpenUiServices.openUrl]. Without it, the credit is plain text.
  final String? attributionUrl;

  /// The User-Agent of the tile requests, such as
  /// `MyTownMaps/1.4 (+https://example.org)`. Some tile servers, such as
  /// OpenStreetMap's, require one that names your app. Without it, the
  /// requests name this library.
  ///
  /// It has no effect on the web, where the browser sets its own. A server that
  /// needs to know your site reads the Referer there.
  final String? userAgent;

  @override
  bool operator ==(Object other) =>
      other is MapTiles &&
      other.light == light &&
      other.dark == dark &&
      other.attribution == attribution &&
      other.attributionUrl == attributionUrl &&
      other.userAgent == userAgent;

  @override
  int get hashCode =>
      Object.hash(light, dark, attribution, attributionUrl, userAgent);
}

/// The reference's raster basemap (Esri World Street Map and Dark Gray).
const esriStreetTiles = MapTiles(
  light:
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
  dark:
      'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}',
  attribution: 'Tiles © Esri · OpenStreetMap contributors',
);

/// Provides [OpenUiServices] to the components below it, into routes too.
class OpenUiScope extends InheritedTheme {
  const OpenUiScope({super.key, required this.services, required super.child});
  final OpenUiServices services;

  static OpenUiServices servicesOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OpenUiScope>()?.services ??
      const OpenUiServices();

  @override
  bool updateShouldNotify(OpenUiScope old) => services != old.services;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      OpenUiScope(services: services, child: child);
}
