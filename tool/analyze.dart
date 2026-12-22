// `make analyze`: `dart analyze --fatal-infos` over the whole workspace, except
// for two known deprecations.
//
//   dart tool/analyze.dart
//
// Flutter 3.50 deprecates `package:flutter/material.dart` and
// `package:flutter/cupertino.dart` in favour of the `material_ui` and
// `cupertino_ui` packages. Moving to them breaks callers, so it waits for
// 4.0.0. Until then this accepts those two library deprecations and fails on
// every other diagnostic, and on an analyzer run it can't trust. Older Flutter
// versions report neither, so there it is as strict as the plain command. It
// analyzes with the Dart SDK that runs it. Once the packages have moved, delete
// it and run `dart analyze --fatal-infos` in `make analyze` again.
import 'dart:convert';
import 'dart:io';

final _movedLibrary = RegExp(
  r"^'package:flutter/(material|cupertino)\.dart' is deprecated ",
);

/// The outcome of one `dart analyze --fatal-infos --format=json` run: how many
/// diagnostics are the accepted library deprecations, and the [others].
///
/// Throws a [FormatException] if [stdout] is not the analyzer's JSON, or if
/// [exitCode] is not the one its diagnostics call for, as after a crash.
({int accepted, List<String> others}) checkAnalysis(
  String stdout,
  int exitCode,
) {
  final report = jsonDecode(stdout);
  if (report case {'version': 1, 'diagnostics': final List<Object?> all}) {
    var accepted = 0;
    var expectedExitCode = 0;
    final others = <String>[];
    for (final diagnostic in all) {
      if (diagnostic
          case final Map<String, Object?> fields &&
              {
                'code': final String code,
                'severity': final String severity,
                'problemMessage': final String message,
                'location': {
                  'file': final String file,
                  'range': {
                    'start': {
                      'line': final int line,
                      'column': final int column,
                    },
                  },
                },
              }) {
        final severityExitCode = switch (severity) {
          'INFO' => 1,
          'WARNING' => 2,
          'ERROR' => 3,
          _ => throw FormatException('Unknown severity: $severity'),
        };
        if (severityExitCode > expectedExitCode) {
          expectedExitCode = severityExitCode;
        }
        if (code == 'deprecated_member_use' &&
            severity == 'INFO' &&
            _movedLibrary.hasMatch(message)) {
          accepted++;
        } else {
          final advice = fields['correctionMessage'];
          others.add(
            '$severity - $file:$line:$column - $message'
            '${advice == null ? '' : ' $advice'} - $code',
          );
        }
      } else {
        throw FormatException('Unknown diagnostic: $diagnostic');
      }
    }
    if (exitCode != expectedExitCode) {
      throw FormatException(
        'The analyzer exited with $exitCode, '
        'but its diagnostics call for $expectedExitCode',
      );
    }
    return (accepted: accepted, others: others);
  }
  throw const FormatException('Not a version 1 analyzer report');
}

Future<void> main() async {
  final result = await Process.run(Platform.resolvedExecutable, [
    'analyze',
    '--fatal-infos',
    '--format=json',
  ]);
  stderr.write(result.stderr);
  try {
    final (:accepted, :others) = checkAnalysis(
      '${result.stdout}',
      result.exitCode,
    );
    others.forEach(print);
    print('${others.length} issues found.');
    if (accepted > 0) {
      print(
        'Accepted $accepted uses of the deprecated Material and Cupertino '
        'libraries until 4.0.0.',
      );
    }
    if (others.isNotEmpty) exitCode = 1;
  } on FormatException catch (e) {
    stderr.writeln('Could not check the analysis: ${e.message}');
    stderr.writeln(result.stdout);
    exitCode = 1;
  }
}
