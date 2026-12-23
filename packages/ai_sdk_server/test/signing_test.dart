import 'dart:convert';

import 'package:ai_sdk_server/src/part_signer.dart';
import 'package:test/test.dart';

import 'support.dart';

PartSigner _signer({
  List<String> secrets = const [secret],
  String user = 'user-1',
  String? chat,
}) => PartSigner(secrets: secrets, userId: user, chatId: chat);

void main() {
  test('the signature format does not change', () {
    // Chats that clients hold were signed with it. A new format must come with
    // a new version number in the payload.
    expect(
      PartSigner(
        secrets: const ['0123456789abcdef0123456789abcdef'],
        userId: 'user-1',
        chatId: 'chat-1',
      ).sign('tool-call', [
        'call-1',
        {
          'city': 'Zürich',
          'days': 2,
          'nested': [true, null, 1.5],
        },
      ]),
      'vgIOlnBICl8L8_G1O22pPB_0mxE0hi1F2fhBOzptBrQ',
    );
    // A secret longer than one SHA-256 block is hashed first.
    expect(
      PartSigner(
        secrets: ['long' * 40],
        userId: 'user-1',
        chatId: null,
      ).sign('approval', const []),
      'jpdFWHe8kE8jt3xMvKdsRfRqoYsSLtYjVgl4FODicek',
    );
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
