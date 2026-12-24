import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart' show ChatStatus;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:showcase/demo.dart';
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
        expect(find.text(recordedTitle(model, 'plan')), findsWidgets);

        await tester.choose('Food');
        await tester.tapText(updatePrompt);
        final updated = recordedTitle(model, 'update/relaxed-food');
        expect(find.text(updated), findsWidgets);

        await tester.tapText(costPrompt);
        final cost = recordedTitle(model, 'cost/relaxed-food');
        expect(find.text(cost), findsWidgets);

        await tester.tapText(calendarPrompt);
        expect(
          find.textContaining(RegExp(r'^Add \d+ events to the sample')),
          findsOneWidget,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).enabled,
          isFalse,
        );

        await tester.tapText('Approve');
        expect(
          find.textContaining(RegExp(r'^\d+ events added')),
          findsOneWidget,
        );
        final ready = recordedTitle(model, 'calendar/relaxed-food/approved');
        expect(find.text(ready), findsWidgets);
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
    await tester.choose('Food');
    await tester.tapText(updatePrompt);
    final updated = recordedTitle(TripModel.claude, 'update/relaxed-food');
    expect(find.text(updated), findsWidgets);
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
    expect(find.text(recordedTitle(TripModel.claude, 'plan')), findsWidgets);
    await tester.closeShowcase(trips);
  });

  testWidgets('a question that never got a good answer says so, and the plan '
      'before it still counts', (tester) async {
    final trips = changedTrips((recording) {
      (recording['answers'] as Map).remove('update/relaxed-views');
      recording['unanswered'] = {
        'update/relaxed-views': ['bad', 'bad', 'bad', 'bad'],
      };
    });
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(updatePrompt);
    expect(find.textContaining('was asked 4 times'), findsOneWidget);

    await tester.tapText(costPrompt);
    final cost = recordedTitle(TripModel.claude, 'cost/first');
    expect(find.text(cost), findsWidgets);
    await tester.closeShowcase(trips);
  });

  testWidgets('offers only questions that have a recorded answer', (
    tester,
  ) async {
    final trips = changedTrips((recording) {
      for (final key in ['cost/first', 'calendar/first']) {
        (recording['answers'] as Map).remove(key);
        (recording['unanswered'] as Map)[key] = ['bad', 'bad', 'bad'];
      }
    });
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(costPrompt);
    expect(find.textContaining('was asked 3 times'), findsOneWidget);
    expect(
      [
        for (final button in tester.widgetList<QuestionButton>(
          find.byType(QuestionButton),
        ))
          button.question,
      ],
      [planPrompt],
    );
    await tester.closeShowcase(trips);
  });

  testWidgets('dragging a slider changes the total without a new answer, and '
      'the trip remembers it', (tester) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(costPrompt);
    // The first of the two sliders is for the travellers, on both sides of a
    // row or below each other.
    final travellers = find.byType(Slider).first;
    await tester.ensureVisible(travellers);
    await tester.settle();
    final track = tester.getRect(travellers);
    await tester.tapAt(track.centerRight - const Offset(6, 0));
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

  testWidgets('a slider on an older page works while the next answer arrives, '
      'and the trip remembers it', (tester) async {
    final trips = recordedTrips(speed: 5);
    await tester.pumpShowcase(trips);
    Future<void> finish() async {
      for (var i = 0; i < 40 && trips.chat.isLoading; i++) {
        await tester.settle();
      }
    }

    for (final question in [planPrompt, costPrompt]) {
      unawaited(trips.chat.sendText(question));
      await finish();
    }
    unawaited(trips.chat.sendText(calendarPrompt));
    await tester.pump(const Duration(milliseconds: 40));
    expect(trips.chat.isLoading, isTrue);
    final travellers = find.byType(Slider).first;
    await tester.ensureVisible(travellers);
    await tester.pump(const Duration(milliseconds: 10));
    final track = tester.getRect(travellers);
    await tester.tapAt(track.centerRight - const Offset(6, 0));
    await tester.pump(const Duration(milliseconds: 10));
    expect(trips.chat.isLoading, isTrue);
    expect(find.textContaining('for 6 travellers'), findsOneWidget);

    await finish();
    expect(trips.chat.status, ChatStatus.awaitingApproval);
    expect(find.textContaining('for 6 travellers'), findsOneWidget);
    await tester.settle();
    final trip = trips.saved.single;
    trips.startNew();
    await tester.settle();
    trips.open(trip);
    await tester.settle();
    expect(find.textContaining('for 6 travellers'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a stopped calendar question can be asked again', (tester) async {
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
    await tester.tapText('Ask again');
    expect(find.text('Approve'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a calendar question cannot be answered without the server of '
      'its trip', (tester) async {
    final trips = await _tripWithCall(tester, isRecorded: false, [
      _approval(ApprovalStatus.pending),
    ], ConversationMessageStatus.pendingApproval);
    for (final answer in ['Deny', 'Approve']) {
      final button = find.ancestor(
        of: find.text(answer),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
      expect(tester.widget<ButtonStyleButton>(button).enabled, isFalse);
    }
    await tester.closeShowcase(trips);
  });

  testWidgets('a calendar call that failed says why', (tester) async {
    final trips = await _tripWithCall(tester, [
      _approval(ApprovalStatus.approved),
      ToolResultPart(
        id: 'result',
        callId: 'call',
        output: 'The approval came too late.',
        isError: true,
        outputKind: 'error_text',
      ),
    ], ConversationMessageStatus.complete);
    expect(find.text('The events were not added'), findsOneWidget);
    expect(find.text('The approval came too late.'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('sliders and solid buttons have the green of the app', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.tapText(costPrompt);
    final slider = tester.element(find.byType(Slider).first);
    final green = Theme.of(slider).colorScheme.primary;
    expect(SliderTheme.of(slider).thumbColor, green);
    final button = find.ancestor(
      of: find.text(updatePrompt),
      matching: find.byType(AnimatedContainer),
    );
    final box = tester.widget<AnimatedContainer>(button.first).decoration;
    expect((box! as BoxDecoration).color, green);
    await tester.closeShowcase(trips);
  });

  testWidgets('a button with a tooltip has no second name', (tester) async {
    final semantics = tester.ensureSemantics();
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    final button = tester.getSemantics(find.byTooltip('New trip'));
    expect(button.tooltip, 'New trip');
    expect(button.label, isEmpty);
    await tester.closeShowcase(trips);
    semantics.dispose();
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
    expect(find.textContaining(RegExp(r'^\d+ events added')), findsOneWidget);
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

  testWidgets('a refusal shows what the server says', (tester) async {
    final trips = Trips(
      storage: MemoryTripStorage(),
      recordings: recordings,
      server: (url: Uri.parse('http://127.0.0.1:1/chat'), token: 'secret'),
      httpClient: MockClient(
        (_) async => http.Response(
          '{"error": "The server has no key for this model."}',
          400,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    expect(find.text('The server has no key for this model.'), findsOneWidget);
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

  testWidgets('a phone on its side keeps the question field above the '
      'keyboard', (tester) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(800, 360));
    await tester.tapText(planPrompt);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.settle();
    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byType(TextField));
    expect(field.top, greaterThanOrEqualTo(0));
    expect(field.bottom, lessThanOrEqualTo(110));

    // Without the keyboard the app bar and the questions are back.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.settle();
    expect(find.byTooltip('New trip'), findsOneWidget);
    expect(find.text(costPrompt), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('the whole demo fits at 200% text on a small phone', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(320, 568));
    await tester.tapText(planPrompt);
    await tester.tapText(costPrompt);
    await tester.tapText(calendarPrompt);
    await tester.tapText('Approve');
    expect(tester.takeException(), isNull);
    await tester.closeShowcase(trips);
  });

  testWidgets('says when an answer came and how many tries it took', (
    tester,
  ) async {
    final trips = changedTrips((recording) {
      ((recording['answers'] as Map)['plan'] as Map)
        ..['recordedOn'] = '2026-12-24'
        ..['refused'] = ['bad'];
    });
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    expect(find.textContaining('on Dec 24, 2026, second try'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('counts more than twenty tries', (tester) async {
    final trips = changedTrips((recording) {
      final plan = (recording['answers'] as Map)['plan'] as Map;
      plan['refused'] = List.filled(20, 'bad');
    });
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    expect(find.textContaining(', 21st try'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('dark mode is still on after a restart', (tester) async {
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(TextField))).brightness;
    final storage = MemoryTripStorage();
    final before = recordedTrips(storage: storage);
    await tester.pumpShowcase(before, size: const Size(1280, 800));
    expect(brightness(), Brightness.light);
    await tester.tapText('Dark mode');
    expect(brightness(), Brightness.dark);
    await tester.closeShowcase(before);

    final after = recordedTrips(storage: storage);
    await after.loadSaved();
    await tester.pumpShowcase(after, size: const Size(1280, 800));
    expect(brightness(), Brightness.dark);
    await tester.closeShowcase(after);
  });

  testWidgets('saves the last change when the app is hidden', (tester) async {
    final storage = MemoryTripStorage();
    final trips = recordedTrips(storage: storage);
    await tester.pumpShowcase(trips);
    unawaited(trips.chat.sendText(planPrompt));
    // The timer that saves has not run out yet.
    for (var i = 0; i < 20 && trips.chat.status != ChatStatus.ready; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(trips.chat.status, ChatStatus.ready);
    expect(storage.texts, isEmpty);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(storage.texts, hasLength(1));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.closeShowcase(trips);
  });

  testWidgets('closing the app during an answer keeps the question', (
    tester,
  ) async {
    final storage = MemoryTripStorage();
    final trips = recordedTrips(storage: storage, speed: 5);
    await tester.pumpShowcase(trips);
    unawaited(trips.chat.sendText(planPrompt));
    for (var i = 0; i < 500 && trips.chat.status != ChatStatus.streaming; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(trips.chat.status, ChatStatus.streaming);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    // Saving does not stop the answer: the app is also hidden without closing.
    expect(trips.chat.status, ChatStatus.streaming);

    final after = recordedTrips(storage: storage);
    await after.loadSaved();
    expect(after.chat.chatMessages, isNotEmpty);
    expect(storage.texts.values.single, isNot(contains('"streaming"')));
    unawaited(after.askAgain());
    await tester.settle();
    expect(after.chat.status, ChatStatus.ready);
    expect(after.chat.chatMessages, hasLength(2));
    after.dispose();
    await tester.closeShowcase(trips);
  });

  testWidgets('closing the app waits for a change that is being saved', (
    tester,
  ) async {
    final storage = _SlowThemeStorage();
    final trips = recordedTrips(storage: storage);
    await tester.pumpShowcase(trips);
    unawaited(trips.useDarkMode(true));
    AppExitResponse? answer;
    unawaited(
      tester.binding.handleRequestAppExit().then((value) => answer = value),
    );
    await tester.pump(const Duration(milliseconds: 10));
    expect(answer, isNull);
    await tester.pump(const Duration(milliseconds: 10));
    expect(answer, AppExitResponse.exit);
    expect(storage.theme, 'dark');
    await tester.closeShowcase(trips);
  });

  testWidgets('says that saving does not work', (tester) async {
    final trips = recordedTrips(storage: _FullStorage());
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.settle();
    expect(find.textContaining('Saving does not work'), findsOneWidget);
    expect(find.text(recordedTitle(TripModel.claude, 'plan')), findsWidgets);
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
    // There is no plan yet that could cost anything.
    expect(find.text(costPrompt), findsNothing);
    expect(find.text(calendarPrompt), findsNothing);
    await tester.closeShowcase(trips);
  });

  testWidgets('a stopped update leaves the questions about the plan before', (
    tester,
  ) async {
    final trips = recordedTrips(speed: 20);
    await tester.pumpShowcase(trips);
    await tester.tapText(planPrompt);
    await tester.settle();
    await tester.tapText(costPrompt);
    await tester.settle();
    await tester.choose('Food');
    await tester.ensureVisible(find.text(updatePrompt));
    await tester.tap(find.text(updatePrompt));
    ConversationMessage last() =>
        trips.chat.conversationController.conversation.messages.last;
    while (last().role == ConversationRole.user || answerText(last()).isEmpty) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 10));
    }
    unawaited(trips.chat.stop());
    await tester.settle();
    expect(find.text('You stopped this answer.'), findsOneWidget);
    // The plan before has its costs already.
    expect(find.widgetWithText(QuestionButton, costPrompt), findsNothing);
    expect(find.widgetWithText(QuestionButton, calendarPrompt), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('a screen reader hears once that a page is complete', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    final added = tester.countAnnouncements('9 events added');
    final heard = tester.countAnnouncements('The page is complete.');
    await tester.tapText(planPrompt);
    expect(heard(), 1);

    // Not again when the page comes back from behind a sheet.
    await tester.pump(const Duration(seconds: 2));
    await tester.peekAtProgram();
    expect(heard(), 1);

    // Nor when the trip is opened later.
    final trip = trips.current;
    trips.startNew();
    await tester.settle();
    trips.open(trip);
    await tester.settle();
    expect(find.textContaining('Recorded from'), findsOneWidget);
    expect(heard(), 1);

    await tester.tapText(costPrompt);
    expect(heard(), 2);

    // A calendar question is not a page yet.
    await tester.tapText(calendarPrompt);
    expect(heard(), 2);
    await tester.tapText('Approve');
    expect(heard(), 3);
    expect(added(), 1);

    // The card of the calendar is silent too when the page comes back.
    await tester.pump(const Duration(seconds: 2));
    await tester.peekAtProgram();
    trips.startNew();
    await tester.settle();
    trips.open(trip);
    await tester.settle();
    expect(find.text('9 events added'), findsOneWidget);
    expect(added(), 1);
    expect(heard(), 3);
    await tester.closeShowcase(trips);
    semantics.dispose();
  });

  testWidgets('titles have a level, or Android and iOS see no heading', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, size: const Size(1440, 900));
    int level(Finder title) => tester.getSemantics(title).headingLevel;
    expect(level(find.text('Weekender')), 2);
    expect(level(find.textContaining('Ask for a weekend')), 2);
    // The title of the bar.
    expect(level(find.textContaining('recorded answers')), 1);
    await tester.tap(find.byTooltip('What the model wrote'));
    await tester.settle();
    expect(level(find.text('What the model wrote')), 2);
    await tester.closeShowcase(trips);
    semantics.dispose();
  });

  testWidgets(
    'Escape stops an answer after the window became wide with an open '
    'drawer',
    (tester) async {
      final trips = recordedTrips(speed: 1);
      await tester.pumpShowcase(trips, size: const Size(900, 800));
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.settle();
      tester.view.physicalSize = const Size(1300, 800);
      await tester.settle();
      await tester.tap(find.text(planPrompt));
      await tester.settle();
      expect(trips.chat.isLoading, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.settle();
      expect(find.text('You stopped this answer.'), findsOneWidget);
      await tester.closeShowcase(trips);
    },
  );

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

  testWidgets('the offer to undo leaves the question field after a while', (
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
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.settle();
    expect(find.text('Undo'), findsNothing);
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

ApprovalPart _approval(ApprovalStatus status) =>
    ApprovalPart(id: 'approval', callId: 'call', status: status);

/// Shows a saved trip whose last answer has a calendar call, then [parts].
Future<Trips> _tripWithCall(
  WidgetTester tester,
  List<ConversationPart> parts,
  ConversationMessageStatus status, {
  bool isRecorded = true,
}) async {
  final trip = Trip(
    id: 'trip',
    model: TripModel.claude,
    isRecorded: isRecorded,
    updatedAt: DateTime(2026),
    conversation: Conversation(
      id: 'trip',
      messages: [
        ConversationMessage(
          id: 'question',
          role: ConversationRole.user,
          parts: [TextPart(id: 'text', text: calendarPrompt)],
        ),
        ConversationMessage(
          id: 'answer',
          role: ConversationRole.assistant,
          status: status,
          parts: [
            ToolCallPart(
              id: 'tool',
              callId: 'call',
              name: 'add_to_calendar',
              arguments: const {'events': <Object>[]},
            ),
            ...parts,
          ],
        ),
      ],
    ),
  );
  final storage = MemoryTripStorage();
  await storage.write(trip.id, jsonEncode(trip.toJson()));
  final trips = recordedTrips(storage: storage);
  await trips.loadSaved();
  await tester.pumpShowcase(trips);
  return trips;
}

class _FullStorage extends MemoryTripStorage {
  @override
  Future<void> write(String id, String text) async =>
      throw const FileSystemException('disk full');
}

/// Storage that takes a moment to write the theme.
class _SlowThemeStorage extends MemoryTripStorage {
  @override
  Future<void> writeTheme(String theme) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await super.writeTheme(theme);
  }
}
