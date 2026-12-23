import 'dart:io';

import 'package:test/test.dart';

/// Checks what `dart run skills@ get` needs from a skill.
/// `docs_snippets_compile_test.dart` compiles the snippets.
void main() {
  final root = Directory('packages').existsSync() ? '' : '../../';
  final skillRoots = [
    for (final package in Directory(
      '${root}packages',
    ).listSync().whereType<Directory>())
      if (Directory('${package.path}/skills') case final folder
          when folder.existsSync())
        (package: _name(package.uri), folder: folder),
  ];
  final skills = [
    for (final entry in skillRoots)
      for (final skill in entry.folder.listSync().whereType<Directory>())
        (
          package: entry.package,
          name: _name(skill.uri),
          file: File('${skill.path}/SKILL.md'),
        ),
  ];

  test('packages ship the expected skills in clean directories', () {
    expect(
      skills.map((skill) => (skill.package, skill.name)),
      containsAll([
        ('ai_sdk_dart', 'ai-sdk-dart-basics'),
        ('ai_sdk_flutter_ui', 'ai-sdk-flutter-ui-chat'),
      ]),
    );
    for (final entry in skillRoots) {
      final children = entry.folder.listSync();
      expect(children, isNotEmpty, reason: entry.folder.path);
      for (final child in children) {
        expect(child, isA<Directory>(), reason: child.path);
      }
    }
  });

  for (final skill in skills) {
    group(skill.name, () {
      test('is named and structured so that the skills tool installs it', () {
        expect(skill.file.existsSync(), isTrue, reason: skill.file.path);
        final text = skill.file.readAsStringSync();
        expect(
          _validateSkill(package: skill.package, name: skill.name, text: text),
          isEmpty,
        );
      });

      test('names only packages that exist', () {
        final text = skill.file.readAsStringSync();
        final names = RegExp(
          r'\b(?:ai_sdk_|open_intelligent_ui)\w*\*?',
        ).allMatches(text).map((match) => match[0]!).toSet();
        // `ai_sdk_*` stands for all of them.
        for (final name in names.where((name) => name != 'ai_sdk_*')) {
          expect(
            File('${root}packages/$name/pubspec.yaml').existsSync(),
            isTrue,
            reason: name,
          );
        }
      });
    });
  }

  test('validator rejects broken skill names and frontmatter', () {
    String doc(String name, String desc, [String body = '# Title\n']) =>
        '---\nname: $name\ndescription: >-\n  $desc\n---\n$body';
    for (final (name, text) in [
      ('ai-sdk-darts-basics', doc('ai-sdk-darts-basics', 'Ok.')),
      ('ai_sdk_dart-basics', doc('ai_sdk_dart-basics', 'Ok.')),
      ('ai-sdk-dart-basics', doc('ai-sdk-dart-other', 'Ok.')),
      ('ai-sdk-dart-basics', doc('ai-sdk-dart-basics', ' ')),
      ('ai-sdk-dart-basics', doc('ai-sdk-dart-basics', 'Ok.', '  \n')),
      ('ai-sdk-dart-basics', '# No frontmatter\n'),
    ]) {
      expect(
        _validateSkill(package: 'ai_sdk_dart', name: name, text: text),
        isNotEmpty,
        reason: name,
      );
    }
  });
}

List<String> _validateSkill({
  required String package,
  required String name,
  required String text,
}) {
  final prefix = package.replaceAll('_', '-');
  final frontmatter = RegExp(
    r'^---\nname: (.+)\ndescription: >-\n((?:  .+\n)+)---\n',
  ).firstMatch(text);
  final description = frontmatter?[2]?.trim().replaceAll(RegExp(r'\s+'), ' ');
  return [
    // The tool skips a skill whose folder does not match the package prefix,
    // and agentskills.io allows no underscore.
    if (name != prefix && !name.startsWith('$prefix-')) 'prefix: $name',
    if (!RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$').hasMatch(name)) 'chars: $name',
    if (name.length > 64) 'name too long: $name',
    if (frontmatter == null) 'missing frontmatter',
    if (frontmatter != null && frontmatter[1] != name)
      'name mismatch: ${frontmatter[1]} != $name',
    if (description != null && description.isEmpty) 'empty description',
    if (description != null && description.length > 1024)
      'description too long',
    if (frontmatter != null && text.substring(frontmatter.end).trim().isEmpty)
      'empty body',
  ];
}

String _name(Uri folder) =>
    folder.pathSegments.lastWhere((segment) => segment.isNotEmpty);
