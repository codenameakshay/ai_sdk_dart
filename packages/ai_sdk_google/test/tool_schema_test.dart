import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'support/fake_gemini.dart';

Future<Map<String, dynamic>> _declare(Map<String, dynamic> schema) async {
  final gemini = FakeGemini([candidate(const [])]);
  await gemini.provider()('gemini-3.5-flash-lite').doGenerate(
    LanguageModelV4CallOptions(
      prompt: const LanguageModelV4Prompt(messages: []),
      tools: [LanguageModelV4FunctionTool(name: 't', inputSchema: schema)],
    ),
  );
  final tools = gemini.body['tools'] as List;
  final declarations = (tools.single as Map)['functionDeclarations'] as List;
  return (declarations.single as Map).cast();
}

void main() {
  test('keeps sending a plain schema as parameters', () async {
    const schema = {
      'type': 'object',
      'properties': {
        'city': {
          'type': 'string',
          'enum': ['Paris', 'Rome'],
        },
        'days': {
          'type': 'array',
          'minItems': 1,
          'items': {'type': 'integer', 'minimum': 1},
        },
        'when': {
          'anyOf': [
            {'type': 'string', 'format': 'date'},
            {'type': 'number', 'nullable': true},
          ],
        },
      },
      'required': ['city'],
    };
    expect(await _declare(schema), {'name': 't', 'parameters': schema});
  });

  test('keeps sending a top-level empty object schema as parameters', () async {
    const schema = {'type': 'object'};
    expect(await _declare(schema), {'name': 't', 'parameters': schema});
  });

  // The API answers each of these with HTTP 400 in `parameters`.
  const string = {'type': 'string'};
  for (final MapEntry(key: name, value: schema) in {
    'additionalProperties': {'type': 'object', 'additionalProperties': false},
    r'$schema': {r'$schema': 'http://json-schema.org/draft-07/schema#'},
    r'$ref': {
      'type': 'object',
      'properties': {
        'city': {r'$ref': r'#/$defs/city'},
      },
      r'$defs': {'city': string},
    },
    'a list of types': {
      'type': 'object',
      'properties': {
        'city': {
          'type': ['string', 'null'],
        },
      },
    },
    'const in a union': {
      'anyOf': [
        string,
        {'const': 'x'},
      ],
    },
    'an unsupported keyword in array items': {
      'type': 'array',
      'items': {'type': 'number', 'exclusiveMinimum': 0},
    },
    'numeric enum values': {
      'type': 'integer',
      'enum': [1, 2],
    },
    'enum without type': {
      'type': 'object',
      'properties': {
        'unit': {
          'enum': ['C', 'F'],
        },
      },
    },
    'string enum on a non-string type': {
      'type': 'integer',
      'enum': ['1', '2'],
    },
    'null type in anyOf': {
      'type': 'object',
      'properties': {
        'x': {
          'anyOf': [
            string,
            {'type': 'null'},
          ],
        },
      },
    },
    'an empty schema': const <String, dynamic>{},
    'an unknown type': {'type': 'custom'},
    'an array without items': {
      'type': 'object',
      'properties': {
        'tags': {'type': 'array'},
      },
    },
    'a nested object without properties': {
      'type': 'object',
      'properties': {
        'meta': {'type': 'object'},
      },
    },
    'a nested object with empty properties': {
      'type': 'object',
      'properties': {
        'meta': {'type': 'object', 'properties': const <String, dynamic>{}},
      },
    },
    'tuple array items': {
      'type': 'array',
      'items': [string],
    },
    'a boolean array items subschema': {'type': 'array', 'items': false},
  }.entries) {
    test('sends a schema with $name as parametersJsonSchema', () async {
      expect(await _declare(schema), {
        'name': 't',
        'parametersJsonSchema': schema,
      });
    });
  }
}
