import 'dart:io';

import 'package:test/test.dart';

/// Checks what `dart run skills@ get` needs from a skill.
/// `docs_snippets_compile_test.dart` compiles the snippets.
void main() {
  final root = Directory('packages').existsSync() ? '' : '../../';
  final skills = [
    for (final package in Directory(
      '${root}packages',
    ).listSync().whereType<Directory>())
      if (Directory('${package.path}/skills') case final folder
          when folder.existsSync())
        for (final skill in folder.listSync().whereType<Directory>())
          (
            package: _name(package.uri),
            name: _name(skill.uri),
            file: File('${skill.path}/SKILL.md'),
          ),
  ];

  test('packages ship skills', () => expect(skills, isNotEmpty));

  for (final skill in skills) {
    group(skill.name, () {
      final text = skill.file.readAsStringSync();

      test('is named so that the skills tool installs it', () {
        // The tool skips a skill whose folder does not start with the package,
        // and agentskills.io allows no underscore.
        expect(
          skill.name,
          startsWith('${skill.package.replaceAll('_', '-')}-'),
        );
        expect(skill.name, matches(r'^[a-z0-9]+(-[a-z0-9]+)+$'));
        final frontmatter = RegExp(
          r'^---\nname: (.+)\ndescription: >-\n((?:  .+\n)+)---\n',
        ).firstMatch(text);
        expect(frontmatter, isNotNull, reason: 'name and description first');
        expect(frontmatter![1], skill.name);
        expect(skill.name.length, lessThanOrEqualTo(64));
        expect(frontmatter[2]!.length, lessThanOrEqualTo(1024));
      });

      test('names only packages that exist', () {
        final names = RegExp(
          r'\b(?:ai_sdk_|open_intelligent_ui)\w*',
        ).allMatches(text).map((match) => match[0]!).toSet();
        // `ai_sdk_*` stands for all of them.
        for (final name in names.where((name) => name != 'ai_sdk_')) {
          expect(
            File('${root}packages/$name/pubspec.yaml').existsSync(),
            isTrue,
            reason: name,
          );
        }
      });
    });
  }
}

String _name(Uri folder) =>
    folder.pathSegments.lastWhere((segment) => segment.isNotEmpty);
