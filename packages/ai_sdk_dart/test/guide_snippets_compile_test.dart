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

/// Not a guide: a page with mistakes that the checks below must report.
const _brokenPage = '''
```dart
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
int wrongType = 'text';
```
```dart
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
final imported = ProviderCapabilityLifecycle.values;
```
```dart
final notImported = ProviderCapabilityLifecycle.values;
```
- In a list:
  ```dart
  int indented = 'text';
  ```
''';

/// Analyzes the `dart` blocks of the pages in `docs/guides`, and of
/// `docs/material-ui.md`.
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
    File('${root.path}/docs/material-ui.md'),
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
    final pages = {
      for (final guide in guides)
        guide.uri.pathSegments.last.replaceAll('.md', ''): guide
            .readAsStringSync(),
      'broken_page': _brokenPage,
    };
    for (final MapEntry(key: name, value: markdown) in pages.entries) {
      final folder = Directory('${temp.path}/$name')..createSync();
      File('${folder.path}/prelude.dart').writeAsStringSync(_prelude);
      final setup = <String>{};
      for (final (:line, :info, :code) in _codeBlocks(markdown)) {
        if (info != 'dart') continue;
        if (name != 'broken_page') compiled++;
        File(
          '${folder.path}/line_$line.dart',
        ).writeAsStringSync(_toLibrary(code, setup));
      }
    }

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
    expect(errors.where((error) => !error.contains('broken_page')), isEmpty);
  });

  Iterable<String> errorsAt(int line) =>
      errors.where((error) => error.contains('broken_page/line_$line.dart'));

  test('a snippet that does not compile is reported', () {
    expect(errorsAt(2), hasLength(1));
  });

  test('a snippet that needs the import of an unrelated one is reported', () {
    expect(errorsAt(6), isEmpty);
    expect(errorsAt(10), hasLength(1));
  });

  test('an indented snippet that does not compile is reported', () {
    expect(errorsAt(14), hasLength(1));
  });

  test('every code block in the guides says what it is', () {
    for (final guide in guides) {
      final markdown = guide.readAsStringSync();
      final blocks = _codeBlocks(markdown).toList();
      for (final (:line, :info, code: _) in blocks) {
        expect(
          info,
          isIn(['dart', 'dart before', 'sh', 'text']),
          reason: '${guide.path}:$line',
        );
      }
      // A fence that belongs to no block would leave its code unchecked.
      expect(
        RegExp(r'^\s*(```|~~~)', multiLine: true).allMatches(markdown),
        hasLength(blocks.length * 2),
        reason: guide.path,
      );
    }
  });
}

/// The fenced code blocks of [markdown], with the line that each starts on.
Iterable<({int line, String info, String code})> _codeBlocks(
  String markdown,
) sync* {
  final fences = RegExp(
    r'^ *```([^`\n]*)\n(.*?)^ *``` *$',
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

/// Makes a library of a snippet. A program or class brings its own imports. Any other
/// snippet has its own and the ones of its page's [setup], which are the
/// imports of the snippets that import `ai_sdk_dart`. Its statements go into an
/// async function.
String _toLibrary(String code, Set<String> setup) {
  final lines = code.split('\n');
  bool isImport(String line) => line.trimLeft().startsWith('import ');
  final own = lines.where(isImport);
  final rest = lines.where((line) => !isImport(line)).join('\n');
  if (rest.contains(' main() ') || rest.contains('\nclass ')) return code;
  if (own.any((line) => line.contains('package:ai_sdk_dart/'))) {
    setup.addAll(own);
  }
  return [
    ...{...setup, ...own},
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
