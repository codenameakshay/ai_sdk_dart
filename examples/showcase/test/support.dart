import 'dart:convert';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:showcase/app.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/replay_client.dart';
import 'package:showcase/trip_store.dart';
import 'package:showcase/trips.dart';

/// The app's folder: tests also run from the root of the repository.
final appFolder = Directory('assets/recordings').existsSync()
    ? '.'
    : 'examples/showcase';

String recordingText(TripModel model) =>
    File('$appFolder/assets/recordings/${model.name}.json').readAsStringSync();

final recordings = {
  for (final model in TripModel.values)
    model: Recording.fromJson(recordingText(model)),
};

/// Trips that play Claude's recording after [change] has changed its JSON.
Trips changedTrips(void Function(Map<String, dynamic> recording) change) {
  final recording =
      jsonDecode(recordingText(TripModel.claude)) as Map<String, dynamic>;
  change(recording);
  return Trips(
    storage: MemoryTripStorage(),
    recordings: {
      ...recordings,
      TripModel.claude: Recording.fromJson(jsonEncode(recording)),
    },
    replaySpeed: double.infinity,
  );
}

/// The program that [model] wrote for [key].
String recordedText(TripModel model, String key) => [
  for (final event in recordings[model]!.eventsOf(key)!)
    if ((event as List)[1] case final String text) text,
].join();

/// The first title on the page that answers [key]. The models choose their own
/// words, so the tests read them from the recording.
String recordedTitle(TripModel model, String key) =>
    RegExp(r'Title\("([^"]+)"').firstMatch(recordedText(model, key))![1]!;

/// Trips that play the recording without waiting.
Trips recordedTrips({TripStorage? storage, double speed = double.infinity}) =>
    Trips(
      storage: storage ?? MemoryTripStorage(),
      recordings: recordings,
      replaySpeed: speed,
    );

extension ShowcaseTester on WidgetTester {
  /// Shows the app in a window of [size], without map tiles.
  Future<void> pumpShowcase(
    Trips trips, {
    Size size = const Size(390, 844),
    AssetBundle? assets,
  }) async {
    view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(view.reset);
    final app = WeekenderApp(trips: trips, loadMapTiles: false);
    await pumpWidget(
      assets == null ? app : DefaultAssetBundle(bundle: assets, child: app),
    );
    await settle();
  }

  /// Lets answers arrive and animations end. Some futures of the SDK complete
  /// outside the test's clock, so real time has to pass as well.
  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await runAsync(() => Future<void>.delayed(Duration.zero));
      await pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> tapText(String text) async {
    await ensureVisible(find.text(text).last);
    await pump();
    await tap(find.text(text).last);
    await settle();
  }

  /// Picks [option] in a form of a page: a pill, a segment or a list to open.
  Future<void> choose(String option) async {
    if (find.text(option).evaluate().isEmpty) {
      final list = find.byWidgetPredicate((widget) => widget is DropdownButton);
      await ensureVisible(list.last);
      await tap(list.last);
      await settle();
    }
    await tapText(option);
  }

  Future<void> ask(String question) async {
    await enterText(find.byType(TextField), question);
    await testTextInput.receiveAction(TextInputAction.send);
    await settle();
  }

  /// How often a screen reader says something that begins with [text], from now
  /// on. Like Android, it reads a live region that is new or has a new label,
  /// and only when that is on the screen.
  int Function() countAnnouncements(String text) {
    final owner = binding.renderViews.single.owner!.semanticsOwner!;
    var count = 0;
    var known = <int, String>{};
    owner.addListener(() {
      final labels = <int, String>{};
      bool visit(SemanticsNode node) {
        final SemanticsData(:label, :flagsCollection) = node.getSemanticsData();
        if (flagsCollection.isLiveRegion && !flagsCollection.isHidden) {
          labels[node.id] = label;
          final isRead = label != known[node.id];
          if (isRead && label.startsWith(text)) count++;
        }
        node.visitChildren(visit);
        return true;
      }

      visit(owner.rootSemanticsNode!);
      known = labels;
    });
    return () => count;
  }

  /// Opens the program of the page on a phone, and closes it again.
  Future<void> peekAtProgram() async {
    await tap(find.byTooltip('What the model wrote'));
    await settle();
    expect(find.text('What the model wrote'), findsOneWidget);
    await tapAt(const Offset(200, 20));
    await settle();
    expect(find.text('What the model wrote'), findsNothing);
  }

  /// Removes the app, so that no timer outlives the test.
  Future<void> closeShowcase(Trips trips) async {
    await pumpWidget(const SizedBox());
    trips.dispose();
    await pump(const Duration(seconds: 1));
  }
}
