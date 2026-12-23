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
    for (final package in Directory('${root.path}/packages').listSync())
      if (package.uri.pathSegments.reversed.skip(1).first case final name
          when name != 'ai_sdk_dart') // a link to the root README
        'packages/$name/README.md',
    // The other example pages show members without their class.
    for (final name in ['anthropic', 'google', 'mcp', 'openai'])
      'packages/ai_sdk_$name/example/example.md',
  ]..sort();

  late Directory temp;
  late String packages;
  final errors = <String, List<String>>{};

  setUpAll(() async {
    temp = Directory(
      Directory.systemTemp
          .createTempSync('readme-snippets-')
          .resolveSymbolicLinksSync(),
    );
    packages = _writePackageConfig(root, temp);
    final places = <String, String>{};
    for (final (index, document) in documents.indexed) {
      final folder = '${temp.path}/d$index';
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
      for (final snippet in _snippets(File('${root.path}/$document'))) {
        final file = '$folder/line_${snippet.line}.dart';
        File(file).writeAsStringSync(
          _forToolchain(_toLibrary(snippet.code, imports), packages),
        );
        places[file] = '$document:${snippet.line}';
      }
    }
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['analyze', '--format=machine', temp.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    // Severity, type, code, path, line, column, length, message.
    for (final line in '${result.stdout}\n${result.stderr}'.split('\n')) {
      final fields = line.split('|');
      if (fields.length < 8 || fields[0] != 'ERROR') continue;
      final place = places[fields[3]] ?? fields[3];
      final source = File(fields[3]).readAsLinesSync();
      errors
          .putIfAbsent(place.split(':').first, () => [])
          .add(
            '$place: ${fields.skip(7).join('|')}\n'
            '    ${source[int.parse(fields[4]) - 1].trim()}',
          );
    }
    // Without this, an analyzer that did not start would pass every test.
    expect(
      result.exitCode == 0 || errors.isNotEmpty || result.stdout != '',
      isTrue,
      reason: '${result.stderr}',
    );
  });
  tearDownAll(() => temp.deleteSync(recursive: true));

  for (final document in documents) {
    test('every Dart snippet in $document compiles', () {
      expect(errors[document] ?? const [], isEmpty);
    });
  }

  test('the analyzer reports a snippet that does not compile', () async {
    final folder = Directory('${temp.path}/broken')..createSync();
    File('${folder.path}/snippet.dart').writeAsStringSync(
      _toLibrary('final result = await generateText(prompt: 1);', {}),
    );
    final result = await Process.run(Platform.resolvedExecutable, [
      'analyze',
      '--format=machine',
      folder.path,
    ]);
    expect(result.exitCode, isNot(0));
    expect('${result.stdout}', contains('UNDEFINED_FUNCTION'));
  });

  test('the start without a key prints what the README shows', () async {
    final readme = File('${root.path}/README.md').readAsStringSync();
    final start = readme.substring(readme.indexOf('## Start without a key'));
    String block(String language) =>
        RegExp('```$language\n(.*?)```', dotAll: true).firstMatch(start)![1]!;
    final script = File('${temp.path}/start.dart')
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
String _writePackageConfig(Directory root, Directory temp) {
  final source = File('${root.path}/.dart_tool/package_config.json');
  final config = jsonDecode(source.readAsStringSync()) as Map<String, dynamic>;
  for (final package in (config['packages'] as List).cast<Map>()) {
    package['rootUri'] = '${source.uri.resolve(package['rootUri'] as String)}';
  }
  for (final MapEntry(key: name, value: code) in stubPackages.entries) {
    final folder = '${temp.path}/stubs/$name';
    File('$folder/lib/$name.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(code);
    (config['packages'] as List).add({
      'name': name,
      'rootUri': '${Directory(folder).uri}',
      'packageUri': 'lib/',
    });
  }
  final target = File('${temp.path}/.dart_tool/package_config.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(config));
  return target.path;
}

/// The oldest Flutter that we support cannot resolve `material_ui`. Its new
/// apps import the old library, and the README tells their authors to.
String _forToolchain(String code, String packages) =>
    File(packages).readAsStringSync().contains('"material_ui"')
    ? code
    : code.replaceAll(
        'package:material_ui/material_ui.dart',
        'package:flutter/material.dart',
      );

/// The `dart` blocks of a Markdown [file], with the line each one starts on.
Iterable<({int line, String code})> _snippets(File file) sync* {
  final fence = RegExp(r'^( *)(```+)(\w*)');
  String? closing;
  var indent = 0;
  var start = 0;
  var isDart = false;
  final code = <String>[];
  for (final (index, line) in file.readAsLinesSync().indexed) {
    if (closing == null) {
      if (fence.firstMatch(line) case final match?) {
        indent = match[1]!.length;
        closing = match[2]!;
        isDart = match[3] == 'dart';
        start = index + 2;
        code.clear();
      }
    } else if (line.trim() == closing) {
      closing = null;
      if (isDart) yield (line: start, code: code.join('\n'));
    } else {
      code.add(line.length > indent ? line.substring(indent) : line.trim());
    }
  }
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
  imports.addAll(own);
  final isProgram = snippet.contains(
    RegExp(r'^(\w|<|>)+ main\(', multiLine: true),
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
    final code = line.replaceFirst(RegExp(r'\s*//.*$'), '');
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

/// Whether [lines] close every bracket that they open.
bool _isClosed(List<String> lines) {
  final code = lines.join('\n');
  int count(String brackets) => brackets
      .split('')
      .map((b) => b.allMatches(code).length)
      .fold(0, (a, b) => a + b);
  return count('([{') == count(')]}');
}
