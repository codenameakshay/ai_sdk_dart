import 'dart:convert';

import 'package:ai_sdk_server/src/hmac_sha256.dart';
import 'package:ai_sdk_server/src/part_signer.dart';
import 'package:test/test.dart';

import 'support.dart';

String _hex(List<int> bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

PartSigner _signer({
  List<String> secrets = const [secret],
  String user = 'user-1',
  String? chat,
}) => PartSigner(secrets: secrets, userId: user, chatId: chat);

void main() {
  test('HMAC-SHA256 matches the RFC 4231 vectors', () {
    final vectors = [
      (
        List.filled(20, 0x0b),
        utf8.encode('Hi There'),
        'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7',
      ),
      (
        utf8.encode('Jefe'),
        utf8.encode('what do ya want for nothing?'),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      ),
      (
        List.filled(20, 0xaa),
        List.filled(50, 0xdd),
        '773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe',
      ),
      (
        List.filled(131, 0xaa),
        utf8.encode('Test Using Larger Than Block-Size Key - Hash Key First'),
        '60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54',
      ),
      (
        List.filled(131, 0xaa),
        utf8.encode(
          'This is a test using a larger than block-size key and a larger '
          'than block-size data. The key needs to be hashed before being '
          'used by the HMAC algorithm.',
        ),
        '9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2',
      ),
    ];
    for (final (key, message, expected) in vectors) {
      expect(_hex(hmacSha256(key, message)), expected);
    }
  });

  test('equal bytes compare equal and others do not', () {
    expect(constantTimeEquals([1, 2], [1, 2]), isTrue);
    expect(constantTimeEquals([1, 2], [1, 3]), isFalse);
    expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
  });

  group('a signature', () {
    final signature = _signer().sign('tool-call', ['a', 'b']);

    test('fits its own label and fields', () {
      expect(_signer().verify('tool-call', ['a', 'b'], signature), isTrue);
    });

    test('does not fit another label, field boundary, user or chat', () {
      final signer = _signer();
      expect(signer.verify('tool-result', ['a', 'b'], signature), isFalse);
      expect(signer.verify('tool-call', ['ab', ''], signature), isFalse);
      expect(signer.verify('tool-call', ['a', 'b', null], signature), isFalse);
      expect(signer.verify('tool-call', ['a', 'b'], null), isFalse);
      expect(
        _signer(user: 'user-2').verify('tool-call', ['a', 'b'], signature),
        isFalse,
      );
      expect(
        _signer(chat: 'chat-1').verify('tool-call', ['a', 'b'], signature),
        isFalse,
      );
    });

    test('still fits after the secret has moved to the older ones', () {
      const next = 'next-secret-with-more-than-32-characters';
      expect(
        _signer(
          secrets: [next, secret],
        ).verify('tool-call', ['a', 'b'], signature),
        isTrue,
      );
      expect(
        _signer(secrets: [next]).verify('tool-call', ['a', 'b'], signature),
        isFalse,
      );
    });

    test('ignores what a JavaScript client changes in JSON', () {
      final sent = jsonDecode('{"b":1.0,"a":[1e2,-0.0],"n":9007199254740993}');
      final back = jsonDecode('{"n":9007199254740992,"a":[100,0],"b":1}');
      final signer = _signer();
      expect(signer.verify('x', [back], signer.sign('x', [sent])), isTrue);
    });
  });

  test('metadata that the protocol cannot carry survives sealing', () {
    final signer = _signer();
    final sealed = signer.seal(
      'tool-call',
      ['c1'],
      metadata: {
        'google': {'thoughtSignature': 'abc'},
        'item_id': 'fc_1',
      },
      envelope: {'step': 2},
    );
    expect(sealed.values, everyElement(isA<Map<String, Object?>>()));

    final opened = signer.open('tool-call', [
      'c1',
    ], jsonDecode(jsonEncode(sealed)))!;
    expect(opened.metadata, {
      'google': {'thoughtSignature': 'abc'},
      'item_id': 'fc_1',
    });
    expect(opened.envelope['step'], 2);
  });

  test('changed metadata does not open', () {
    final signer = _signer();
    final sealed = signer.seal(
      'text',
      ['hi'],
      metadata: {
        'openai': {'itemId': 'mine'},
      },
    );
    expect(
      () => signer.open(
        'text',
        ['hi'],
        {
          ...sealed,
          'openai': {'itemId': 'yours'},
        },
      ),
      throwsA(isA<BadSignature>()),
    );
    expect(signer.open('text', ['hi'], const {'openai': {}}), isNull);
  });

  test('values that no client could send back are refused', () {
    Object? nested(int levels) => levels == 0 ? 1 : [nested(levels - 1)];
    for (final value in [
      jsonDecode('{"__proto__":{"admin":true}}'),
      jsonDecode('{"constructor":{"prototype":{}}}'),
      nested(70),
      List.filled(20000, 1),
      double.infinity,
      Object(),
    ]) {
      expect(() => plainJson(value), throwsUnsupportedError);
    }
    expect(plainJson({'constructor': 'x'}), {'constructor': 'x'});
  });

  test('knows which values a JavaScript client rewrites', () {
    for (final json in ['1.0', '[9007199254740993]', '{"2":"a","1":"b"}']) {
      expect(keepsItsText(jsonDecode(json)), isFalse, reason: json);
    }
    for (final json in ['1', '1.5', '{"a":[true,null,"x"]}']) {
      expect(keepsItsText(jsonDecode(json)), isTrue, reason: json);
    }
  });
}
