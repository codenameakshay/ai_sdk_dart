// coverage:ignore-file
// Platform glue for Flutter web: real sandboxed iframes, as the reference uses.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'html_document.dart';

bool get canHostWebPages => true;

/// How a page in [htmlPageHost] reports its height.
const heightReport = HeightReport.parent;

/// Whether [event] was posted by the page in [frame]. The windows are compared
/// with `===`: Dart's `==` reads a property of its operands, which throws a
/// SecurityError for a sandboxed frame's cross-origin window.
bool isMessageFrom(web.MessageEvent event, web.HTMLIFrameElement? frame) {
  final page = frame?.contentWindow;
  return page != null && event.source.strictEquals(page).toDart;
}

/// The page in an `<iframe sandbox="allow-scripts">` with an opaque origin:
/// no access to this app, its cookies or storage, no forms, popups or
/// navigation of the app. The frame reports its height by postMessage.
Widget htmlPageHost({
  required String document,
  required ValueChanged<double> onHeight,
}) => _WebFrame(document: document, onHeight: onHeight);

/// The YouTube embed with the reference's sandbox and permissions.
Widget youTubeHost({
  required String id,
  required String title,
  String? referrer,
}) => _YouTubeFrame(key: ValueKey(id), id: id, title: title);

/// The iframe is configured once, so another video needs another key. The title
/// can still grow while the answer streams.
class _YouTubeFrame extends StatefulWidget {
  const _YouTubeFrame({super.key, required this.id, required this.title});
  final String id;
  final String title;
  @override
  State<_YouTubeFrame> createState() => _YouTubeFrameState();
}

class _YouTubeFrameState extends State<_YouTubeFrame> {
  web.HTMLIFrameElement? _frame;

  @override
  void didUpdateWidget(_YouTubeFrame old) {
    super.didUpdateWidget(old);
    _frame?.title = widget.title;
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'iframe',
    onElementCreated: (element) {
      final frame = _frame = element as web.HTMLIFrameElement
        ..src = 'https://www.youtube-nocookie.com/embed/${widget.id}'
        ..title = widget.title
        ..allow =
            'accelerometer; encrypted-media; gyroscope; picture-in-picture; fullscreen'
        ..referrerPolicy = 'strict-origin-when-cross-origin';
      frame.setAttribute(
        'sandbox',
        'allow-scripts allow-same-origin allow-presentation allow-popups',
      );
      frame.style
        ..border = '0'
        ..width = '100%'
        ..height = '100%';
    },
  );
}

class _WebFrame extends StatefulWidget {
  const _WebFrame({required this.document, required this.onHeight});
  final String document;
  final ValueChanged<double> onHeight;
  @override
  State<_WebFrame> createState() => _WebFrameState();
}

class _WebFrameState extends State<_WebFrame> {
  web.HTMLIFrameElement? _frame;
  late final JSFunction _listener = ((web.MessageEvent event) {
    if (!isMessageFrom(event, _frame)) return;
    final data = event.data;
    if (data == null || !data.isA<JSObject>()) return;
    final obj = data as JSObject;
    if (obj.getProperty<JSAny?>('type'.toJS)?.dartify() !=
        'iui-html-view-height') {
      return;
    }
    final h = clampHeight(obj.getProperty<JSAny?>('height'.toJS)?.dartify());
    if (h != null) widget.onHeight(h);
  }).toJS;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _listener);
  }

  @override
  void didUpdateWidget(_WebFrame old) {
    super.didUpdateWidget(old);
    if (old.document != widget.document) _frame?.srcdoc = widget.document.toJS;
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'iframe',
    onElementCreated: (element) {
      final frame = _frame = element as web.HTMLIFrameElement;
      frame
        ..setAttribute('sandbox', 'allow-scripts')
        ..referrerPolicy = 'no-referrer'
        ..srcdoc = widget.document.toJS;
      frame.style
        ..border = '0'
        ..width = '100%'
        ..height = '100%';
    },
  );
}
