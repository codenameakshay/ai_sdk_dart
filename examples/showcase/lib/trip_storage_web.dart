import 'package:web/web.dart';

import 'trip_store.dart';

TripStorage openTripStorage() => LocalStorageTripStorage();

/// Saves trips in the browser, under a prefix of their own: a static host can
/// serve several apps from one origin.
class LocalStorageTripStorage implements TripStorage {
  static const _prefix = 'weekender.trip.';
  static const _theme = 'weekender.theme';

  @override
  Future<List<String>> readAll() async => [
    for (var i = 0; i < window.localStorage.length; i++)
      if (window.localStorage.key(i) case final key?
          when key.startsWith(_prefix))
        ?window.localStorage.getItem(key),
  ];

  @override
  Future<void> write(String id, String text) async =>
      window.localStorage.setItem('$_prefix$id', text);

  @override
  Future<void> delete(String id) async =>
      window.localStorage.removeItem('$_prefix$id');

  @override
  Future<String?> readTheme() async => window.localStorage.getItem(_theme);

  @override
  Future<void> writeTheme(String theme) async =>
      window.localStorage.setItem(_theme, theme);
}
