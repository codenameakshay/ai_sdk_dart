// ignore_for_file: depend_on_referenced_packages, implementation_imports
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_intelligent_ui_web/src/html_document.dart';
import 'package:open_intelligent_ui_web/src/html_host.dart';
import 'package:open_intelligent_ui_web/src/html_host_web.dart'
    show isMessageFrom;
import 'package:web/web.dart' as web;

/// The next [count] messages this window receives while [act] runs.
Future<List<web.MessageEvent>> _messages(int count, void Function() act) async {
  final events = <web.MessageEvent>[];
  final done = Completer<void>();
  final listener = ((web.MessageEvent event) {
    if (!event.data.isA<JSString>()) return;
    if (!(event.data! as JSString).toDart.startsWith('test:')) return;
    events.add(event);
    if (events.length == count) done.complete();
  }).toJS;
  web.window.addEventListener('message', listener);
  addTearDown(() => web.window.removeEventListener('message', listener));
  act();
  await done.future.timeout(const Duration(seconds: 10));
  return events;
}

/// A page with an opaque origin, as HtmlView's is, that posts `test:[name]`.
web.HTMLIFrameElement _frame(String name) {
  final frame = web.HTMLIFrameElement()
    ..setAttribute('sandbox', 'allow-scripts')
    ..srcdoc = '<script>parent.postMessage("test:$name","*")</script>'.toJS;
  addTearDown(() => frame.remove());
  return frame;
}

void main() {
  // Dart numbers differ between dart2js and WebAssembly; the frame does not.
  test('a page on the web reports its height to the parent window', () {
    expect(heightReport, HeightReport.parent);
  });

  test('accepts a message from the sandboxed page of its own frame', () async {
    final own = _frame('own');
    final [event] = await _messages(1, () => web.document.body!.append(own));
    expect(isMessageFrom(event, own), isTrue);
  });

  test('ignores a message from another sandboxed frame', () async {
    final own = _frame('own');
    final other = _frame('other');
    final events = await _messages(2, () {
      web.document.body!.append(own);
      web.document.body!.append(other);
    });
    final fromOther = events.singleWhere(
      (e) => (e.data! as JSString).toDart == 'test:other',
    );
    expect(isMessageFrom(fromOther, own), isFalse);
    expect(isMessageFrom(fromOther, other), isTrue);
  });

  test('ignores a message from the app window or from no window', () async {
    final own = web.HTMLIFrameElement();
    addTearDown(() => own.remove());
    web.document.body!.append(own);
    final [fromApp] = await _messages(
      1,
      () => web.window.postMessage('test:app'.toJS, '*'.toJS),
    );
    expect(isMessageFrom(fromApp, own), isFalse);

    final noSource = web.MessageEvent('message');
    expect(isMessageFrom(noSource, own), isFalse);
    // A detached frame has no window either; two nulls are not a match.
    expect(isMessageFrom(noSource, web.HTMLIFrameElement()), isFalse);
    expect(isMessageFrom(noSource, null), isFalse);
  });

  test('another video id gets a new frame, the same id keeps it', () {
    Widget player(String id, {String title = 'Clip'}) =>
        youTubeHost(id: id, title: title);
    expect(Widget.canUpdate(player('a'), player('b')), isFalse);
    expect(Widget.canUpdate(player('a'), player('a', title: 'New')), isTrue);
  });
}
