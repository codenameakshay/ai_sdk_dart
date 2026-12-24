@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:test/test.dart';

/// Fails when a user of ai_sdk_dart needs a type of ai_sdk_provider that
/// ai_sdk_dart does not export, and would need a second import.
void main() {
  late Map<String, dynamic> report;
  late String root;

  setUpAll(() async {
    root = Directory('packages').existsSync()
        ? Directory.current.absolute.path
        : Directory('../..').absolute.path;
    final folder = Directory.systemTemp.createTempSync('exported-types-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final script = File(
      '$root/packages/ai_sdk_dart/test/fixtures/exported_types.dart.txt',
    ).copySync('${folder.path}/exported_types.dart');
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=$root/.dart_tool/package_config.json',
      script.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    report = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  });

  const add =
      'Add these to the export of ai_sdk_provider in lib/ai_sdk_dart.dart. '
      'Each is followed by what names it.';

  test('every provider type in a public signature is exported', () {
    expect(report['signatures'], isEmpty, reason: add);
  });

  test('what the constructor of a message part takes is exported', () {
    expect(report['parts'], isEmpty, reason: add);
  });

  test('every case of an exported sealed type is exported', () {
    expect(report['cases'], isEmpty, reason: add);
  });

  test('every enum of an exported type is exported', () {
    expect(report['enums'], isEmpty, reason: add);
  });

  test('every provider type in a typedef is exported', () {
    final missing = RegExp('\\b(${(report['missing'] as List).join('|')})\\b');
    final typedefs = RegExp(r'^typedef [^;]*;', multiLine: true);
    final found = [
      for (final file in Directory(
        '$root/packages/ai_sdk_dart/lib',
      ).listSync(recursive: true).whereType<File>())
        for (final match in typedefs.allMatches(file.readAsStringSync()))
          match[0]!,
    ];
    expect(found, contains(contains('ToolApprovalPolicySelector')));
    expect(found.where(missing.hasMatch), isEmpty, reason: add);
  });

  test('the check sees the types it is about', () {
    // A parameter, a field and a type argument.
    expect(
      report['seen'],
      containsAll([
        'LanguageModelV4',
        'LanguageModelV4Usage',
        'LanguageModelV4ToolApprovalRequestPart',
        'LanguageModelV4FinishReason',
      ]),
    );
  });

  test('an image can be sent with one import', () {
    final message = ModelMessage.parts(
      role: ModelMessageRole.user,
      parts: [
        const LanguageModelV4TextPart(text: 'What is this?'),
        LanguageModelV4ImagePart(
          image: DataContentUrl(Uri.parse('https://example.com/a.png')),
        ),
      ],
    );
    expect(message.text, 'What is this?');
  });

  test('the role of a message can be read with one import', () {
    const message = LanguageModelV4Message(
      role: LanguageModelV4Role.tool,
      content: [],
    );
    expect(message.role == LanguageModelV4Role.tool, isTrue);
  });

  test('tool results and approvals can be read with one import', () {
    const LanguageModelV4ToolResultOutput output = ToolResultOutputText('x');
    expect(switch (output) {
      ToolResultOutputText(:final text) => text,
      ToolResultOutputErrorText(:final text) => text,
      ToolResultOutputJson(:final value) => '$value',
      ToolResultOutputErrorJson(:final value) => '$value',
      ToolResultOutputExecutionDenied(:final reason) => reason,
      ToolResultOutputContent(:final parts) => '$parts',
    }, 'x');
  });
}
