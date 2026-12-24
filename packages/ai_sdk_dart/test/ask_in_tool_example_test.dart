import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Runs the example as a program, because it reads the real standard input.
void main() {
  final package = Directory('packages').existsSync()
      ? 'packages/ai_sdk_dart'
      : '.';
  Future<Process> start() async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      '$package/example/ask_in_tool.dart',
    ]);
    addTearDown(process.kill);
    return process;
  }

  for (final (input, answer) in [
    ('y\n', 'Deleted "notes.txt".'),
    ('n\n', 'The user said no.'),
    ('', 'The user said no.'),
  ]) {
    test('a tool goes on after the input ${jsonEncode(input)}', () async {
      final process = await start();
      process.stdin.write(input);
      await process.stdin.close();
      expect(
        await process.stdout.transform(utf8.decoder).join(),
        'Delete "notes.txt"? [y/N] $answer\nThat is all.\n',
      );
      expect(await process.exitCode, 0);
    });
  }

  test('Ctrl-C ends the run while the question is open', () async {
    final process = await start();
    final out = StringBuffer();
    await for (final text in process.stdout.transform(utf8.decoder)) {
      out.write(text);
      if (text.contains('[y/N]')) process.kill(ProcessSignal.sigint);
    }
    expect(out.toString(), endsWith('[y/N] \nCancelled.\n'));
    expect(await process.exitCode, 0);
  }, testOn: '!windows');
}
