import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'replay_client.dart';
import 'trip_store.dart';
import 'trips.dart';

const _serverUrl = String.fromEnvironment('SERVER_URL');
const _serverToken = String.fromEnvironment('SERVER_TOKEN');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Figtree',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final trips = Trips(
    storage: await TripStorage.open(),
    recordings: await Recording.load(rootBundle),
    server: _serverUrl.isEmpty
        ? null
        : (url: Uri.parse(_serverUrl), token: _serverToken),
  );
  await trips.loadSaved();
  runApp(WeekenderApp(trips: trips));
}
