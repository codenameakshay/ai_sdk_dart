import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/theme.dart';
import 'package:showcase/transcript.dart';
import 'package:showcase/trip_store.dart';
import 'package:showcase/trips.dart';

import 'support.dart';

void main() {
  for (final model in TripModel.values) {
    for (final (window, size) in [
      ('phone', const Size(390, 844)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('the whole demo plays with ${model.label} on a $window', (
        tester,
      ) async {
        final trips = recordedTrips()..useModel(model);
        await tester.pumpShowcase(trips, size: size);

        await tester.tapText(planPrompt);
        expect(find.text('A relaxed weekend of views in Porto'), findsWidgets);
        expect(find.bySemanticsLabel('Dom Luís I Bridge'), findsWidgets);

        await tester.tapText('Full');
        await tester.tapText('Food');
        await tester.tapText(updatePrompt);
        expect(find.text('A full weekend of food in Porto'), findsWidgets);

        await tester.tapText(costPrompt);
        expect(find.text('What the weekend costs'), findsOneWidget);
        final total = find.textContaining(RegExp(r'^for 2 travellers'));
        expect(total, findsOneWidget);

        await tester.tapText(calendarPrompt);
        expect(
          find.text('Add 10 events to the sample calendar?'),
          findsOneWidget,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).enabled,
          isFalse,
        );

        await tester.tapText('Approve');
        expect(find.text('10 events added'), findsOneWidget);
        expect(find.text('Before you go'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.closeShowcase(trips);
      });
    }
  }

  testWidgets('a denied question adds nothing and offers the form', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(calendarPrompt);
    await tester.tapText('Deny');
    expect(find.text('Nothing was added'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);

    // The form below it still leads somewhere.
    await tester.tapText('Food');
    await tester.tapText(updatePrompt);
    expect(find.text('A relaxed weekend of food in Porto'), findsWidgets);
    await tester.closeShowcase(trips);
  });

  testWidgets('a question without a recording says so and offers others', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.ask('Tell me a joke');
    expect(find.textContaining('There is no recorded answer'), findsOneWidget);

    await tester.tapText(planPrompt);
    expect(find.textContaining('There is no recorded answer'), findsNothing);
    expect(find.text('A relaxed weekend of views in Porto'), findsWidgets);
    await tester.closeShowcase(trips);
  });

  testWidgets('dragging a slider changes the total without a new answer, and '
      'the trip remembers it', (tester) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(costPrompt);
    final label = find.text('Travellers');
    await tester.ensureVisible(label);
    await tester.settle();
    // The right end of the track, below its label.
    await tester.tapAt(Offset(340, tester.getBottomLeft(label).dy + 16));
    await tester.settle();
    expect(find.textContaining('for 6 travellers'), findsOneWidget);
    expect(trips.chat.chatMessages, hasLength(4));

    await tester.settle();
    final trip = trips.saved.single;
    trips.startNew();
    await tester.settle();
    trips.open(trip);
    await tester.settle();
    expect(find.textContaining('for 6 travellers'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a form on an older page waits for the calendar question', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(calendarPrompt);
    await tester.tapText(updatePrompt);
    expect(trips.chat.chatMessages, hasLength(4));
    await tester.tapText('Approve');
    expect(find.text('6 events added'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('stopping after Approve does not leave the card waiting', (
    tester,
  ) async {
    final trips = recordedTrips(speed: 20);
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(calendarPrompt);
    trips.chat.addToolApprovalResponse(
      approvalId: trips.chat.pendingApprovalRequests.single.approvalId,
      approved: true,
    );
    await tester.pump(const Duration(milliseconds: 5));
    expect(trips.chat.isLoading, isTrue);
    await trips.chat.stop();
    await tester.settle();
    expect(find.text('Adding the events'), findsNothing);
    await tester.closeShowcase(trips);
  });

  testWidgets('a stopped calendar question says so, also while the next answer '
      'arrives', (tester) async {
    final trips = recordedTrips(speed: 5);
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    unawaited(trips.chat.sendText(calendarPrompt));
    final preparing = find.text('Preparing the events');
    for (var i = 0; i < 30 && preparing.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(preparing, findsOneWidget);
    unawaited(trips.chat.stop());
    await tester.settle();
    expect(find.text('The answer did not finish'), findsOneWidget);

    unawaited(trips.chat.sendText(costPrompt));
    await tester.pump();
    expect(trips.chat.isLoading, isTrue);
    expect(find.text('The answer did not finish'), findsOneWidget);
    await tester.settle();
    await tester.closeShowcase(trips);
  });

  testWidgets('a page keeps its state when the next question arrives', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    final page = tester.state(find.byType(OpenUiAnswerView));
    await tester.tapText(costPrompt);
    expect(tester.state(find.byType(OpenUiAnswerView).first), same(page));
    await tester.closeShowcase(trips);
  });

  testWidgets('a reopened question without an answer was not stopped', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.ask('Tell me a joke');
    trips.startNew();
    trips.open(trips.saved.single);
    await tester.settle();
    expect(find.text('This question has no answer.'), findsOneWidget);
    expect(find.text('Ask again'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a server without the key of the model is not called missing', (
    tester,
  ) async {
    final trips = Trips(
      storage: MemoryTripStorage(),
      recordings: recordings,
      server: (url: Uri.parse('http://127.0.0.1:1/chat'), token: 'secret'),
      httpClient: MockClient((_) async => http.Response('{}', 400)),
    );
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    expect(find.textContaining('The server refused'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a typed question gets the same follow-ups as a tapped one', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.ask('plan a weekend in porto');
    expect(find.text(costPrompt), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('the drawer fits at 200% text on a small phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(320, 568));
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.settle();
    expect(tester.takeException(), isNull);
    await tester.closeShowcase(trips);
  });

  testWidgets('Escape stops an answer, and it can be asked for again', (
    tester,
  ) async {
    final trips = recordedTrips(speed: 1);
    await tester.pumpShowcase(trips);
    await tester.tap(find.text(planPrompt));
    await tester.settle();
    expect(find.byTooltip('Stop the answer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.settle();
    expect(find.text('You stopped this answer.'), findsOneWidget);
    expect(find.text('Ask again'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('map tiles wait until the map has come to rest', (tester) async {
    final trips = recordedTrips();
    // The test's HTTP client refuses every request, so nothing is loaded.
    const tiles = MapTiles(
      light: 'https://tiles.test/{z}/{x}/{y}.png',
      dark: 'https://tiles.test/{z}/{x}/{y}.png',
      attribution: 'Test',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: OpenUiScope(
          services: const OpenUiServices(mapTiles: tiles),
          child: Scaffold(body: Transcript(trips: trips)),
        ),
      ),
    );
    MapTiles? seen() => OpenUiScope.servicesOf(
      tester.element(find.text('A relaxed weekend of views in Porto')),
    ).mapTiles;

    await tester.tapText(planPrompt);
    expect(seen(), isNull);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(seen(), tiles);
    await tester.closeShowcase(trips);
  });

  testWidgets('the panel shows the program of the answer', (tester) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(1440, 900));
    await tester.tapText(planPrompt);
    await tester.tap(find.byTooltip('What the model wrote'));
    await tester.settle();
    expect(find.textContaining('root = Col(['), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a trip deleted in the drawer can be brought back', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.settle();
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.settle();
    await tester.tap(find.byTooltip(RegExp('^Delete ')));
    await tester.settle();
    await tester.tap(find.text('Undo'));
    await tester.settle();
    expect(trips.saved, hasLength(1));
    await tester.closeShowcase(trips);
  });

  testWidgets('a trip can be deleted and brought back', (tester) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(1440, 900));
    await tester.tapText(planPrompt);
    await tester.settle();
    await tester.tap(find.byTooltip(RegExp('^Delete ')));
    await tester.settle();
    expect(trips.saved, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.settle();
    expect(trips.saved, hasLength(1));
    await tester.closeShowcase(trips);
  });
}
