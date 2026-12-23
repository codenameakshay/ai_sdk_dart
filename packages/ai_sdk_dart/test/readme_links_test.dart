import 'dart:io';

import 'package:test/test.dart';

/// pub.dev resolves a relative link against the wrong folder, and nothing else
/// notices when a page moves.
void main() {
  final root = Directory('packages').existsSync() ? '' : '../../';
  final packages = [
    for (final folder in Directory(
      '${root}packages',
    ).listSync().whereType<Directory>())
      folder.uri.pathSegments.reversed.skip(1).first,
  ]..sort();
  final link = RegExp(r'\]\(([^)\s]+)\)|(?:src|href)="([^"]+)"');
  final repository = RegExp(
    r'^https://(?:github\.com/codenameakshay/ai_sdk_dart/(?:blob|tree)/main'
    r'|raw\.githubusercontent\.com/codenameakshay/ai_sdk_dart/main)/([^#]+)',
  );
  final pubDev = RegExp(r'^https://pub\.dev/packages/([a-z_]+)(#.+)?$');

  Set<String> headings(String page) => {
    for (final heading in RegExp(
      r'^#+ (.*)$',
      multiLine: true,
    ).allMatches(_stripFencedCode(page)))
      '#${heading[1]!.toLowerCase().replaceAll(RegExp(r'[^\w\- ]'), '').replaceAll(' ', '-')}',
  };

  for (final path in [
    'README.md',
    for (final name in packages) 'packages/$name/README.md',
    for (final name in packages)
      if (File('${root}packages/$name/example/example.md').existsSync())
        'packages/$name/example/example.md',
  ]) {
    test('every link in $path leads somewhere', () {
      final page = File('$root$path').readAsStringSync();
      for (final match in link.allMatches(_stripFencedCode(page))) {
        final target = (match[1] ?? match[2])!;
        if (target.startsWith('#')) {
          expect(headings(page), contains(target));
          continue;
        }
        expect(target, startsWith('https://'));
        final file = switch (repository.firstMatch(target)?[1]) {
          final path? => path,
          null => switch (pubDev.firstMatch(target)?[1]) {
            // Our own packages only. The others are not in this repository.
            final name?
                when name.startsWith(RegExp('ai_sdk_|open_intelligent_ui')) =>
              'packages/$name/README.md',
            _ => null,
          },
        };
        if (file == null) continue;
        expect(
          FileSystemEntity.typeSync('$root$file'),
          isNot(FileSystemEntityType.notFound),
          reason: target,
        );
        final anchor = Uri.parse(target).fragment;
        if (anchor.isEmpty) continue;
        expect(
          headings(File('$root$file').readAsStringSync()),
          contains('#$anchor'),
          reason: target,
        );
      }
    });
  }

  test('fenced code stripping handles inline and four-backtick fences', () {
    const page = '''
```` ```chart ```` inline code at line start.

```dart
// [ignored](relative.md)
```

````markdown
```chart
[also ignored](relative2.md)
```
````

[checked](https://example.com)
''';
    final stripped = _stripFencedCode(page);
    expect(stripped, contains('[checked](https://example.com)'));
    expect(stripped, isNot(contains('relative.md')));
    expect(stripped, isNot(contains('relative2.md')));
  });

  test('the root README links every package', () {
    final page = File('${root}README.md').readAsStringSync();
    for (final name in packages) {
      expect(page, matches('/$name\\)'), reason: name);
    }
  });
}

/// Removes fenced code blocks while ignoring inline code spans at line start.
String _stripFencedCode(String markdown) {
  final opening = RegExp(r'^( *)(`{3,})([^`]*)$');
  final kept = <String>[];
  String? closing;
  for (final line in markdown.split('\n')) {
    if (closing == null) {
      if (opening.firstMatch(line) case final match?) {
        closing = match[2]!;
        continue;
      }
      kept.add(line);
    } else {
      final trimmed = line.trim();
      if (trimmed.length >= closing.length &&
          trimmed.startsWith(closing) &&
          trimmed.replaceAll('`', '').isEmpty) {
        closing = null;
      }
    }
  }
  if (closing != null) {
    throw StateError('Unclosed code fence in Markdown.');
  }
  return kept.join('\n');
}
