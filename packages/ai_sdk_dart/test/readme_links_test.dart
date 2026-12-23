import 'dart:io';

import 'package:test/test.dart';

/// pub.dev resolves a relative link against the wrong folder, and nothing else
/// notices when a page moves.
void main() {
  final root = Directory('packages').existsSync() ? '' : '../../';
  final packages = [
    for (final folder in Directory('${root}packages').listSync())
      folder.uri.pathSegments.reversed.skip(1).first,
  ]..sort();
  final link = RegExp(r'\]\(([^)\s]+)\)|(?:src|href)="([^"]+)"');
  final code = RegExp(r'^( *)```.*?^\1```', multiLine: true, dotAll: true);
  final repository = RegExp(
    r'^https://(?:github\.com/codenameakshay/ai_sdk_dart/(?:blob|tree)/main'
    r'|raw\.githubusercontent\.com/codenameakshay/ai_sdk_dart/main)/([^#]+)',
  );
  final pubDev = RegExp(r'^https://pub\.dev/packages/([a-z_]+)(#.+)?$');

  Set<String> headings(String page) => {
    for (final heading in RegExp(
      r'^#+ (.*)$',
      multiLine: true,
    ).allMatches(page.replaceAll(code, '')))
      '#${heading[1]!.toLowerCase().replaceAll(RegExp(r'[^\w\- ]'), '').replaceAll(' ', '-')}',
  };

  for (final path in [
    'README.md',
    for (final name in packages) 'packages/$name/README.md',
  ]) {
    test('every link in $path leads somewhere', () {
      final page = File('$root$path').readAsStringSync();
      for (final match in link.allMatches(page.replaceAll(code, ''))) {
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

  test('the root README links every package', () {
    final page = File('${root}README.md').readAsStringSync();
    for (final name in packages) {
      expect(page, matches('/$name\\)'), reason: name);
    }
  });
}
