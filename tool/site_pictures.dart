// `make site-pictures`: takes the pictures of the demo site from the real app in
// build/site, and draws the icon and the picture for shared links.
//
//   make site && make site-pictures && make site
//
// It drives a headless Chrome with an empty profile. Set CHROME to its path if
// it is not in the usual place. The map loads a few images from OpenStreetMap,
// whose policy is against scripted use: run it only when the pictures must
// change, and never in CI.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _base = '/ai_sdk_dart/';
const _public = 'site/public';

Future<void> main() async {
  final server = await _serve();
  final chrome = await _Chrome.start();
  try {
    final url = 'http://127.0.0.1:${server.port}$_base';
    await Future.wait([
      for (final dark in [false, true]) ...[
        _answer(chrome, url, 'demo', width: 880, height: 820, dark: dark),
        _answer(chrome, url, 'demo-phone', width: 390, height: 760, dark: dark),
        _details(chrome, url, dark: dark),
      ],
    ]);
    // These two show the pictures above, so they come last.
    await _draw(chrome, url, 'share', 'share.png', width: 1200, height: 630);
    await _draw(
      chrome,
      url,
      'icon',
      '../icon-192.png',
      width: 192,
      height: 192,
    );
  } finally {
    await chrome.stop();
    await server.close(force: true);
  }
  stdout.writeln('Look at $_public/pictures, then run `make site` again.');
  // Unused timers and sockets would keep the program for half a minute.
  exit(0);
}

/// The first answer of the demo.
Future<void> _answer(
  _Chrome chrome,
  String url,
  String name, {
  required int width,
  required int height,
  required bool dark,
}) async {
  final page = await chrome.open(width, height, dark: dark);
  await page.startDemo(url);
  await page.save('$name${dark ? '-dark' : ''}.webp');
}

/// The sliders, and the question before a tool runs.
Future<void> _details(_Chrome chrome, String url, {required bool dark}) async {
  final page = await chrome.open(600, 900, dark: dark);
  final suffix = dark ? '-dark' : '';
  // The map is not in these pictures, so spare OpenStreetMap the requests.
  await page._send('Network.enable');
  await page._send('Network.setBlockedURLs', {
    'urls': ['*://tile.openstreetmap.org/*'],
  });
  await page.startDemo(url);
  await page.tap('What will it cost?', then: 'Travellers');
  await page.save('sliders$suffix.webp', top: 117, height: 620);
  await page.tap('Add it to my calendar', then: 'Approve');
  await page.save('approval$suffix.webp', top: 60, height: 620);
}

/// The picture that a chat or a social network shows for a link to the site.
const _share = '''
<style>
  @font-face { font-family: Figtree; src: url("demo/assets/assets/fonts/Figtree.ttf"); font-weight: 300 900; }
  body { margin: 0; height: 630px; overflow: hidden; background: #f8faf6; color: #17201a; font-family: Figtree; }
  div { position: absolute; left: 64px; top: 64px; bottom: 64px; width: 440px; display: flex; flex-direction: column; }
  h1 { margin: auto 0 20px; font-size: 64px; line-height: 1.08; letter-spacing: -0.02em; }
  p { margin: 0 0 auto; font-size: 27px; line-height: 1.4; color: #4b574e; }
  b { display: flex; align-items: center; gap: 16px; font-size: 27px; }
  b img { width: 52px; }
  .app { position: absolute; left: 552px; top: 64px; width: 760px; border: 1px solid #d2dace; border-radius: 14px; }
</style>
<div><b><img src="icon.svg">AI SDK Dart</b><h1>AI answers as working Flutter widgets</h1><p>One API for Claude, Gemini, OpenAI and other models</p></div>
<img class="app" src="pictures/demo.webp">
''';

/// The icon for browsers and home screens that do not take an SVG. A home
/// screen rounds the corners itself.
final _icon =
    '<style>body { margin: 0; } svg { display: block; }</style>'
    '${File('site/icon.svg').readAsStringSync()}';

