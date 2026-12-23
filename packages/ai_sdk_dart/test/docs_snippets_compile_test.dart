@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'docs_snippet_preludes.dart';

/// Analyzes every `dart` block of the READMEs, as a reader would paste it.
/// Nothing is copied here, so a snippet cannot drift.
void main() {
  final root = Directory('packages').existsSync()
      ? Directory.current.absolute
      : Directory('../..').absolute;
  final documents = [
    'README.md',
    for (final package in Directory(
      '${root.path}/packages',
    ).listSync().whereType<Directory>())
      if (package.uri.pathSegments.reversed.skip(1).first case final name
          when name != 'ai_sdk_dart') // a link to the root README
        'packages/$name/README.md',
    for (final package in Directory(
      '${root.path}/packages',
    ).listSync().whereType<Directory>())
      if (Directory('${package.path}/skills') case final skills
          when skills.existsSync())
        for (final skill in skills.listSync().whereType<Directory>())
          '${skill.path}/SKILL.md'.substring(root.path.length + 1),
    // The other example pages show members without their class.
    for (final name in ['anthropic', 'google', 'mcp', 'openai'])
      'packages/ai_sdk_$name/example/example.md',
  ]..sort();

  Directory? temp;
  late String packages;
  late bool hasMaterialUi;
  final errors = <String, List<String>>{};
  final snippetCounts = <String, int>{};

  setUpAll(() async {
    final dir = Directory(
      Directory.systemTemp
          .createTempSync('readme-snippets-')
          .resolveSymbolicLinksSync(),
    );
    temp = dir;
    final packageConfig = _writePackageConfig(root, dir);
    packages = packageConfig.path;
    hasMaterialUi = packageConfig.hasMaterialUi;
    final places = <String, String>{};
    for (final (index, document) in documents.indexed) {
      final folder = '${dir.path}/d$index';
      final prelude = (snippetPreludes[document] ?? '').split('\n');
      bool isImport(String line) => line.startsWith('import ');
      File('$folder/prelude.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          [
            ...prelude.where(isImport),
            ...prelude.where((line) => !isImport(line)),
          ].join('\n'),
        );
      places['$folder/prelude.dart'] = '$document:prelude';
      final imports = <String>{};
      final isSkill = document.endsWith('/SKILL.md');
      var count = 0;
      for (final snippet in _snippets(File('${root.path}/$document'))) {
        count++;
        final file = '$folder/line_${snippet.line}.dart';
        File(file).writeAsStringSync(
          _forToolchain(
            _toLibrary(snippet.code, isSkill ? <String>{} : imports),
            hasMaterialUi: hasMaterialUi,
          ),
        );
        places[file] = '$document:${snippet.line}';
      }
      snippetCounts[document] = count;
    }
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', dir.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final parsed = _parseAnalyzerOutput(
      '${result.stdout}\n${result.stderr}',
      places,
    );
    errors.addAll(parsed.byDocument);
    expect(parsed.unmapped, isEmpty, reason: 'Errors outside mapped snippets');
    // Without this, an analyzer that did not start or crashed would pass.
    expect(
      result.exitCode == 0 || parsed.sawDiagnostic,
      isTrue,
      reason:
          'Analyzer exited ${result.exitCode} without diagnostics:\n'
          '${result.stdout}\n${result.stderr}',
    );
  });
  tearDownAll(() {
    final dir = temp;
    if (dir != null && dir.existsSync()) dir.deleteSync(recursive: true);
  });

  for (final document in documents) {
    test('every Dart snippet in $document compiles', () {
      if (document.endsWith('/SKILL.md')) {
        expect(snippetCounts[document], greaterThan(0));
      }
      expect(errors[document] ?? const [], isEmpty);
    });
  }

  test('the analyzer reports a snippet that does not compile', () async {
    final folder = Directory('${temp!.path}/broken')..createSync();
    final file = '${folder.path}/snippet.dart';
    File(file).writeAsStringSync(
      _toLibrary('final result = await generateText(prompt: 1);', {}),
    );
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', folder.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final output = '${result.stdout}\n${result.stderr}';
    expect(result.exitCode, isNot(0));
    expect(output, contains('UNDEFINED_FUNCTION'));
    final parsed = _parseAnalyzerOutput(output, {file: 'broken.md:1'});
    expect(parsed.byDocument['broken.md'], isNotEmpty);
    expect(parsed.unmapped, isEmpty);
  });

  test('an inline four-backtick span does not swallow later snippets', () {
    const markdown = '''
```` ```chart ```` example that draws a chart.

```dart
final x = 1;
```
''';
    final found = _snippetsFromText(markdown, label: 'test.md').toList();
    expect(found, hasLength(1));
    expect(found.single.code, 'final x = 1;');
    expect(
      () => _snippetsFromText(
        '```dart\nfinal x = 1;\n',
        label: 'bad.md',
      ).toList(),
      throwsStateError,
    );
  });

  test('unmapped errors and non-diagnostic failures are not dropped', () {
    final unmapped = _parseAnalyzerOutput(
      'ERROR|COMPILE_TIME_ERROR|UNDEFINED_CLASS|/tmp/stub.dart|1|1|1|Oops',
      const {},
    );
    expect(unmapped.unmapped, hasLength(1));
    expect(unmapped.byDocument, isEmpty);

    final crash = _parseAnalyzerOutput('Unexpected analyzer crash', const {});
    expect(crash.sawDiagnostic, isFalse);
  });

  test('a URL literal does not hide the end of a statement', () {
    const snippet = '''
final provider = OllamaProvider(baseUrl: 'http://127.0.0.1:11434/api');
final next = 1;
''';
    expect(_chunks(snippet).toList(), [
      "final provider = OllamaProvider(baseUrl: 'http://127.0.0.1:11434/api');",
      'final next = 1;',
    ]);
  });

  test('material_ui snippets compile without material_ui', () async {
    final scratch = Directory(
      Directory.systemTemp
          .createTempSync('readme-snippets-legacy-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() {
      if (scratch.existsSync()) scratch.deleteSync(recursive: true);
    });
    final config = _writePackageConfig(root, scratch, dropMaterialUi: true);
    expect(config.hasMaterialUi, isFalse);
    final places = <String, String>{};
    var count = 0;
    for (final document in documents) {
      for (final snippet in _snippets(File('${root.path}/$document'))) {
        if (!snippet.code.contains('package:material_ui/material_ui.dart')) {
          continue;
        }
        final file = '${scratch.path}/snippet_${count++}.dart';
        File(file).writeAsStringSync(
          _forToolchain(_toLibrary(snippet.code, {}), hasMaterialUi: false),
        );
        places[file] = '$document:${snippet.line}';
      }
    }
    expect(
      places.values.any((place) => place.startsWith('README.md:')),
      isTrue,
    );
    expect(places.values.any((place) => place.contains('/skills/')), isTrue);
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', scratch.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final parsed = _parseAnalyzerOutput(
      '${result.stdout}\n${result.stderr}',
      places,
    );
    expect(result.exitCode == 0 || parsed.sawDiagnostic, isTrue);
    expect(parsed.byDocument, isEmpty);
    expect(parsed.unmapped, isEmpty);
  });

  test('the start without a key prints what the README shows', () async {
    final readme = File('${root.path}/README.md').readAsStringSync();
    final start = readme.substring(readme.indexOf('## Start without a key'));
    String block(String language) =>
        RegExp('```$language\n(.*?)```', dotAll: true).firstMatch(start)![1]!;
    final script = File('${temp!.path}/start.dart')
      ..writeAsStringSync(block('dart'));
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--packages=$packages', script.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    expect(result.stderr, isEmpty);
    expect(result.stdout, block('text'));
  });
}

