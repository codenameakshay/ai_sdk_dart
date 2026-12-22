import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'analyze.dart';

Map<String, Object?> _diagnostic(
  String message, {
  String code = 'deprecated_member_use',
  String severity = 'INFO',
  String? advice,
}) => {
  'code': code,
  'severity': severity,
  'type': 'HINT',
  'location': {
    'file': '/repo/a.dart',
    'range': {
      'start': {'offset': 0, 'line': 3, 'column': 1},
      'end': {'offset': 39, 'line': 3, 'column': 40},
    },
  },
  'problemMessage': message,
  'correctionMessage': ?advice,
};

String _report(List<Object?> diagnostics) =>
    jsonEncode({'version': 1, 'diagnostics': diagnostics});

String _libraryMessage(String uri) =>
    "'$uri' is deprecated and shouldn't be used. Use another package instead.";

void main() {
  final material = _diagnostic(
    _libraryMessage('package:flutter/material.dart'),
  );
  final cupertino = _diagnostic(
    _libraryMessage('package:flutter/cupertino.dart'),
  );

  test('accepts the Material and Cupertino library deprecations', () {
    final result = checkAnalysis(_report([material, cupertino, material]), 1);
    expect(result.accepted, 3);
    expect(result.others, isEmpty);
  });

  test('accepts an analysis with no diagnostics', () {
    final result = checkAnalysis(_report([]), 0);
    expect(result.accepted, 0);
    expect(result.others, isEmpty);
  });

  for (final (name, exitCode, diagnostic) in [
    (
      'the deprecation of another library',
      1,
      _diagnostic(_libraryMessage('package:flutter/widgets.dart')),
    ),
    (
      'the deprecation of a library with a longer name',
      1,
      _diagnostic(_libraryMessage('package:flutter/material.dart.dart')),
    ),
    (
      'a deprecated member whose advice names the Material library',
      1,
      _diagnostic(
        "'Old' is deprecated and shouldn't be used. "
        "Use 'package:flutter/material.dart' is deprecated instead.",
      ),
    ),
    (
      'another diagnostic code about the Material library',
      1,
      _diagnostic(
        _libraryMessage('package:flutter/material.dart'),
        code: 'unused_import',
      ),
    ),
    (
      'the Material deprecation raised to a warning',
      2,
      _diagnostic(
        _libraryMessage('package:flutter/material.dart'),
        severity: 'WARNING',
      ),
    ),
    (
      'an error',
      3,
      _diagnostic('Broken.', code: 'invalid_assignment', severity: 'ERROR'),
    ),
  ]) {
    test('reports $name beside accepted deprecations', () {
      final result = checkAnalysis(_report([material, diagnostic]), exitCode);
      expect(result.accepted, 1);
      expect(result.others.single, contains('/repo/a.dart:3:1'));
    });
  }

  test('reports the advice of a diagnostic', () {
    final result = checkAnalysis(
      _report([_diagnostic("'old' is deprecated.", advice: 'Try new.')]),
      1,
    );
    expect(result.others.single, contains("'old' is deprecated. Try new."));
  });

  for (final (name, stdout, exitCode) in [
    ('empty output', '', 0),
    (
      'the output of a crashed analysis server',
      'Please report this at dartbug.com.\n',
      4,
    ),
    ('a truncated report', '{"version":1,"diagnostics":[', 1),
    ('another report version', '{"version":2,"diagnostics":[]}', 0),
    ('a report without diagnostics', '{"version":1}', 0),
    ('a diagnostic of an unknown shape', _report([{}]), 1),
    (
      'an unknown severity',
      _report([_diagnostic('New.', severity: 'NOTICE')]),
      1,
    ),
    ('a failed run that lists no diagnostics', _report([]), 1),
    ('a failed run that lists only accepted ones', _report([material]), 4),
  ]) {
    test('rejects $name', () {
      expect(() => checkAnalysis(stdout, exitCode), throwsFormatException);
    });
  }

  test('make analyze runs this check with the chosen Dart', () async {
    // Under `make test`, make also prints the directory it enters.
    final result = await Process.run('make', [
      '--no-print-directory',
      '-n',
      'analyze',
      'DART=my dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}'.trim(), 'my dart tool/analyze.dart');
  });

  test(
    'fails on a real analyzer warning, and passes once it is gone',
    () async {
      final script = File('tool/analyze.dart').absolute.path;
      final project = Directory.systemTemp.createTempSync('analyze');
      addTearDown(() => project.deleteSync(recursive: true));
      final source = File('${project.path}/a.dart');
      Future<ProcessResult> analyze() => Process.run(
        Platform.resolvedExecutable,
        [script],
        workingDirectory: project.path,
      );

      source.writeAsStringSync('void main() {\n  int? unused;\n}\n');
      final failed = await analyze();
      expect(failed.exitCode, 1);
      expect(failed.stdout, contains('a.dart:2:8'));
      expect(failed.stdout, contains('unused_local_variable'));

      source.writeAsStringSync('void main() {}\n');
      final passed = await analyze();
      expect(passed.exitCode, 0, reason: '${passed.stdout}${passed.stderr}');
    },
  );
}