Future<void> _draw(
  _Chrome chrome,
  String url,
  String drawing,
  String name, {
  required int width,
  required int height,
}) async {
  final page = await chrome.open(width, height, scale: 1);
  await page._send('Page.navigate', {'url': '$url$drawing'});
  await page._wait(
    "document.readyState == 'complete' && "
    'document.fonts.ready.then(() => true)',
  );
  await page.save(name);
}

/// Serves the new pictures and pages first, then the built app.
Future<HttpServer> _serve() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  const types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript',
    'mjs': 'text/javascript',
    'css': 'text/css',
    'wasm': 'application/wasm',
    'json': 'application/json',
    'svg': 'image/svg+xml',
    'webp': 'image/webp',
  };
  server.listen((request) async {
    final response = request.response;
    var path = request.uri.path.replaceFirst(_base, '');
    if (path.isEmpty || path.endsWith('/')) path += 'index.html';
    final file = [
      for (final root in [_public, 'build/site']) File('$root/$path'),
    ].where((file) => file.existsSync()).firstOrNull;
    final drawing = {'share': _share, 'icon': _icon}[path];
    if (drawing != null) {
      response.headers.contentType = ContentType.html;
      response.write('<!doctype html><meta charset="utf-8">$drawing');
    } else if (file == null || path.contains('..')) {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        types[path.split('.').last] ?? 'application/octet-stream',
      );
      await response.addStream(file.openRead());
    }
    await response.close();
  });
  return server;
}

/// A headless Chrome, driven over the DevTools protocol.
class _Chrome {
  _Chrome._(this._process, this._profile, this._socket) {
    _socket.listen((data) {
      final message = jsonDecode(data as String) as Map<String, dynamic>;
      final answer = _answers.remove(message['id']);
      if (message['error'] case final Object error) {
        answer?.completeError(StateError('$error'));
      } else {
        answer?.complete(message['result'] as Map<String, dynamic>);
      }
    });
  }

  final Process _process;
  final Directory _profile;
  final WebSocket _socket;
  final _answers = <int, Completer<Map<String, dynamic>>>{};
  var _id = 0;

  static Future<_Chrome> start() async {
    final profile = Directory.systemTemp.createTempSync('site_pictures');
    final process = await Process.start(
      Platform.environment['CHROME'] ??
          (Platform.isMacOS
              ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
              : 'google-chrome'),
      [
        '--headless=new',
        '--remote-debugging-port=0',
        '--user-data-dir=${profile.path}',
        '--no-first-run',
        '--hide-scrollbars',
        // Several pages draw at the same time.
        '--disable-renderer-backgrounding',
        '--disable-backgrounding-occluded-windows',
        'about:blank',
      ],
    );
    unawaited(process.stdout.drain<void>());
    final address = Completer<String>();
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            final match = RegExp(r'ws://\S+').firstMatch(line);
            if (match != null && !address.isCompleted) {
              address.complete(match[0]);
            }
          },
          onDone: () {
            if (!address.isCompleted) {
              address.completeError(StateError('Chrome did not start'));
            }
          },
        );
    return _Chrome._(
      process,
      profile,
      await WebSocket.connect(await address.future),
    );
  }

  Future<Map<String, dynamic>> send(
    String method, [
    Map<String, Object?> params = const {},
    String? session,
  ]) {
    final id = ++_id;
    final answer = _answers[id] = Completer();
    _socket.add(
      jsonEncode({
        'id': id,
        'method': method,
        'params': params,
        'sessionId': ?session,
      }),
    );
    return answer.future.timeout(const Duration(seconds: 30));
  }

  /// Opens a page of its own window, so that every page gets its frames.
  Future<_Page> open(
    int width,
    int height, {
    int scale = 2,
    bool dark = false,
  }) async {
    final context = await send('Target.createBrowserContext');
    final target = await send('Target.createTarget', {
      'url': 'about:blank',
      'newWindow': true,
      'browserContextId': context['browserContextId'],
    });
    final attached = await send('Target.attachToTarget', {
      'targetId': target['targetId'],
      'flatten': true,
    });
    final page = _Page(this, attached['sessionId'] as String, width, height);
    await page._send('Emulation.setFocusEmulationEnabled', {'enabled': true});
    await page._send('Emulation.setDeviceMetricsOverride', {
      'width': width,
      'height': height,
      'deviceScaleFactor': scale,
      'mobile': false,
    });
    await page._send('Emulation.setEmulatedMedia', {
      'features': [
        {'name': 'prefers-color-scheme', 'value': dark ? 'dark' : 'light'},
      ],
    });
    return page;
  }

  Future<void> stop() async {
    // Killing it would leave its helpers, which keep this program waiting.
    await send('Browser.close');
    await _process.exitCode;
    await _socket.close();
    _profile.deleteSync(recursive: true);
  }
}

