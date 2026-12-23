// The second half of `make site`: puts the pages of site/public/ around the
// Flutter app in build/site/demo, and checks the result.
//
//   dart tool/site.dart
import 'dart:convert';
import 'dart:io';

/// Where the site will live. GitHub Pages serves a project in a subfolder.
final siteUrl = Uri.parse('https://codenameakshay.github.io/ai_sdk_dart/');

/// The only other server that a page may ask for anything: the demo's map.
const mapServer = 'https://tile.openstreetmap.org';

/// Files of `flutter build web` that no page loads. They are two thirds of it.
final _unused = RegExp(
  r'^(flutter\.js|flutter\.js\.map|flutter_service_worker\.js|version\.json|'
  r'manifest\.json|favicon\.png|icons/.*|canvaskit/.*\.symbols|'
  r'canvaskit/wimp\..*|canvaskit/webparagraph/.*)$',
);

/// What the loader can ask for, depending on the browser.
const _renderers = [
  'main.dart.wasm',
  'main.dart.mjs',
  'main.dart.js',
  'canvaskit/skwasm',
  'canvaskit/skwasm_heavy',
  'canvaskit/canvaskit',
  'canvaskit/chromium/canvaskit',
];

/// Adds the [pages] to [out], which holds a fresh web build in `demo/`.
void assemble({required Directory pages, required Directory out}) {
  final app = Directory('${out.path}/demo');
  for (final path in _files(app).where(_unused.hasMatch)) {
    File('${app.path}/$path').deleteSync();
  }
  final bootstrap = File('${app.path}/flutter_bootstrap.js');
  bootstrap.writeAsStringSync(withoutStartCall(bootstrap.readAsStringSync()));
  for (final path in _files(pages)) {
    File('${out.path}/$path').parent.createSync(recursive: true);
    File('${pages.path}/$path').copySync('${out.path}/$path');
  }
}

/// Flutter's loader and build settings, without the call that starts the app.
///
/// `site/public/demo/loading.js` makes that call with settings of its own.
String withoutStartCall(String bootstrap) {
  const start = '_flutter.loader.load(';
  final at = bootstrap.indexOf(start);
  if (at < 0 ||
      bootstrap.indexOf(start, at + 1) >= 0 ||
      !bootstrap.contains('"useLocalCanvasKit":true')) {
    throw const FormatException(
      'flutter_bootstrap.js has changed. Compare it with withoutStartCall, and '
      'check that the build used --no-web-resources-cdn.',
    );
  }
  return bootstrap.substring(0, at);
}

/// The problems of the site in [out]: files that are missing, and anything that
/// a page would load from another domain.
List<String> checkSite(Directory out) {
  final files = _files(out).toSet();
  final problems = <String>[
    for (final page in ['index.html', '404.html', 'demo/index.html'])
      if (!files.contains(page)) '$page is missing',
    for (final file in _renderers)
      for (final path
          in file.contains('main') ? [file] : ['$file.js', '$file.wasm'])
        if (!files.contains('demo/$path')) 'demo/$path is missing',
  ];
  final text = {
    for (final path in files)
      if (path.endsWith('.html') || path.endsWith('.css'))
        path: File('${out.path}/$path').readAsStringSync(),
  };

  void check(String path, String link, {required bool loads}) {
    final base = RegExp('<base href="([^"]*)"').firstMatch(text[path]!)?[1];
    final from = siteUrl.resolve(path).resolve(base ?? '');
    final Uri(:origin, path: target, :fragment) = from.resolve(link);
    if (origin != siteUrl.origin) {
      if (loads) problems.add('$path loads $link from another domain');
      return;
    }
    var file = target.startsWith(siteUrl.path)
        ? Uri.decodeComponent(target.substring(siteUrl.path.length))
        : '(outside the site)';
    if (file.isEmpty || file.endsWith('/')) file += 'index.html';
    if (!files.contains(file)) {
      problems.add('$path points to $link, which does not exist');
    } else if (fragment.isNotEmpty && !text[file]!.contains('id="$fragment"')) {
      problems.add('$path points to $link, but nothing has that id');
    }
  }

  for (final MapEntry(key: path, value: content) in text.entries) {
    for (final match in RegExp(r'url\("?([^")]+)"?\)').allMatches(content)) {
      check(path, match[1]!, loads: true);
    }
    if (path.endsWith('.css')) continue;
    for (final tag in RegExp('<([a-z]+)([^>]*)>').allMatches(content)) {
      if (tag[1] == 'base') continue;
      final attributes = {
        for (final m in RegExp('([a-z:-]+)="([^"]*)"').allMatches(tag[2]!))
          m[1]!: m[2]!,
      };
      final follows = tag[1] == 'a' || attributes['rel'] == 'canonical';
      for (final name in ['href', 'src', 'srcset']) {
        if (attributes[name] case final link?) {
          check(path, link, loads: !follows);
        }
      }
      if (attributes case {'property': 'og:image', 'content': final link}) {
        check(path, link, loads: true);
      }
    }
    if (content.contains(RegExp(r'\s(href|src|srcset)=[^"]'))) {
      problems.add(
        '$path has a link without double quotes, which is unchecked',
      );
    }
    final policy = RegExp(
      'http-equiv="Content-Security-Policy" content="([^"]*)"',
    ).firstMatch(content)?[1];
    if (policy == null || !policy.startsWith("default-src 'none';")) {
      problems.add('$path has no strict Content-Security-Policy');
    } else {
      final hosts = policy
          .split(RegExp('[ ;]+'))
          .where((word) => word.contains(RegExp('[.*]|https?:')))
          .toSet();
      final wanted = path == 'demo/index.html' ? {mapServer} : <String>{};
      if (hosts.length != wanted.length || !hosts.containsAll(wanted)) {
        problems.add('$path lets the browser load from $hosts, not $wanted');
      }
    }
    // The map server refuses requests that do not name the site.
    if (content.contains(RegExp('name="referrer"|referrerpolicy'))) {
      problems.add('$path changes the Referer');
    }
  }
  return problems;
}

/// The paths of all files in [dir], relative to it.
List<String> _files(Directory dir) => [
  for (final file in dir.listSync(recursive: true).whereType<File>())
    if (!file.path.endsWith('.DS_Store'))
      file.path.substring(dir.path.length + 1).replaceAll(r'\', '/'),
]..sort();

void main() {
  final out = Directory('build/site');
  assemble(pages: Directory('site/public'), out: out);
  final problems = checkSite(out);
  problems.forEach(stderr.writeln);
  if (problems.isNotEmpty) exit(1);

  int size(Iterable<String> paths) => [
    for (final path in paths)
      gzip.encode(File('${out.path}/$path').readAsBytesSync()).length,
  ].fold(0, (a, b) => a + b);
  final files = _files(out);
  stdout.writeln(
    jsonEncode({
      'site': out.path,
      'files': files.length,
      'gzipped MB': (size(files) / 1e6).toStringAsFixed(1),
    }),
  );
}
