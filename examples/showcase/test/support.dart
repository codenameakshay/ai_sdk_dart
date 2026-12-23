import 'dart:convert';
import 'dart:io';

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

/// The text of each recorded answer of [model], by its key.
Map<String, String> recordedTexts(TripModel model) {
  final answers = (jsonDecode(recordingText(model)) as Map)['answers'] as Map;
  return {
    for (final MapEntry(:key, :value) in answers.entries)
      key as String: [
        for (final frame in value as List)
          if ((frame as List)[1] case final String text) text,
      ].join(),
  };
}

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
  }) async {
    view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(view.reset);
    await pumpWidget(WeekenderApp(trips: trips, loadMapTiles: false));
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

  Future<void> ask(String question) async {
    await enterText(find.byType(TextField), question);
    await testTextInput.receiveAction(TextInputAction.send);
    await settle();
  }

  /// Removes the app, so that no timer outlives the test.
  Future<void> closeShowcase(Trips trips) async {
    await pumpWidget(const SizedBox());
    trips.dispose();
    await pump(const Duration(seconds: 1));
  }
}
