import 'dart:convert';

/// Coerces [value] to an [int], accepting `int`, `num`, or a numeric
/// [String]. Returns `null` for anything else, including unparsable strings.
int? intOrNull(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v),
  _ => null,
};

/// Parses [text] as JSON, returning the raw decoded value.
///
/// Falls back to returning [text] unchanged if it isn't valid JSON, so
/// callers that feed this into a tool-call `input` always get an object back.
Object safeParseJson(String text) {
  try {
    return jsonDecode(text);
  } catch (_) {
    return text;
  }
}

/// Parses the [text] of a tool call's arguments into the call's `input`.
///
/// Providers send no text for a tool that takes no arguments, so blank text
/// gives an empty map. Any other text is handled like [safeParseJson]: text
/// that isn't valid JSON, such as arguments that were cut off, is returned
/// unchanged, and the call then fails its input check. Never throws.
Object parseToolArguments(String text) =>
    text.trim().isEmpty ? <String, dynamic>{} : safeParseJson(text);

/// Generates a probably-unique id of the form `<prefix>-<microseconds>`.
String prefixedId(String prefix) {
  final micros = DateTime.now().microsecondsSinceEpoch;
  return '$prefix-$micros';
}
