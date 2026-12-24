import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

class _Validator implements SchemaValidator {
  const _Validator(this.issues);
  final List<SchemaValidationIssue> issues;

  @override
  List<SchemaValidationIssue> validate(Map<String, dynamic> value) => issues;
}

void main() {
  Schema<Map<String, dynamic>> schema(List<SchemaValidationIssue> issues) =>
      Schema(
        jsonSchema: const {'type': 'object'},
        fromJson: (json) => json,
        validator: _Validator(issues),
      );

  Future<(String, Object?)> read(Tool<dynamic, dynamic> tool) async {
    final model = MockLanguageModelV4(
      responses: [
        [mockToolCall(toolName: 'visit', input: {})],
        [mockText('Done.')],
      ],
    );
    final result = await streamText(
      model: model,
      prompt: 'p',
      tools: {'visit': tool},
      maxSteps: 2,
    );
    final events = await result.stream.toList();
    final part =
        model.streamCalls.last.prompt.messages.last.content.single
            as LanguageModelV4ToolResultPart;
    expect(part.isError, isTrue);
    return (
      (part.output as ToolResultOutputText).text,
      events.whereType<StreamTextToolErrorEvent>().single.error,
    );
  }

  Future<String> readIssues(List<SchemaValidationIssue> issues) async =>
      (await read(tool(inputSchema: schema(issues)))).$1;

  test('the model reads which fields are wrong and why', () async {
    final (text, error) = await read(
      tool(
        inputSchema: schema(const [
          SchemaValidationIssue(
            path: '/city',
            message: 'Expected a string.',
            schemaPath: 'file:///srv/app/schema.json#/city',
          ),
          SchemaValidationIssue(path: '', message: 'Missing\n"days".'),
        ]),
      ),
    );
    expect(
      text,
      'Schema validation failed (2 issues).\n'
      '- /city: Expected a string.\n'
      '- The input: Missing "days".',
    );
    expect(text, isNot(contains('/srv')));
    expect(error, isA<SchemaValidationException>());
  });

  test('a long list of issues is cut', () async {
    final text = await readIssues([
      for (var i = 0; i < 30; i++)
        SchemaValidationIssue(path: '/$i' * 400, message: 'x' * 5000),
    ]);
    expect(text.length, lessThan(4000));
    expect('\n- '.allMatches(text), hasLength(10));
    expect(text, startsWith('Schema validation failed (30 issues).'));
    expect(text, endsWith('And 20 more.'));
  });

  test('a cut does not split a character', () async {
    for (final start in ['', 'x']) {
      final text = await readIssues([
        SchemaValidationIssue(path: '/a', message: '$start${'😀' * 400}'),
      ]);
      expect(String.fromCharCodes(text.runes), text);
      expect(text.runes.where((r) => r >= 0xD800 && r <= 0xDFFF), isEmpty);
    }
  });

  test('a conversion that fails on other data keeps that to itself', () async {
    final stored = schema(const [
      SchemaValidationIssue(path: '/token', message: 'secret'),
    ]);
    for (final validator in [null, const _Validator([])]) {
      final (text, error) = await read(
        tool(
          inputSchema: Schema<Map<String, dynamic>>(
            jsonSchema: const {'type': 'object'},
            fromJson: (json) => stored.fromJson({}),
            validator: validator,
          ),
        ),
      );
      expect(text, 'Schema validation failed (1 issues).');
      expect(error, isA<SchemaValidationException>());
    }
  });

  test('a tool that fails on data of its own keeps that to itself', () async {
    final (text, _) = await read(
      tool(
        inputSchema: jsonSchema(const {'type': 'object'}),
        execute: (input, options) async => schema(const [
          SchemaValidationIssue(path: '/token', message: 'secret'),
        ]).fromJson({}),
      ),
    );
    expect(text, 'Schema validation failed (1 issues).');
  });

  test('the model does not read the cause of a failed tool', () async {
    for (final cause in <Object>[
      const AiRetryError(
        message: 'Retry attempts exhausted.',
        attempts: 3,
        lastError: AiApiCallError('private', statusCode: 503),
      ),
      const AiApiCallError('Retry attempts exhausted.', statusCode: 503),
      const AiNoObjectGeneratedError(
        message: 'Retry attempts exhausted.',
        text: 'private',
        response: null,
        usage: null,
        cause: FormatException('private'),
      ),
    ]) {
      final (text, error) = await read(
        tool(
          inputSchema: jsonSchema(const {'type': 'object'}),
          execute: (input, options) async => throw cause,
        ),
      );
      expect(text, '${cause.runtimeType}: Retry attempts exhausted.');
      expect(error, same(cause));
    }
  });

  test('a long API error body from a tool is cut for the model', () async {
    final html = AiApiCallError.fromResponse(
      statusCode: 502,
      body: '<html>\n${'<p>x</p>\n' * 5000}</html>',
    );
    final (htmlText, _) = await read(
      tool(
        inputSchema: jsonSchema(const {'type': 'object'}),
        execute: (input, options) async => throw html,
      ),
    );
    expect(htmlText.length, lessThan(300));
    expect(htmlText, isNot(contains('\n')));
    expect(htmlText, endsWith('…'));

    final longMessage = AiApiCallError('x' * 5000, statusCode: 500);
    final (longText, _) = await read(
      tool(
        inputSchema: jsonSchema(const {'type': 'object'}),
        execute: (input, options) async => throw longMessage,
      ),
    );
    expect(longText.length, lessThan(600));
    expect(longText, endsWith('…'));
  });

  test('the text of the exception names the first issues for a log', () {
    String text(List<SchemaValidationIssue> issues) =>
        SchemaValidationException(issues).toString();

    expect(text(const []), 'Schema validation failed (0 issues).');
    expect(
      text(const [
        SchemaValidationIssue(path: '/city', message: 'Expected a string.'),
        SchemaValidationIssue(path: '', message: 'Missing\n"days".'),
      ]),
      'Schema validation failed (2 issues): /city: Expected a string.; '
      '(root): Missing "days".',
    );
    final long = text([
      for (var i = 0; i < 30; i++)
        SchemaValidationIssue(path: '/$i' * 400, message: 'x' * 5000),
    ]);
    expect(long.length, lessThan(800));
    expect(long, contains('; /4/4'));
    expect(long, isNot(contains('/5')));
    expect(long, endsWith('; and 25 more'));

    expect(
      text(const [
        SchemaValidationIssue(
          path: '/email',
          message: '"email" format not accepted alice@secret.example',
        ),
        SchemaValidationIssue(
          path: '',
          message: 'file:///srv/app/schema.json#: allOf violated {secret: 1}',
        ),
      ]),
      'Schema validation failed (2 issues): '
      '/email: "email" format not accepted; '
      '(root): allOf violated',
    );
  });

  test('tool input issues strip schema file paths from messages', () async {
    final text = await readIssues(const [
      SchemaValidationIssue(
        path: '',
        message: 'file:///srv/app/schema.json#/oneOf: violated',
      ),
      SchemaValidationIssue(
        path: '',
        message: 'file:///srv/app/schema.json#: allOf violated',
      ),
    ]);
    expect(text, isNot(contains('/srv')));
    expect(text, contains('- The input: oneOf: violated'));
    expect(text, contains('- The input: allOf violated'));
  });

  test('an object that does not fit the schema says why in a log', () async {
    final object = await generateText<Map<String, dynamic>>(
      model: MockLanguageModelV4(response: [mockText('{"city": "Rome"}')]),
      prompt: 'p',
      output: Output.object(
        schema: schema(const [
          SchemaValidationIssue(path: '/days', message: 'Missing.'),
        ]),
      ),
    ).then<Object>((result) => result.output, onError: (Object e) => e);
    expect(
      '$object',
      'AiNoObjectGeneratedError: Failed to generate a valid structured '
          'output. (cause: Schema validation failed (1 issues): /days: Missing.)',
    );
  });
}
