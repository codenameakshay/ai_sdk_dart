import 'dart:convert';

import 'trip_storage_io.dart'
    if (dart.library.js_interop) 'trip_storage_web.dart';

/// Keeps one text for each saved trip.
abstract interface class TripStorage {
  /// The storage of this platform.
  static Future<TripStorage> open() => openTripStorage();

  /// Whether the trips are still there when the app starts again.
  bool get keepsTrips;

  Future<List<String>> readAll();
  Future<void> write(String id, String text);
  Future<void> delete(String id);
}

/// Storage that ends with the app.
class MemoryTripStorage implements TripStorage {
  final texts = <String, String>{};

  @override
  bool get keepsTrips => false;

  @override
  Future<List<String>> readAll() async => [...texts.values];
  @override
  Future<void> write(String id, String text) async => texts[id] = text;
  @override
  Future<void> delete(String id) async => texts.remove(id);
}

/// The JSON object in [text], or null when it is damaged.
Map<String, dynamic>? tripJson(String text) {
  try {
    return jsonDecode(text) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
