import 'package:ai_sdk_openui/src/lang/parser.dart';
import 'package:ai_sdk_openui/src/lang/validation.dart';
import 'package:ai_sdk_openui/src/runtime/errors.dart';
import 'package:ai_sdk_openui/src/runtime/mcp.dart';
import 'package:test/test.dart';

void main() {
  test('toJson keeps the lang-core wire shape and toString is the message', () {
    const error = OpenUiError(
      source: OpenUiErrorSource.query,
      code: OpenUiErrorCode.toolError,
      message: 'm',
    );
    expect(error.toJson(), {
      'source': 'query',
      'code': 'tool-error',
      'message': 'm',
    });
    expect(error.toString(), 'm');
  });

  test('toJson marks a warning with severity', () {
    const error = OpenUiError(
      source: OpenUiErrorSource.parser,
      code: OpenUiErrorCode.noRoot,
      message: 'm',
      isWarning: true,
    );
    expect(error.toJson()['severity'], 'warning');
  });

  test('the codes carry their wire strings in order', () {
    expect(OpenUiErrorCode.values.map((c) => c.wire), [
      'missing-required',
      'null-required',
      'unknown-component',
      'inline-reserved',
      'excess-args',
      'type-mismatch',
      'unknown-function',
      'no-root',
      'bound-only',
      'runtime-error',
      'render-error',
      'parse-exception',
      'parse-failed',
      'tool-not-found',
      'tool-error',
      'mcp-error',
      'unknown-bound-path',
      'too-many-nodes',
    ]);
  });

  // An app can have a `switch` over all of them, which a new one would break.
  // `ParseMeta.leftOut` shows how to report something new.
  test('the validation codes are the ones of lang-core and bound records', () {
    expect(ValidationCode.values.map((code) => code.name), [
      'missingRequired',
      'nullRequired',
      'unknownComponent',
      'inlineReserved',
      'excessArgs',
      'typeMismatch',
      'unknownFunction',
      'noRoot',
      'boundOnly',
      'unknownBoundPath',
    ]);
  });

  test('every validation code has a session error code', () {
    for (final code in ValidationCode.values) {
      expect(OpenUiErrorCode.values.byName(code.name).wire, code.wire);
    }
  });

  test('errorMessage gives the message of each kind of throwable', () {
    expect(errorMessage('boom'), 'boom');
    expect(errorMessage(Exception('down')), 'down');
    expect(errorMessage(StateError('kaboom')), 'kaboom');
    expect(errorMessage(ArgumentError('bad')), 'bad');
    expect(errorMessage(UnsupportedError('u')), 'u');
    expect(errorMessage(const FormatException('fmt')), 'fmt');
    expect(errorMessage(const McpToolError('x')), 'MCP tool error: x');
    expect(errorMessage(42), '42');
  });

  test('errorMessage leaves out what an SDK error adds for a log', () {
    expect(
      errorMessage(_SdkError('Overloaded', ' (status 529)')),
      '_SdkError: Overloaded',
    );
    final page = '<html>\n${'x' * 900}';
    expect(errorMessage(_SdkError(page, ' (status 502)')), '_SdkError: $page');
    expect(
      errorMessage(Exception('Schema validation failed (2 issues): /a: b')),
      'Schema validation failed (2 issues): /a: b',
    );
    expect(
      errorMessage(const _Text('Schema validation failed (2 issues): /a: b')),
      'Schema validation failed (2 issues).',
    );
    expect(errorMessage(const _Text('other: text')), 'other: text');
  });

  test(
    'enrichErrors lists the available components for an unknown component',
    () {
      final error = enrichErrors(
        const [
          ValidationError(
            code: ValidationCode.unknownComponent,
            component: 'Foo',
            path: '',
            message: 'Unknown component "Foo"',
            statementId: 'root',
          ),
        ],
        const {},
        const ['Card', 'Text'],
      ).single;
      expect(error.toJson(), {
        'source': 'parser',
        'code': 'unknown-component',
        'message': 'Unknown component "Foo"',
        'statementId': 'root',
        'component': 'Foo',
        'hint': 'Available components: Card, Text',
      });
    },
  );

  test('enrichErrors gives no hint for an unknown component without names', () {
    final error = enrichErrors(
      const [
        ValidationError(
          code: ValidationCode.unknownComponent,
          component: 'Foo',
          path: '',
          message: 'Unknown component "Foo"',
          statementId: 'root',
        ),
      ],
      const {},
      const [],
    ).single;
    expect(error.toJson().containsKey('hint'), isFalse);
  });

  test('enrichErrors gives the signature for a missing required prop', () {
    final schema = {
      r'$defs': {
        'Card': {
          'properties': {'title': {}, 'subtitle': {}},
          'required': ['title'],
        },
      },
    };
    final error = enrichErrors(
      const [
        ValidationError(
          code: ValidationCode.missingRequired,
          component: 'Card',
          path: '/title',
          message: 'Missing title',
        ),
      ],
      schema,
      const [],
    ).single;
    expect(error.hint, 'Signature: Card(title*, subtitle) — * marks required');
    expect(error.path, '/title');
  });

  test(
    'enrichErrors gives no hint for a null required prop without a definition',
    () {
      final error = enrichErrors(
        const [
          ValidationError(
            code: ValidationCode.nullRequired,
            component: 'Upper',
            path: '/s',
            message: 'Null s',
          ),
        ],
        {
          r'$defs': {
            'Card': {'properties': {}},
          },
        },
        const [],
      ).single;
      expect(error.hint, isNull);
    },
  );

  test(
    'enrichErrors tells the model to declare an inline reserved component',
    () {
      final error = enrichErrors(
        const [
          ValidationError(
            code: ValidationCode.inlineReserved,
            component: 'Query',
            path: '',
            message: 'Query inline',
          ),
        ],
        const {},
        const [],
      ).single;
      expect(
        error.hint,
        'Declare as a top-level statement: myVar = Query(...)',
      );
    },
  );

  test('enrichErrors keeps a no-root warning as a warning without a hint', () {
    final error = enrichErrors(
      const [
        ValidationError(
          code: ValidationCode.noRoot,
          component: '',
          path: '',
          message: 'No root',
          isWarning: true,
        ),
      ],
      const {},
      const ['Card'],
    ).single;
    expect(error.isWarning, isTrue);
    expect(error.hint, isNull);
  });

  test('enrichErrors reports an unknown component found by the parser', () {
    final json = <String, Object?>{
      'properties': {'Card': {}, 'Stack': {}},
      r'$defs': {
        'Card': {
          'properties': {
            'title': {'type': 'string'},
            'subtitle': {'type': 'string'},
          },
          'required': ['title'],
        },
        'Stack': {
          'properties': {
            'children': {
              'type': 'array',
              'items': {r'$ref': r'#/$defs/Card'},
            },
          },
        },
      },
    };
    final r = parseProgram(
      'root = Stack([Nope()])',
      CompiledSchema.fromJsonSchema(json),
      rootName: 'Stack',
    );
    final errors = enrichErrors(r.meta.errors, json, const ['Card', 'Stack']);
    expect(errors, hasLength(1));
    expect(errors.single.code, OpenUiErrorCode.unknownComponent);
    expect(errors.single.component, 'Nope');
    expect(errors.single.hint, 'Available components: Card, Stack');
  });
}

/// Has the form of an error of `ai_sdk_dart`, which cuts a long message.
class _SdkError implements Exception {
  _SdkError(this.message, this.detail);

  final String message;
  final String detail;

  @override
  String toString() {
    final own = message.length <= 500
        ? message
        : message.replaceAll('\n', ' ').substring(0, 500);
    return '_SdkError: $own$detail';
  }
}

class _Text implements Exception {
  const _Text(this.text);

  final String text;

  @override
  String toString() => text;
}
