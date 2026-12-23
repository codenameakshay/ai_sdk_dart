@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// What the snippets of the guides use from an earlier section of their page.
const _prelude = '''
import 'dart:typed_data';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
late GoogleGenerativeAIProvider gemini;
late LanguageModelV4 model;
late Uint8List photo;
''';

/// Analyzes the `dart` blocks of the pages in `docs/guides`.
///
/// A block with the info string `dart before` shows the code of another
/// package, which this repository does not depend on, so it is left out.
void main() {
  final root = Directory('packages').existsSync()
      ? Directory.current.absolute
      : Directory('../..').absolute;
  final guides = [
    for (final file in Directory(
      '${root.path}/docs/guides',
    ).listSync().whereType<File>())
      if (file.path.endsWith('.md')) file,
  ]..sort((a, b) => a.path.compareTo(b.path));

  late Directory temp;
  final errors = <String>[];
  var compiled = 0;

  setUpAll(() async {
    temp = Directory(
      Directory.systemTemp
          .createTempSync('guide-snippets-')
          .resolveSymbolicLinksSync(),
    );
    _writePackageConfig(root, temp);
    for (final guide in guides) {
      final name = guide.uri.pathSegments.last.replaceAll('.md', '');
      final folder = Directory('${temp.path}/$name')..createSync();
      File('${folder.path}/prelude.dart').writeAsStringSync(_prelude);
      final imports = <String>{};
      for (final (:line, :info, :code) in _codeBlocks(
        guide.readAsStringSync(),
      )) {
        if (info != 'dart') continue;
        compiled++;
        File(
          '${folder.path}/line_$line.dart',
        ).writeAsStringSync(_toLibrary(code, imports));
      }
    }
    // Not a guide: proves that the analyzer ran and reports errors.
    File('${temp.path}/broken.dart').writeAsStringSync('int x = undefined;');

    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', temp.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    errors.addAll(
      '${result.stdout}\n${result.stderr}'
          .split('\n')
          .where((line) => line.startsWith('ERROR|')),
    );
  });
  tearDownAll(() => temp.deleteSync(recursive: true));

  test('every Dart snippet in the guides compiles', () {
    expect(compiled, isPositive);
    expect(errors.where((error) => !error.contains('broken.dart')), isEmpty);
  });

  test('a snippet that does not compile is reported', () {
    expect(
      errors.where((error) => error.contains('broken.dart')),
      hasLength(1),
    );
  });

  test('every code block in the guides says what it is', () {
    for (final guide in guides) {
      for (final (:line, :info, code: _) in _codeBlocks(
        guide.readAsStringSync(),
      )) {
        expect(
          info,
          isIn(['dart', 'dart before', 'sh', 'text']),
          reason: '${guide.path}:$line',
        );
      }
    }
  });
}

/// The fenced code blocks of [markdown], with the line that each starts on.
Iterable<({int line, String info, String code})> _codeBlocks(
  String markdown,
) sync* {
  final fences = RegExp(
    r'^```([^`\n]*)\n(.*?)^```$',
    multiLine: true,
    dotAll: true,
  );
  for (final match in fences.allMatches(markdown)) {
    yield (
      line: '\n'.allMatches(markdown.substring(0, match.start)).length + 2,
      info: match[1]!.trim(),
      code: match[2]!,
    );
  }
}

/// Makes a library of a snippet. A program brings its own imports. Any other
/// snippet may use the [imports] of the ones before it on its page, and its
/// statements go into an async function.
String _toLibrary(String code, Set<String> imports) {
  final lines = code.split('\n');
  final own = lines.where((line) => line.startsWith('import '));
  final rest = lines.where((line) => !line.startsWith('import ')).join('\n');
  if (rest.contains(' main() ')) return code;
  imports.addAll(own);
  return [
    ...imports,
    "import 'prelude.dart';",
    'Future<void> snippet() async {',
    rest,
    '}',
  ].join('\n');
}

/// Lets files in [temp] import what the workspace at [root] can import.
void _writePackageConfig(Directory root, Directory temp) {
  final source = File('${root.path}/.dart_tool/package_config.json');
  final config = jsonDecode(source.readAsStringSync()) as Map<String, dynamic>;
  for (final package in (config['packages'] as List).cast<Map>()) {
    package['rootUri'] = '${source.uri.resolve(package['rootUri'] as String)}';
  }
  File('${temp.path}/.dart_tool/package_config.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(config));
}
