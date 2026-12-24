import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import 'support/pump.dart';

/// `b0` is over a limit, so the parser leaves it out.
final _overLimit = [
  for (var i = 0; i < 30; i++) 'b$i = b${i + 1} + b${i + 1}',
  'b30 = 1',
].join('\n');

const _buttons = r'Button("Send"), Button("Say", @ToAssistant("At " + $s))';

Future<Pumped> _pump(WidgetTester tester, String root) async {
  final pumped = await pumpProgram(
    tester,
    'root = $root\n\$s = "x"\n\$n = 1\n$_overLimit',
  );
  expect(pumped.session.errors.first.code, OpenUiErrorCode.tooManyNodes);
  return pumped;
}

/// What the buttons of [_buttons] send now: texts and form values.
Future<List<String>> _send(WidgetTester tester, Pumped pumped) async {
  pumped.events.clear();
  await tester.tap(find.text('Send'));
  await tester.tap(find.text('Say'));
  await tester.pump();
  return [
    for (final event in pumped.events)
      '${event.humanFriendlyMessage} ${event.formState}',
  ];
}

void main() {
  for (final control in ['Select', 'SegmentedControl', 'RadioGroup']) {
    for (final value in ['"v" + b0', 'b0 + 1']) {
      for (final inForm in [false, true]) {
        testWidgets('$control${inForm ? ' in a Form' : ''} does not store a '
            'choice with the value $value over a limit', (tester) async {
          final choices =
              '$control(\$s, [{value: $value, label: "Bad"}, "x"]), $_buttons';
          final pumped = await _pump(
            tester,
            inForm ? 'Form([$choices])' : 'Col([$choices])',
          );
          final before = await _send(tester, pumped);
          expect(before, hasLength(2));
          expect(before.last, startsWith('At x '));

          if (control == 'Select') {
            await tester.tap(find.byType(DropdownButton<int>));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('Bad').last);
          await tester.pumpAndSettle();
          expect(pumped.session.state[r'$s'], 'x');
          expect(await _send(tester, pumped), before);
        });
      }
    }
  }

  testWidgets('a Slider with a limit left out does not store a value', (
    tester,
  ) async {
    final pumped = await _pump(tester, r'Col([Slider($n, 0, b0 + 10)])');
    await tester.drag(find.byType(Slider), const Offset(300, 0));
    await tester.pump();
    expect(pumped.session.state[r'$n'], 1);
  });

  testWidgets('a field with a part of its name does not store a value', (
    tester,
  ) async {
    final pumped = await _pump(
      tester,
      'Col([Checkbox(false, "Pay " + b0), Input("", "Name " + b0)])',
    );
    await tester.tap(find.textContaining('Pay'));
    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.pump();
    expect(pumped.session.state.keys, [r'$s', r'$n']);
  });

  for (final (name, control) in [
    ('Input', 'Input("", "Name", "text", "Ada" + b0)'),
    ('TextArea', 'TextArea("", "Name", "Ada" + b0)'),
  ]) {
    testWidgets('$name takes no text that it does not store, and takes it when '
        'its props are complete', (tester) async {
      final pumped = await _pump(tester, 'Form([$control, Button("Send")])');
      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isFalse);
      final state = tester.state(field);

      pumped.session.update(
        'root = Form([${control.replaceAll(' + b0', '')}, Button("Send")])',
        streaming: false,
      );
      await tester.pump();
      await tester.pump();
      expect(tester.state(field), same(state));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      tester.testTextInput.enterText('Grace');
      await tester.tap(find.text('Send'));
      await tester.pump();
      expect('${pumped.events.single.formState}', contains('Grace'));
    });
  }

  testWidgets('a Pressable does not send a part of its text', (tester) async {
    const action = '{type: "continue_conversation"}';
    final pumped = await _pump(
      tester,
      'Col([Pressable([Text("Pay 5" + b0)], $action), '
      'Pressable([Text("Pay 7")], $action), '
      'Pressable([Text("Open" + b0)], @ToAssistant("Hello"))])',
    );
    for (final text in ['Pay 5', 'Pay 7', 'Open']) {
      await tester.tap(find.textContaining(text));
      await tester.pump();
    }
    expect(pumped.events.map((event) => event.humanFriendlyMessage), [
      'Pay 7',
      'Hello',
    ]);
  });

  testWidgets('a Timer with a part of its time does not start', (tester) async {
    final pumped = await _pump(tester, 'Col([Timer(b0 + 60, "Tea")])');
    await tester.tap(find.text('Start'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Pause'), findsNothing);
    expect(pumped.session.state.containsKey('Tea'), isFalse);
  });

  testWidgets('a part of an address does not open, and a whole one beside it '
      'does', (tester) async {
    final pumped = await _pump(
      tester,
      'Col([Link("Pay", "https://pay.test/?to=1" + b0), '
      'Text("[Order](https://order.test/?id=1" + b0 + ")"), '
      'Markdown("[Read](https://read.test/" + b0 + ")"), '
      'Text("[Help](https://help.test/)"), Link("Home", "https://home.test/")])',
    );
    for (final text in ['Pay', 'Order', 'Read']) {
      final box = tester.getRect(find.textContaining(text).first);
      await tester.tapAt(box.topLeft + Offset(8, box.height / 2));
    }
    await tester.pump();
    expect(pumped.opened, isEmpty);
    await tester.tapOnText(find.textRange.ofSubstring('Help'));
    await tester.tap(find.textContaining('Home'));
    expect(pumped.opened.map((uri) => uri.host), ['help.test', 'home.test']);
  });

  testWidgets('a YouTube video with a part of its id takes no space', (
    tester,
  ) async {
    await _pump(tester, 'Col([YouTube("dQw4w9WgXcQ" + b0)])');
    expect(tester.getSize(find.byType(OpenUiView)).height, 0);
  });

  testWidgets('an HtmlView with a part of its markup takes no space', (
    tester,
  ) async {
    await _pump(tester, 'Col([HtmlView("<p>hi</p>" + b0)])');
    expect(tester.getSize(find.byType(OpenUiView)).height, 0);
  });

  testWidgets('a photo with a part of its address or query does not fetch it', (
    tester,
  ) async {
    final loaded = <Uri>[];
    final searched = <String>[];
    final services = OpenUiServices(
      mapTiles: null,
      imageLoader: (uri) {
        loaded.add(uri);
        return null;
      },
      searchImages: (query) async {
        searched.add(query);
        return const [];
      },
    );
    await pumpProgram(
      tester,
      'root = Col([Image("https://photos.test/img" + b0, "Tower " + b0), '
      'SearchImage("Belem " + b0)])\n$_overLimit',
      services: services,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(loaded, isEmpty);
    expect(searched, isEmpty);

    await pumpProgram(
      tester,
      'root = Col([Image("https://photos.test/pic',
      streaming: true,
      services: services,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(loaded, isEmpty);

    await pumpProgram(
      tester,
      'root = Col([SearchImage("Belem Tow',
      streaming: true,
      services: services,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(searched, isEmpty);
  });

  testWidgets('a Map skips markers whose coordinates hit a limit', (
    tester,
  ) async {
    final routed = <List<LatLng>>[];
    await pumpProgram(
      tester,
      r'root = Col([Map([MapMarker("BadLat", b0 + 10, 20), '
      r'MapMarker("BadLng", 10, b0 + 20), MapMarker("Safe", 11, 21)], '
      'true)])\n$_overLimit',
      services: OpenUiServices(
        mapTiles: null,
        streetRoute: (stops) async {
          routed.add(stops);
          return null;
        },
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('BadLat'), findsNothing);
    expect(find.textContaining('BadLng'), findsNothing);
    expect(find.text('Safe'), findsOneWidget);
    expect(routed, isEmpty);
  });

  testWidgets('a control with a variable over a limit takes a new value', (
    tester,
  ) async {
    final pumped = await _pump(
      tester,
      r'Col([SegmentedControl($o, ["a", "b"]), Input($t, "Name"), '
      r'Checkbox($c, "Yes")])'
      '\n\$o = b0\n\$t = "Hi " + b0\n\$c = b0 > 1',
    );
    await tester.tap(find.text('b'));
    await tester.enterText(find.byType(TextField), 'Ada');
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(pumped.session.state, containsPair(r'$o', 'b'));
    expect(pumped.session.state, containsPair(r'$t', 'Ada'));
    expect(pumped.session.state, containsPair(r'$c', true));
  });
}
