import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_json_schema/ai_sdk_json_schema.dart';
import 'package:test/test.dart';

/// A schema and a value that it refuses. The value has `SECRET` or 4242.
const _refused = <(Map<String, dynamic>, Object, String)>[
  ({'type': 'integer'}, 'SECRET', 'type: wanted [integer]'),
  ({'type': 'integer'}, 'SECRET\nSECRET', 'type: wanted [integer]'),
  (
    {
      'enum': ['x'],
    },
    'SECRET',
    'enum violated',
  ),
  ({'const': 'x'}, 'SECRET', 'const violated'),
  ({'pattern': r'^\d+$'}, 'SECRET', 'pattern violated'),
  ({'maxLength': 3}, 'SECRET', 'maxLength exceeded'),
  ({'minLength': 90}, 'SECRET', 'minLength violated'),
  ({'maximum': 5}, 4242, 'maximum exceeded'),
  ({'minimum': 5000}, 4242, 'minimum violated'),
  ({'exclusiveMaximum': 5}, 4242, 'exclusiveMaximum exceeded'),
  ({'exclusiveMinimum': 5000}, 4242, 'exclusiveMinimum violated'),
  ({'multipleOf': 5}, 4242, 'multipleOf violated'),
  ({'uniqueItems': true}, ['SECRET', 'SECRET'], 'uniqueItems violated'),
  (
    {
      'contains': {'type': 'integer'},
    },
    ['SECRET'],
    'contains violated',
  ),
  ({'maxItems': 0}, ['SECRET'], 'maxItems exceeded'),
  (
    {
      'allOf': [
        {'type': 'integer'},
      ],
    },
    'SECRET',
    'a: allOf violated',
  ),
  (
    {
      'anyOf': [
        {'type': 'integer'},
      ],
    },
    'SECRET',
    'anyOf: anyOf violated',
  ),
  (
    {
      'oneOf': [
        {'type': 'string'},
        {'minLength': 1},
      ],
    },
    'SECRET',
    'oneOf: violated',
  ),
  (
    {
      'not': {'type': 'string'},
    },
    'SECRET',
    'not: not violated',
  ),
  (
    {
      'if': {'type': 'string'},
      'then': {'maxLength': 1},
    },
    'SECRET',
    'then: then violated',
  ),
  (
    {
      'if': {'type': 'integer'},
      'else': {'maxLength': 1},
    },
    'SECRET',
    'else: else violated',
  ),
  (
    {
      'required': ['b'],
    },
    {'c': 'SECRET'},
    'required prop missing: b',
  ),
  (
    {
      'dependentRequired': {
        'c': ['d'],
      },
    },
    {'c': 'SECRET'},
    'prop c => [d] required',
  ),
  (
    {'additionalProperties': false},
    {'c': 'SECRET'},
    'unallowed additional property c',
  ),
];

void main() {
  for (final (rule, value, expected) in _refused) {
    test('the text says "$expected" without the value', () {
      final schema = validatedJsonSchema<Map<String, dynamic>>(
        schema: {
          'type': 'object',
          'properties': {'a': rule},
        },
        fromJson: (json) => json,
      );
      final issues = schema.validator!.validate({'a': value});
      final texts = [
        for (final issue in issues) '${SchemaValidationException([issue])}',
      ];
      expect(texts.join(), isNot(matches('SECRET|4242')));
      expect(
        texts,
        contains('Schema validation failed (1 issues): /a: $expected'),
      );
      expect(issues.map((issue) => issue.message).join(), isNotEmpty);
    });
  }

  test('a schema that refuses all values does not show the value', () {
    final schema = validatedJsonSchema<Map<String, dynamic>>(
      schema: const {
        'type': 'object',
        'properties': {'a': false},
      },
      fromJson: (json) => json,
    );
    expect(
      () => schema.fromJson({'a': 'SECRET'}),
      throwsA(
        isA<SchemaValidationException>().having(
          (error) => '$error',
          'text',
          allOf(contains('/a: '), isNot(contains('SECRET'))),
        ),
      ),
    );
  });
}
