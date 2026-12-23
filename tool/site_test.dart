import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
    ('a link in single quotes', "<a href='gone/'>", 'without double quotes'),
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

  test('the demo says that it failed, until its first frame is there', () {
    final result = Process.runSync('node', [
      '-e',
      '''
let found = {
  bar: {remove: () => delete found.bar},
  status: {textContent: 'Loading'},
  loading: {remove: () => found = {}},
};
const on = {};
globalThis.addEventListener = (name, listener) => on[name] = listener;
globalThis.document = {
  getElementById: (id) => found[id] ?? null,
  createElement: () => ({}),
  head: {append() {}},
};
console.error = () => {};
${File('site/public/demo/loading.js').readAsStringSync()}
const seen = () => console.log(Object.keys(found) + ': ' + found.status?.textContent.slice(0, 24));
seen();
on.error({error: 'one'});
on.unhandledrejection({reason: 'two'});
seen();
on['flutter-first-frame']();
on.error({error: 'three'});
seen();
''',
    ]);
    expect(result.stderr, isEmpty);
    expect('${result.stdout}'.trim().split('\n'), [
      'bar,status,loading: Loading',
      'status,loading: The demo could not start',
      ': undefined',
    ]);
  });

  // Without the name of a file, `dart run` ignores --define, and the key is
  // empty.
  test('the command with the key names a file', () {
    final page = File('site/public/index.html').readAsStringSync();
    expect(
      page,
      contains(RegExp(r'dart run <b>--define=\S+</b> bin/main\.dart<')),
    );
  });

  test('the numbers about the answers are those of the showcase app', () {
    const assets = 'examples/showcase/assets';
    Map<String, dynamic> read(String path) =>
        jsonDecode(File('$assets/$path').readAsStringSync())
            as Map<String, dynamic>;
    final page = File('site/public/index.html').readAsStringSync();
    String paragraph(String id) =>
        RegExp('<p id="$id">(.*?)</p>').firstMatch(page)![1]!;

    final days = <String>{};
    // For each model, how many questions, good answers and first tries.
    final counts = <List<int>>[];
    var most = 0;
    for (final model in ['claude', 'gemini']) {
      final recording = read('recordings/$model.json');
      final answers = (recording['answers'] as Map).values.cast<Map>();
      final refused = [
        for (final answer in answers) (answer['refused'] as List).length,
      ];
      counts.add([
        answers.length + (recording['unanswered'] as Map).length,
        answers.length,
        refused.where((count) => count == 0).length,
      ]);
      most = [most, for (final count in refused) count + 1].reduce(max);
      days.addAll(answers.map((answer) => answer['recordedOn'] as String));
    }
    final [[asked, good, claude], [geminiAsked, geminiGood, gemini]] = counts;
    expect([geminiAsked, geminiGood], [asked, good]);
    expect(
      paragraph('recorded'),
      allOf(
        contains('passed for $good of $asked questions'),
        contains('Claude needed one try for $claude of them'),
        contains('Gemini for $gemini.'),
        contains('One answer took $most tries'),
      ),
    );
    // The page names one day.
    expect(days, {'2026-12-23'});
    expect(page, contains('gave the answers on 23 December 2026'));

    final questions =
        jsonDecode(File('$assets/live_test/questions.json').readAsStringSync())
            as List;
    final failed = read('live_test/failed_checks.json').keys;
    String passed(String model) {
      final bad = failed.where((key) => key.startsWith('$model-')).length;
      return '${questions.length - bad} of ${questions.length}';
    }

    expect(
      paragraph('live-test'),
      allOf(
        contains('${questions.length} other questions'),
        contains('check in ${passed('claude')} answers'),
        contains('</code> in ${passed('gemini')}.'),
      ),
    );
  });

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
