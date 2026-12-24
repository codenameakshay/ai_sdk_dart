import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import '../example/approval_cli.dart' as example;

void main() {
  for (final streams in [true, false]) {
    Future<String> run(ToolLoopAgent agent, List<String?> lines) async {
      final out = StringBuffer();
      final open = [...lines];
      await example.run(
        agent,
        'Delete notes.txt.',
        streams: streams,
        readLine: () => open.removeAt(0),
        out: out,
      );
      expect(open, isEmpty, reason: 'Each question reads one line.');
      return '$out';
    }

    group(streams ? 'with a stream' : 'with generate', () {
      test('runs the tool after a yes', () async {
        expect(
          await run(example.createAgent(), ['y']),
          'I need to delete a file.\n'
          'Run deleteFile with {"path":"notes.txt"}? [y/N] It is gone.\n',
        );
      });

      for (final line in ['n', '', 'yes please', null]) {
        test('does not run it after "$line"', () async {
          expect(
            await run(example.createAgent(), [line]),
            endsWith('[y/N] I left it alone.\n'),
          );
        });
      }

      test('shows the real input, whatever characters it has', () async {
        final model = MockLanguageModelV4(
          responses: [
            [
              mockToolCall(
                toolName: 'deleteFile',
                input: {'path': 'all\r\x1b[2KRun deleteFile with notes.txt'},
              ),
            ],
            [mockText('Done.')],
          ],
        );
        expect(
          await run(example.createAgent(model: model), ['n']),
          '\nRun deleteFile with '
          r'{"path":"all\r\u001b[2KRun deleteFile with notes.txt"}? [y/N] '
          'Done.\n',
        );
      });

      test(
        'stops at the end of the input, when the model asks again',
        () async {
          final model = MockLanguageModelV4(
            response: [
              mockToolCall(toolName: 'deleteFile', input: {'path': 'a'}),
            ],
          );
          final out = await run(example.createAgent(model: model), ['n', null]);
          expect('[y/N]'.allMatches(out), hasLength(2));
        },
      );

      test(
        'asks for each call of each step, and sends a full history',
        () async {
          final model = MockLanguageModelV4(
            responses: [
              for (final (text, paths) in [
                ('One. ', ['a', 'b']),
                ('Two. ', ['c']),
              ])
                [
                  mockText(text),
                  for (final path in paths)
                    mockToolCall(
                      toolName: 'deleteFile',
                      toolCallId: path,
                      input: {'path': path},
                    ),
                ],
              [mockText('Done.')],
            ],
          );
          final out = await run(example.createAgent(model: model), [
            'y',
            'n',
            'y',
          ]);
          expect('[y/N]'.allMatches(out), hasLength(3));
          expect(out, endsWith('Done.\n'));
          expect(
            [
              for (final message in model.streamCalls.last.prompt.messages)
                for (final part in message.content)
                  switch (part) {
                    LanguageModelV4TextPart(:final text) => text,
                    LanguageModelV4ToolCallPart(:final toolCallId) =>
                      'call $toolCallId',
                    LanguageModelV4ToolResultPart(
                      :final toolCallId,
                      :final output,
                    ) =>
                      'result $toolCallId: '
                          '${(output as ToolResultOutputText).text}',
                    _ => '${part.runtimeType}',
                  },
            ],
            [
              'Delete notes.txt.',
              'One. ',
              'call a',
              'call b',
              'result a: Deleted a.',
              'result b: Tool execution denied.',
              'Two. ',
              'call c',
              'result c: Deleted c.',
            ],
          );
        },
      );
    });
  }

  test('an answer is bound to its call', () async {
    final paused = await example.createAgent().generate(prompt: 'p');
    final replay = ToolApprovalReplay.fromResponse(paused.responseMessages);
    final request = replay.requests.single;
    final answer = request.answer(approved: false, reason: 'Not that one');
    expect(answer.approvalId, request.approvalId);
    expect(answer.approved, isFalse);
    expect(answer.reason, 'Not that one');
    expect(answer.toolCallId, request.toolCall.toolCallId);
    expect(answer.toolName, 'deleteFile');
    expect(answer.argumentsFingerprint, request.argumentsFingerprint);
    expect(answer.policyRevision, request.policyRevision);
    expect(
      replay.messages.expand((message) => message.parts!),
      isNot(contains(isA<LanguageModelV4ToolApprovalRequestPart>())),
    );
  });

  test('a call that has its result does not wait again', () async {
    // The model uses the same id in each step.
    LanguageModelV4ToolCallPart call(String path) => mockToolCall(
      toolName: 'deleteFile',
      toolCallId: 'a',
      input: {'path': path},
    );
    final agent = example.createAgent(
      model: MockLanguageModelV4(
        responses: [
          [call('1')],
          [call('2')],
        ],
      ),
    );
    final paused = await agent.generate(prompt: 'p');
    final first = ToolApprovalReplay.fromResponse(paused.responseMessages);
    final resumed = await agent.resume(
      replay: first,
      toolApprovalResponses: [first.requests.single.answer(approved: true)],
    );
    final both = ToolApprovalReplay.fromResponse([
      ...paused.responseMessages,
      ...(await resumed.response).messages,
    ]);
    expect(both.requests.single.toolCall.input, {'path': '2'});
    expect(both.messages, hasLength(3));
  });

  test('a finished run leaves nothing to answer', () async {
    final result = await generateText(
      model: MockLanguageModelV4(response: [mockText('Hi')]),
      prompt: 'p',
    );
    final replay = ToolApprovalReplay.fromResponse(result.responseMessages);
    expect(replay.requests, isEmpty);
    expect(replay.messages.single.text, 'Hi');
  });
}
