import 'dart:io';

import 'trip_store.dart';

// TODO(showcase): the app's support folder, once its lookup is decided.
Future<TripStorage> openTripStorage() async => MemoryTripStorage();

/// Saves each trip as a file in [folder].
class FileTripStorage implements TripStorage {
  FileTripStorage(this.folder);
  final Directory folder;

  @override
  bool get keepsTrips => true;

  @override
  Future<List<String>> readAll() async {
    if (!folder.existsSync()) return const [];
    final texts = <String>[];
    for (final file in folder.listSync().whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      try {
        texts.add(await file.readAsString());
      } on FileSystemException {
        // A damaged file must not take the other trips with it.
      }
    }
    return texts;
  }

  /// Writes beside the file first, so that a crash leaves the old one whole.
  @override
  Future<void> write(String id, String text) async {
    await folder.create(recursive: true);
    final draft = File('${folder.path}/$id.json.new');
    await draft.writeAsString(text, flush: true);
    await draft.rename('${folder.path}/$id.json');
  }

  @override
  Future<void> delete(String id) async {
    final file = File('${folder.path}/$id.json');
    if (file.existsSync()) await file.delete();
  }
}
