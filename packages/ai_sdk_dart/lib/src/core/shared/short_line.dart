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

/// Removes a leading schema path such as `file:///a.json#/oneOf: ` from a
/// validation message, keeping only its trailing keyword if any.
@internal
String stripSchemaPathPrefix(String message) => message.replaceFirstMapped(
  RegExp(r'^\S*#\S*?([^\s/]*): '),
  (match) => match[1]!.isEmpty ? '' : '${match[1]}: ',
);
