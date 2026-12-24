// Asks on the terminal before a tool runs. It needs no key: a mock plays the
// model.
//
//   dart run example/approval_cli.dart
//   dart run example/approval_cli.dart --generate
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

Future<void> main(List<String> args) => run(
  createAgent(),
  'Delete notes.txt.',
  streams: !args.contains('--generate'),
);

/// Answers [question] and asks before each tool that needs an approval.
Future<void> run(
  ToolLoopAgent agent,
  String question, {
  bool streams = true,
  String? Function()? readLine,
  StringSink? out,
}) async {
  final sink = out ?? stdout;
  var history = [ModelMessage(role: ModelMessageRole.user, content: question)];

  // The first answer can come in one piece or as a stream.
  List<LanguageModelV4Message> added;
  if (streams) {
    final result = await agent.stream(messages: history);
    await result.textStream.forEach(sink.write);
    added = (await result.response).messages;
  } else {
    final result = await agent.generate(messages: history);
    sink.write(result.text);
    added = result.responseMessages;
  }

  // As long as calls wait, ask the user and go on.
  var inputEnded = false;
  while (!inputEnded) {
    final replay = ToolApprovalReplay.fromResponse(added);
    if (replay.requests.isEmpty) break;
    final answers = <LanguageModelV4ToolApprovalResponse>[];
    for (final request in replay.requests) {
      final call = request.toolCall;
      // As JSON, so that a line break in the input cannot fake the question.
      final input = jsonEncode(call.input);
      sink.write('\nRun ${call.toolName} with $input? [y/N] ');
      final line = (readLine ?? stdin.readLineSync)();
      // When the input has ended, nobody can say yes. So do not ask again.
      if (line == null) inputEnded = true;
      answers.add(request.answer(approved: line?.trim() == 'y'));
    }
    final result = await agent.resume(
      messages: history,
      replay: replay,
      toolApprovalResponses: answers,
    );
    await result.textStream.forEach(sink.write);
    history = [...history, ...replay.messages];
    added = (await result.response).messages;
  }
  sink.writeln();
}

/// An agent whose tool never runs without the user.
///
/// For a real model, pass for example `anthropic('claude-haiku-5-5')` from
/// `package:ai_sdk_anthropic`.
ToolLoopAgent createAgent({LanguageModelV4? model}) => ToolLoopAgent(
  model: model ?? _mock,
  maxSteps: 5,
  tools: {
    'deleteFile': tool(
      description: 'Delete a file.',
      inputSchema: jsonSchema(const {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
        },
        'required': ['path'],
      }),
      approvalPolicy: ToolApprovalPolicy.always,
      // A real tool would delete the file here.
      execute: (input, options) async => 'Deleted ${input['path']}.',
    ),
  },
);

final _mock = MockLanguageModelV4(
  respond: (options) {
    final last = options.prompt.messages.last.content.last;
    if (last is! LanguageModelV4ToolResultPart) {
      return [
        mockText('I need to delete a file.'),
        mockToolCall(toolName: 'deleteFile', input: {'path': 'notes.txt'}),
      ];
    }
    return [mockText(last.isError ? 'I left it alone.' : 'It is gone.')];
  },
);
