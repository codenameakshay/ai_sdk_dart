import 'dart:io';

import 'package:test/test.dart';

import 'retired_models.dart';

void main() {
  final models = readRetiredModels(File('tool/retired_models.json'));

  test('no README, example or dartdoc uses a retired model id', () {
    final problems = findRetiredModels(Directory.current, models);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test(
    'every listed id has a real date, a source and a current replacement',
    () {
      final ids = {for (final model in models) model.id};
      expect(ids, hasLength(models.length), reason: 'an id is listed twice');
      for (final model in models) {
        final date = DateTime.tryParse('${model.shutdownDate}T00:00:00Z');
        expect(
          date?.toIso8601String().substring(0, 10),
          model.shutdownDate,
          reason: model.id,
        );
        expect(Uri.parse(model.source).isScheme('https'), isTrue);
        expect(model.replacement, isNotEmpty, reason: model.id);
        expect(
          ids.intersection(
            model.replacement.split(RegExp(r'[\s,;()]+')).toSet(),
          ),
          isEmpty,
          reason: '${model.id} points to another retired id',
        );
      }
    },
  );

  group('in a repository', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('retired-models-');
    });
    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, String text) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    List<String> find({List<String> pending = const []}) =>
        findRetiredModels(root, models, pending: pending);

    test('reports the file, line and replacement of a retired id', () {
      write('packages/ai_sdk_x/README.md', "intro\ngoogle('gemini-2.0-flash')");
      expect(
        find().single,
        allOf(
          startsWith('packages/ai_sdk_x/README.md:2: gemini-2.0-flash'),
          contains('2026-06-01'),
          contains('gemini-3.5-flash-lite'),
        ),
      );
    });

    test('reports an id whose shutdown date is still ahead', () {
      write('README.md', 'mistral-medium-3-5');
      expect(find().single, contains('2027-04-30'));
    });

    test('scans examples, dartdoc, issue templates and agent skills', () {
      const paths = [
        '.cursor/skills/verify/driver/lib/checks.dart',
        '.github/ISSUE_TEMPLATE/bug_report.md',
        'docs/guide.md',
        'examples/app/lib/main.dart',
        'packages/ai_sdk_x/example/example.dart',
      ];
      for (final path in paths) {
        write(path, "const model = 'whisper-1';");
      }
      write('packages/ai_sdk_x/lib/x.dart', "  /// openai('whisper-1')");
      expect(find().map((problem) => problem.split(':').first), [
        ...paths,
        'packages/ai_sdk_x/lib/x.dart',
      ]);
    });

    test('ignores library code, tests, history and generated folders', () {
      for (final path in [
        'AI-SDK.md',
        'docs/audits/audit.md',
        'docs/migration-2.0.md',
        'docs/migration/v2-to-v3.md',
        'examples/app/build/web/main.dart.js',
        'examples/js/node_modules/ai/README.md',
        'packages/ai_sdk_x/CHANGELOG.md',
        'packages/ai_sdk_x/test/x_test.dart',
        'plans/plan.md',
      ]) {
        write(path, 'whisper-1');
      }
      write('packages/ai_sdk_x/lib/x.dart', "if (id == 'whisper-1') {}");
      expect(find(), isEmpty);
    });

    test('matches whole ids only', () {
      write('README.md', '''
gpt-image-10 my-gpt-4o gpt-4o-deployment gpt-4.10 gpt-4.json
gpt-image-2.6-flare gpt-5.4-mini claude-haiku-4-5
''');
      expect(find(), isEmpty);

      write('README.md', '''
Use gpt-4.1.
openai:gpt-4o
models/gemini-2.0-flash:generateContent
`gpt-image-1-mini`
''');
      expect(
        [for (final problem in find()) problem.split(' ')[1]],
        ['gpt-4.1', 'gpt-4o', 'gemini-2.0-flash', 'gpt-image-1-mini'],
      );
    });

    test('an exception covers only its named ids, on one line', () {
      write('README.md', '''
<!-- retired-model-ok: gpt-4o, dall-e-2 -->
gpt-4o dall-e-2 whisper-1
gpt-4o
whisper-1 <!-- retired-model-ok: whisper-1 -->
whisper-1
<!-- retired-model-ok: dall-e-2 --> dall-e-2
dall-e-2
''');
      expect(
        [for (final problem in find()) problem.split(' (').first],
        [
          'README.md:2: whisper-1',
          'README.md:3: gpt-4o',
          'README.md:5: whisper-1',
          'README.md:7: dall-e-2',
        ],
      );
    });

    test(
      'exception comments work without spaces before closing markers or with trailing punctuation',
      () {
        write('README.md', '''
<!-- retired-model-ok: dall-e-2-->
dall-e-2
/* retired-model-ok: gpt-4o*/
gpt-4o
// retired-model-ok: whisper-1.
whisper-1
''');
        expect(find(), isEmpty);
      },
    );

    test('includes retired Groq, OpenAI and Gemini 1.5 ids', () {
      write('README.md', '''
llama3-groq-70b-8192-tool-use-preview
llama3-groq-8b-8192-tool-use-preview
babbage-002
davinci-002
ft-o4-mini-2025-04-16
gemini-1.5-flash
gemini-1.5-pro
''');
      expect(
        [for (final problem in find()) problem.split(' ')[1]],
        [
          'llama3-groq-70b-8192-tool-use-preview',
          'llama3-groq-8b-8192-tool-use-preview',
          'babbage-002',
          'davinci-002',
          'ft-o4-mini-2025-04-16',
          'gemini-1.5-flash',
          'gemini-1.5-pro',
        ],
      );
    });

    test('an exception works inside a dartdoc comment', () {
      write('packages/ai_sdk_x/lib/x.dart', '''
/// <!-- retired-model-ok: whisper-1 -->
/// OpenAI retires `whisper-1` on February 26, 2027.
/// Do not use `whisper-1`.
''');
      expect(find().single, startsWith('packages/ai_sdk_x/lib/x.dart:3:'));
    });

    test('skips a pending folder', () {
      write('packages/ai_sdk_x/lib/x.dart', '/// whisper-1');
      expect(find(pending: ['packages/ai_sdk_x/lib/']), isEmpty);
      expect(find(), hasLength(1));
    });
  });
}
