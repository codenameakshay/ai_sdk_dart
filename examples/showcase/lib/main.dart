import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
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
  // On the web, Flutter waits for a hidden button to be pressed before it tells
  // a screen reader anything.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Figtree',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Noto Sans',
      'Noto Sans Math',
      'Noto Color Emoji',
    ], await rootBundle.loadString('assets/fonts/OFL-Noto.txt'));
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
