import 'package:meta/meta.dart';

/// [text] on one line, with at most [length] characters.
@internal
String shortLine(String text, int length) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final characters = line.runes;
  return characters.length <= length
      ? line
      : '${String.fromCharCodes(characters.take(length))}…';
}