class _Page {
  _Page(this._chrome, this._session, this._width, this._height);

  final _Chrome _chrome;
  final String _session;
  final int _width;
  final int _height;

  Future<Map<String, dynamic>> _send(
    String method, [
    Map<String, Object?> params = const {},
  ]) => _chrome.send(method, params, _session);

  /// Waits until [expression] gives something, and returns it.
  Future<Object> _wait(String expression) async {
    for (var i = 0; i < 200; i++) {
      final answer = await _send('Runtime.evaluate', {
        'expression': expression,
        'returnByValue': true,
        'awaitPromise': true,
      });
      final value = (answer['result'] as Map)['value'];
      if (value != null && value != false) return value as Object;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('Never happened: $expression');
  }

  /// Opens the demo and asks its first question.
  Future<void> startDemo(String url) async {
    await _send('Page.navigate', {'url': '${url}demo/'});
    // Flutter names its widgets in the page once somebody asks for it.
    await _wait(
      "(document.querySelector('flt-semantics-placeholder')?.click(), "
      "document.querySelector('flt-semantics') != null)",
    );
    await tap('Plan a weekend in Porto', then: 'What will it cost?');
  }

  /// Clicks the widget called [name], and waits for the one called [then].
  Future<void> tap(String name, {required String then}) async {
    String find(String name) =>
        "[...document.querySelectorAll('flt-semantics')].findLast((e) => "
        "(e.getAttribute('aria-label') ?? e.innerText ?? '').trim()"
        '.startsWith(${jsonEncode(name)}))';
    final at =
        await _wait(
              '(() => { const box = ${find(name)}?.getBoundingClientRect(); '
              'return box && [box.x + box.width / 2, box.y + box.height / 2]; })()',
            )
            as List;
    Future<void> mouse(String type, Object? x, Object? y) => _send(
      'Input.dispatchMouseEvent',
      {'type': type, 'x': x, 'y': y, 'button': 'left', 'clickCount': 1},
    );
    await mouse('mousePressed', at[0], at[1]);
    await mouse('mouseReleased', at[0], at[1]);
    // Away from everything that shows a tooltip.
    await mouse('mouseMoved', _width / 2, 2);
    await _wait('${find(then)} != null');
    // The page scrolls to the answer, and the map images arrive.
    await Future<void>.delayed(const Duration(seconds: 4));
  }

  /// Saves the page, or only a strip of it.
  Future<void> save(String name, {int top = 0, int? height}) async {
    final shot = await _send('Page.captureScreenshot', {
      'format': name.split('.').last,
      if (name.endsWith('.webp')) 'quality': 82,
      'clip': {
        'x': 0,
        'y': top,
        'width': _width,
        'height': height ?? _height,
        'scale': 1,
      },
    });
    File('$_public/pictures/$name')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(base64Decode(shot['data'] as String));
    stdout.writeln(name);
  }
}
