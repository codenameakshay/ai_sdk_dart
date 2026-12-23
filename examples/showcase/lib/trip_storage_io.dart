import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'trip_store.dart';

/// The app's own folder for files that the user does not see.
TripStorage openTripStorage() => FileTripStorage(
  () async =>
      Directory('${(await getApplicationSupportDirectory()).path}/trips'),
);

/// Saves each trip as a file in a folder.
class FileTripStorage implements TripStorage {
  /// Asks [_findFolder] again each time, so that a failure does not stay.
  FileTripStorage(this._findFolder);
  final Future<Directory> Function() _findFolder;

  /// The ending of a file that is not complete yet.
  static const _draft = '.new';

  @override
  Future<List<String>> readAll() async {
    final folder = await _findFolder();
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

  @override
  Future<void> write(String id, String text) => _write('$id.json', text);

  @override
  Future<void> delete(String id) async {
    await _remove(await _file('$id.json'));
    await _remove(await _file('$id.json$_draft'));
  }

  @override
  Future<String?> readTheme() async {
    final file = await _file('theme.txt');
    try {
      return file.existsSync() ? await file.readAsString() : null;
    } on FileSystemException {
      // A damaged file is no choice. The next one replaces it.
      return null;
    }
  }

  @override
  Future<void> writeTheme(String theme) => _write('theme.txt', theme);

  Future<File> _file(String name) async =>
      File('${(await _findFolder()).path}/$name');

  /// Writes beside the file first, so that a crash or a full disk leaves the
  /// old one whole.
  Future<void> _write(String name, String text) async {
    final file = await _file(name);
    await file.parent.create(recursive: true);
    final draft = File('${file.path}$_draft');
    try {
      await draft.writeAsString(text, flush: true);
      await draft.rename(file.path);
    } catch (_) {
      await _remove(draft);
      rethrow;
    }
  }

  Future<void> _remove(File file) async {
    if (file.existsSync()) await file.delete();
  }
}