/// Lets files in [temp] import what the workspace at [root] can import.
({String path, bool hasMaterialUi}) _writePackageConfig(
  Directory root,
  Directory temp, {
  bool dropMaterialUi = false,
}) {
  final source = File('${root.path}/.dart_tool/package_config.json');
  final config = jsonDecode(source.readAsStringSync()) as Map<String, dynamic>;
  final packages = (config['packages'] as List).cast<Map<String, dynamic>>();
  if (dropMaterialUi) {
    packages.removeWhere((package) => package['name'] == 'material_ui');
  }
  for (final package in packages) {
    package['rootUri'] = '${source.uri.resolve(package['rootUri'] as String)}';
  }
  final hasMaterialUi = packages.any(
    (package) => package['name'] == 'material_ui',
  );
  for (final MapEntry(key: name, value: code) in stubPackages.entries) {
    final folder = '${temp.path}/stubs/$name';
    File('$folder/lib/$name.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(code);
    packages.add({
      'name': name,
      'rootUri': '${Directory(folder).uri}',
      'packageUri': 'lib/',
    });
  }
  final target = File('${temp.path}/.dart_tool/package_config.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(config));
  return (path: target.path, hasMaterialUi: hasMaterialUi);
}

/// The oldest Flutter that we support cannot resolve `material_ui`. Its new
/// apps import the old library, and the README tells their authors to.
String _forToolchain(String code, {required bool hasMaterialUi}) =>
    hasMaterialUi
    ? code
    : code.replaceAll(
        'package:material_ui/material_ui.dart',
        'package:flutter/material.dart',
      );

/// Parses `dart analyze --format=machine` output into document-keyed errors,
/// unmapped errors (such as broken stubs), and whether any diagnostic appeared.
({
  Map<String, List<String>> byDocument,
  List<String> unmapped,
  bool sawDiagnostic,
})
_parseAnalyzerOutput(String output, Map<String, String> places) {
  final byDocument = <String, List<String>>{};
  final unmapped = <String>[];
  var sawDiagnostic = false;
  // Severity, type, code, path, line, column, length, message.
  for (final line in output.split('\n')) {
    final fields = line.split('|');
    if (fields.length < 8) continue;
    final severity = fields[0];
    if (severity != 'ERROR' && severity != 'WARNING' && severity != 'INFO') {
      continue;
    }
    sawDiagnostic = true;
    if (severity != 'ERROR') continue;
    final path = fields[3];
    final place = places[path];
    final file = File(path);
    final lineNumber = int.tryParse(fields[4]) ?? 0;
    final excerpt = file.existsSync() && lineNumber > 0
        ? () {
            final lines = file.readAsLinesSync();
            return lineNumber <= lines.length
                ? '\n    ${lines[lineNumber - 1].trim()}'
                : '';
          }()
        : '';
    final message = '${place ?? path}: ${fields.skip(7).join('|')}$excerpt';
    if (place == null) {
      unmapped.add(message);
    } else {
      byDocument.putIfAbsent(place.split(':').first, () => []).add(message);
    }
  }
  return (
    byDocument: byDocument,
    unmapped: unmapped,
    sawDiagnostic: sawDiagnostic,
  );
}

/// The `dart` blocks of a Markdown [file], with the line each one starts on.
Iterable<({int line, String code})> _snippets(File file) =>
    _snippetsFromText(file.readAsStringSync(), label: file.path);

/// The `dart` blocks of Markdown [text], with the 1-based line each starts on.
Iterable<({int line, String code})> _snippetsFromText(
  String text, {
  required String label,
}) sync* {
  // CommonMark: the info string after backticks cannot contain backticks, so an
  // inline code span at line start (such as ```` ```chart ````) is not a fence.
  final fence = RegExp(r'^( *)(`{3,})([^`]*)$');
  String? closing;
  var indent = 0;
  var start = 0;
  var isDart = false;
  final code = <String>[];
  for (final (index, line) in text.split('\n').indexed) {
    if (closing == null) {
      if (fence.firstMatch(line) case final match?) {
        indent = match[1]!.length;
        closing = match[2]!;
        final info = match[3]!.trim();
        final language = info.isEmpty ? '' : info.split(RegExp(r'\s+')).first;
        isDart = language == 'dart';
        start = index + 2;
        code.clear();
      }
    } else if (_isClosingFence(line, closing)) {
      closing = null;
      if (isDart) yield (line: start, code: code.join('\n'));
    } else {
      code.add(line.length > indent ? line.substring(indent) : line.trim());
    }
  }
  if (closing != null) {
    throw StateError('Unclosed code fence at $label:${start - 1}');
  }
}

bool _isClosingFence(String line, String opening) {
  final trimmed = line.trim();
  return trimmed.length >= opening.length &&
      trimmed.startsWith(opening) &&
      trimmed.replaceAll('`', '').isEmpty;
}

final _type = RegExp(
  r'^((abstract|base|final|sealed|interface) )*'
  r'(class|enum|mixin|extension|typedef)\b',
);
final _function = RegExp(
  r'^(?!(await|return|final|const|var|late|throw|for|if|while|yield)\b)'
  r'[\w<>?,. ]+ \w+(<[^>]*>)?\(',
);
final _variable = RegExp(r'^(final|const|var|late)\b');
final _waits = RegExp(r'^[^{]*\bawait\b');

/// Makes a library of a snippet. Declarations stay at the top level, and
/// statements go into an async function, with the variables that follow them.
///
/// A complete program must bring all its imports. Any other snippet may use
/// the [imports] of the snippets before it.
String _toLibrary(String snippet, Set<String> imports) {
  final own = <String>[];
  final top = <String>[];
  final body = <String>[];
  for (final chunk in _chunks(snippet)) {
    final code = chunk
        .split('\n')
        .firstWhere(
          (line) => !line.startsWith(RegExp('//|@|\$')),
          orElse: () => '',
        );
    if (code.startsWith('import ')) {
      own.add(chunk);
    } else if (_type.hasMatch(code) ||
        _function.hasMatch(code) ||
        body.isEmpty && _variable.hasMatch(code) && !_waits.hasMatch(chunk)) {
      top.add(chunk);
    } else {
      body.add(chunk);
    }
  }
  // Umbrella `open_intelligent_ui` wraps `OpenUiView` from `open_intelligent_ui_core`,
  // so importing both in one snippet is ambiguous. Keep only the one most recently imported.
  const umbrella =
      "import 'package:open_intelligent_ui/open_intelligent_ui.dart';";
  const core =
      "import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';";
  if (own.contains(core)) imports.remove(umbrella);
  if (own.contains(umbrella)) imports.remove(core);
  imports.addAll(own);
  final isProgram = snippet.contains(
    RegExp(r'^((?:\w|<|>)+ )?main\(', multiLine: true),
  );
  return [
    if (isProgram) ...own else ...[...imports, "import 'prelude.dart';"],
    ...top,
    if (body.isNotEmpty) ...['Future<void> snippet() async {', ...body, '}'],
  ].join('\n');
}

/// Splits a snippet after each line that ends a declaration or a statement.
Iterable<String> _chunks(String snippet) sync* {
  final chunk = <String>[];
  for (final line in snippet.split('\n')) {
    chunk.add(line);
    final code = _stripLineComment(line).trimRight();
    final ends =
        code.isNotEmpty &&
        (code.startsWith(RegExp(r'[^ ]')) && code.endsWith(';') ||
            code == '}' ||
            !chunk.first.startsWith(' ') &&
                chunk.where((l) => l.isNotEmpty && !l.startsWith('//')).length >
                    1 &&
                code.endsWith(';') &&
                _isClosed(chunk));
    if (ends) {
      yield chunk.join('\n').trim();
      chunk.clear();
    }
  }
  if (chunk.join().trim().isNotEmpty) yield chunk.join('\n').trim();
}

/// Strips a trailing `//` comment without cutting string literals like URLs.
String _stripLineComment(String line) {
  String? quote;
  var escaped = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (quote != null) {
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == quote) {
        quote = null;
      }
      continue;
    }
    if (char == "'" || char == '"') {
      quote = char;
    } else if (char == '/' && i + 1 < line.length && line[i + 1] == '/') {
      return line.substring(0, i);
    }
  }
  return line;
}

/// Whether [lines] close every bracket that they open.
bool _isClosed(List<String> lines) {
  final code = lines.join('\n');
  int count(String brackets) => brackets
      .split('')
      .map((b) => b.allMatches(code).length)
      .fold(0, (a, b) => a + b);
  return count('([{') == count(')]}');
}
