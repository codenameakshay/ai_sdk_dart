import 'dart:convert';

import 'trip_storage_io.dart'
    if (dart.library.js_interop) 'trip_storage_web.dart';

/// Keeps one text for each saved trip, and the theme that the user chose.
abstract interface class TripStorage {
  /// The storage of this platform.
  factory TripStorage.open() => openTripStorage();

  Future<List<String>> readAll();
  Future<void> write(String id, String text);
  Future<void> delete(String id);

  /// The text of the last [writeTheme], or null.
  Future<String?> readTheme();
  Future<void> writeTheme(String theme);
}

/// Storage that ends with the app, for tests.
class MemoryTripStorage implements TripStorage {
  final texts = <String, String>{};
  String? theme;

  @override
  Future<List<String>> readAll() async => [...texts.values];
  @override
  Future<void> write(String id, String text) async => texts[id] = text;
  @override
  Future<void> delete(String id) async => texts.remove(id);
  @override
  Future<String?> readTheme() async => theme;
  @override
  Future<void> writeTheme(String theme) async => this.theme = theme;
}

/// The JSON object in [text], or null when it is damaged.
Map<String, dynamic>? tripJson(String text) {
  try {
    return jsonDecode(text) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
