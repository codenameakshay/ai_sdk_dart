import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Where the server keeps its own data inside a part's provider metadata.
const envelopeKey = 'aiSdkServer';

/// A part's signature does not match its content.
class BadSignature implements Exception {
  const BadSignature();
}

/// Signs what only the server may say, for one user and one chat.
///
/// Clients send provider metadata back unchanged, so a signature there lets the
/// server recognise its own parts without storing them.
class PartSigner {
  PartSigner({
    required List<String> secrets,
    required this.userId,
    required this.chatId,
  }) : _keys = [for (final secret in secrets) utf8.encode(secret)];

  final List<List<int>> _keys;
  final String userId;

  /// The chat id that the client sent, or null when it sent none.
  final String? chatId;

  /// Returns the signature of [fields] under the label [kind].
  String sign(String kind, List<Object?> fields) =>
      _encode(_hmac(_keys.first, _payload(kind, fields)));

  /// Whether [signature] was made for exactly [kind] and [fields].
  bool verify(String kind, List<Object?> fields, Object? signature) {
    if (signature is! String) return false;
    final payload = _payload(kind, fields);
    final actual = utf8.encode(signature);
    var valid = false;
    for (final key in _keys) {
      final expected = utf8.encode(_encode(_hmac(key, payload)));
      valid |= constantTimeEquals(expected, actual);
    }
    return valid;
  }

  /// Builds signed provider metadata for a part.
  ///
  /// The protocol allows only objects under each provider name, so other
  /// values of [metadata] move into the envelope.
  Map<String, Object?> seal(
    String kind,
    List<Object?> fields, {
    Map<String, dynamic>? metadata,
    Map<String, Object?> envelope = const {},
  }) {
    final wire = wireMetadata(metadata, envelope);
    final body = wire.remove(envelopeKey)! as Map<String, Object?>;
    final signature = sign(kind, [...fields, wire, body]);
    return {
      ...wire,
      envelopeKey: {...body, 'signature': signature},
    };
  }

  /// Reads metadata made by [seal].
  ///
  /// Returns null when [value] carries no envelope, and throws [BadSignature]
  /// when it does and the signature does not fit.
  ({Map<String, dynamic>? metadata, Map<String, Object?> envelope})? open(
    String kind,
    List<Object?> fields,
    Object? value,
  ) {
    if (value is! Map || value[envelopeKey] is! Map) return null;
    final wire = Map<String, Object?>.from(value)..remove(envelopeKey);
    final body = Map<String, Object?>.from(value[envelopeKey] as Map);
    final signature = body.remove('signature');
    if (!verify(kind, [...fields, wire, body], signature)) {
      throw const BadSignature();
    }
    final extra = body['extra'];
    final metadata = <String, dynamic>{...wire, if (extra is Map) ...extra};
    return (metadata: metadata.isEmpty ? null : metadata, envelope: body);
  }

  // The array keeps field boundaries unambiguous. The label and the version
  // keep a signature for one kind of part from passing as another.
  List<int> _payload(String kind, List<Object?> fields) => utf8.encode(
    jsonEncode([
      'ai_sdk_server',
      1,
      kind,
      userId,
      chatId,
      for (final field in fields) canonicalJson(field),
    ]),
  );

  static List<int> _hmac(List<int> key, List<int> message) =>
      Hmac(sha256, key).convert(message).bytes;

  static String _encode(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
}

/// Compares two byte lists in a time that depends only on their length.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

/// [metadata] in the shape the protocol allows, plus an envelope.
Map<String, Object?> wireMetadata(
  Map<String, dynamic>? metadata, [
  Map<String, Object?> envelope = const {},
]) {
  final wire = <String, Object?>{};
  final extra = <String, Object?>{};
  for (final MapEntry(:key, :value) in (metadata ?? const {}).entries) {
    // Copies, so a value that is not JSON fails here and not at the client.
    (value is Map ? wire : extra)[key] = plainJson(value);
  }
  return {
    ...wire,
    envelopeKey: <String, Object?>{
      ...envelope,
      if (extra.isNotEmpty) 'extra': extra,
    },
  };
}

/// [value] as plain JSON data.
///
/// Throws an [UnsupportedError] when a client could not send it back: it is
/// not JSON, it is too large or too deep, or it has a key that the `ai` client
/// refuses.
Object? plainJson(Object? value) {
  try {
    final plain = jsonDecode(jsonEncode(value));
    if (isTransportable(plain)) return plain;
  } on JsonUnsupportedObjectError {
    // Reported below without the value, which can hold private data.
  }
  throw UnsupportedError('A value cannot make a round trip through a client.');
}

// `ai_sdk_conversation` refuses values beyond 64 levels or 10000 nodes.
const _maxDepth = 60;
const _maxNodes = 9000;

/// Whether every client can parse [value] and send it back.
bool isTransportable(Object? value) {
  var nodes = 0;
  bool check(Object? value, int depth) {
    if (depth > _maxDepth || ++nodes > _maxNodes) return false;
    return switch (value) {
      final num number => number.isFinite,
      final List<Object?> list => list.every((item) => check(item, depth + 1)),
      final Map<Object?, Object?> map => map.entries.every(
        (entry) =>
            // The parser of the `ai` package rejects these two, as they can
            // change a JavaScript object's prototype.
            entry.key != '__proto__' &&
            !(entry.key == 'constructor' &&
                entry.value is Map &&
                (entry.value! as Map).containsKey('prototype')) &&
            check(entry.value, depth + 1),
      ),
      _ => true,
    };
  }

  return check(value, 0);
}

/// [value] in a form that is equal before and after a JavaScript client has
/// parsed it and written it again.
///
/// JavaScript has one number type and moves integer-like keys to the front, so
/// numbers become doubles and keys are sorted. Throws a [FormatException] with a
/// message for the client when [value] is nested too deeply, or holds a number
/// such as `1e999`, which Dart reads as infinity and cannot write as JSON.
Object? canonicalJson(Object? value, [int depth = 0]) {
  if (depth > _maxDepth + 5) {
    throw const FormatException('is nested too deeply');
  }
  return switch (value) {
    final num number when !number.isFinite => throw const FormatException(
      'has a number out of range',
    ),
    final num number => number == 0 ? 0.0 : number.toDouble(),
    final List<Object?> list => [
      for (final item in list) canonicalJson(item, depth + 1),
    ],
    final Map<Object?, Object?> map => {
      for (final key in map.keys.cast<String>().toList()..sort())
        key: canonicalJson(map[key], depth + 1),
    },
    _ => value,
  };
}

/// Whether a JavaScript client writes [value] back as exactly the same JSON
/// text. When it does not, the exact text has to travel next to it.
bool keepsItsText(Object? value) => switch (value) {
  final int number => number.abs() <= 9007199254740991,
  final double number => number != number.truncateToDouble(),
  final List<Object?> list => list.every(keepsItsText),
  final Map<Object?, Object?> map => map.entries.every(
    (entry) =>
        !_integerKey.hasMatch(entry.key! as String) &&
        keepsItsText(entry.value),
  ),
  _ => true,
};

final _integerKey = RegExp(r'^\d+$');
