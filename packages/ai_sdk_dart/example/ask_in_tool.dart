// A tool that asks on the terminal while the run waits. It needs no key: a mock
// plays the model. Ctrl-C cancels the run.
//
//   dart run example/ask_in_tool.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';

/// The lines that the user types. Waiting for one blocks nothing. Do not use
/// `stdin.readLineSync` in a tool: until the user answers, no time limit and no
/// Ctrl-C handler can end the run.
final _lines = StreamIterator(
  stdin.transform(utf8.decoder).transform(const LineSplitter()),
);

Future<bool> confirm(String question) async {
  stdout.write('$question [y/N] ');
  return await _lines.moveNext() && _lines.current.trim() == 'y';
}

final deleteFile = tool(
  description: 'Delete a file.',
  inputSchema: jsonSchema({
    'type': 'object',
    'properties': {
      'path': {'type': 'string'},
    },
    'required': ['path'],
  }),
  execute: (input, _) async {
    // As JSON, so that a line break in the path cannot fake the question.
    final path = jsonEncode(input['path']);
    if (!await confirm('Delete $path?')) return 'The user said no.';
    return 'Deleted $path.'; // A real tool would delete the file here.
  },
);

Future<void> main() async {
  final cancel = CancellationToken();
  final ctrlC = ProcessSignal.sigint.watch().listen((_) => cancel.cancel());
  try {
    final result = await generateText(
      model: MockLanguageModelV4(
        responses: [
          [
            mockToolCall(toolName: 'deleteFile', input: {'path': 'notes.txt'}),
          ],
          [mockText('That is all.')],
        ],
      ),
      prompt: 'Delete notes.txt.',
      tools: {'deleteFile': deleteFile},
      maxSteps: 5,
      abortSignal: cancel,
      // The limits `total` and `tool` go on while the user thinks.
      timeout: const TimeoutConfiguration(total: Duration(minutes: 5)),
    );
    final answer = result.steps.first.toolResults.single.output;
    stdout.writeln((answer as ToolResultOutputText).text);
    stdout.writeln(result.text);
  } on AiOperationCancelledError {
    stdout.writeln('\nCancelled.');
  } on TimeoutException {
    stdout.writeln('\nNo answer in time.');
  } finally {
    await ctrlC.cancel();
    await _lines.cancel();
  }
}
