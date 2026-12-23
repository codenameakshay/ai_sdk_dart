import 'dart:typed_data';

// The only cryptography in this package: HMAC-SHA256 (RFC 2104, FIPS 180-4)
// and a constant-time comparison. Nothing else depends on how it is done.

/// Returns the 32-byte HMAC-SHA256 of [message] under [key].
Uint8List hmacSha256(List<int> key, List<int> message) {
  final block = Uint8List(64)..setAll(0, key.length > 64 ? _sha256(key) : key);
  Uint8List pad(int byte) =>
      Uint8List.fromList([for (final value in block) value ^ byte]);
  Uint8List join(List<int> a, List<int> b) =>
      (BytesBuilder(copy: false)
            ..add(a)
            ..add(b))
          .takeBytes();
  return _sha256(join(pad(0x5c), _sha256(join(pad(0x36), message))));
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

Uint8List _sha256(List<int> message) {
  final length = message.length;
  final padded = Uint8List((length + 9 + 63) ~/ 64 * 64)
    ..setAll(0, message)
    ..[length] = 0x80;
  final view = ByteData.sublistView(padded)
    ..setUint32(padded.length - 8, length ~/ 0x20000000)
    ..setUint32(padded.length - 4, (length << 3) & 0xffffffff);
  final hash = Uint32List.fromList(const [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);
  final w = Uint32List(64);
  int rotate(int x, int n) => (x >>> n) | ((x << (32 - n)) & 0xffffffff);
  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15], b = w[i - 2];
      final s0 = rotate(a, 7) ^ rotate(a, 18) ^ (a >>> 3);
      final s1 = rotate(b, 17) ^ rotate(b, 19) ^ (b >>> 10);
      w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var [a, b, c, d, e, f, g, h] = hash;
    for (var i = 0; i < 64; i++) {
      final s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25);
      final choice = (e & f) ^ (~e & 0xffffffff & g);
      final t1 = h + s1 + choice + _k[i] + w[i];
      final s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22);
      final majority = (a & b) ^ (a & c) ^ (b & c);
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + s0 + majority) & 0xffffffff;
    }
    final next = [a, b, c, d, e, f, g, h];
    for (var i = 0; i < 8; i++) {
      hash[i] += next[i];
    }
  }
  final digest = ByteData(32);
  for (var i = 0; i < 8; i++) {
    digest.setUint32(i * 4, hash[i]);
  }
  return digest.buffer.asUint8List();
}

const _k = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];
