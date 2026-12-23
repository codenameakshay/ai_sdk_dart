import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'site.dart';

const _policy = "default-src 'none'; img-src 'self'";

String _page(String body, {String policy = _policy}) =>
    '<meta http-equiv="Content-Security-Policy" content="$policy">$body';

void main() {
  late Directory out;

  void write(String path, String text) => File('${out.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    out = Directory.systemTemp.createTempSync('site_test');
    addTearDown(() => out.deleteSync(recursive: true));
    write('index.html', _page('<h2 id="code"></h2><a href="demo/">Demo</a>'));
    write(
      '404.html',
      _page('<base href="/ai_sdk_dart/"><a href="./">Home</a>'),
    );
    write(
      'demo/index.html',
      _page('<a href="../#code">Code</a>', policy: '$_policy $mapServer'),
    );
    for (final file in [
      'main.dart.wasm',
      'main.dart.mjs',
      'main.dart.js',
      for (final name in [
        'skwasm',
        'skwasm_heavy',
        'canvaskit',
        'chromium/canvaskit',
      ]) ...['canvaskit/$name.js', 'canvaskit/$name.wasm'],
    ]) {
      write('demo/$file', '');
    }
  });

  test('a complete site has no problems', () {
    expect(checkSite(out), isEmpty);
  });

  for (final (name, body, problem) in [
    ('a missing page', '<a href="guide/">', 'guide/, which does not exist'),
    ('a missing picture', '<source srcset="a.webp">', 'a.webp, which does not'),
    ('a missing heading', '<a href="#faq">', '#faq, but nothing has that id'),
    ('a link above the site', '<a href="/other/">', '/other/, which does not'),
    (
      'a font from another domain',
      '<link rel="stylesheet" href="https://fonts.googleapis.com/css2">',
      'from another domain',
    ),
    ('a script from another domain', '<script src="//a.io/b.js">', 'another'),
    (
      'a missing picture for shared links',
      '<meta property="og:image" content="https://codenameakshay.github.io'
          '/ai_sdk_dart/share.png">',
      'share.png, which does not exist',
    ),
    ('a changed Referer', '<meta name="referrer" content="origin">', 'Referer'),
  ]) {
    test('finds $name', () {
      write('index.html', _page('<h2 id="code"></h2>$body'));
      expect(checkSite(out), [contains(problem)]);
    });
  }

  test('finds a style that loads from another domain', () {
    write('style.css', 'a { background: url("https://a.io/b.png"); }');
    expect(checkSite(out), [contains('from another domain')]);
  });

  test('a link to another site is not a problem', () {
    write(
      'index.html',
      _page('<h2 id="code"></h2><a href="https://pub.dev/">pub.dev</a>'),
    );
    expect(checkSite(out), isEmpty);
  });

  test('only the demo may load from the map server', () {
    write(
      'index.html',
      _page('<h2 id="code"></h2>', policy: '$_policy $mapServer'),
    );
    write('demo/index.html', _page(''));
    expect(checkSite(out), [
      contains('demo/index.html lets'),
      contains('index.html lets'),
    ]);
  });

  test('finds a page without a policy and a renderer that is gone', () {
    write('index.html', '<h2 id="code"></h2>');
    File('${out.path}/demo/canvaskit/skwasm_heavy.wasm').deleteSync();
    expect(checkSite(out), [
      contains('skwasm_heavy.wasm is missing'),
      contains('no strict Content-Security-Policy'),
    ]);
  });

  test('takes the start call out of the loader', () {
    const settings = 'buildConfig = {"useLocalCanvasKit":true};\n';
    expect(withoutStartCall('${settings}_flutter.loader.load({});'), settings);
  });

  for (final (name, bootstrap) in [
    ('has no start call', '{"useLocalCanvasKit":true}'),
    ('uses the CDN', '{} _flutter.loader.load({});'),
  ]) {
    test('refuses a loader that $name', () {
      expect(() => withoutStartCall(bootstrap), throwsFormatException);
    });
  }

  test('the page shows the code of the tested samples', () {
    final page = File('site/public/index.html').readAsStringSync();
    final shown = {
      for (final match in RegExp(
        r'data-sample="(\w+)"><code>(.*?)</code>',
        dotAll: true,
      ).allMatches(page))
        match[1]!: match[2]!,
    };
    expect(shown.keys, {'draw_answer', 'ask_model'});
    for (final MapEntry(key: name, value: code) in shown.entries) {
      expect(
        code,
        const HtmlEscape(
          HtmlEscapeMode.element,
        ).convert(File('site/samples/$name.dart').readAsStringSync()),
      );
    }
  });
}
