import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

typedef _Run = ({
  LanguageModelV4FinishReason? finishReason,
  List<LanguageModelV4ToolCallPart> toolCalls,
  List<LanguageModelV4ToolResultPart> toolResults,
  List<LanguageModelV4ToolApprovalRequestPart> approvals,
  List<LanguageModelV4Message> responseMessages,
  String text,
});

final _schema = jsonSchema({'type': 'object'});

LanguageModelV4ToolCallPart _call(String name, [Object input = const {}]) =>
    mockToolCall(toolName: name, toolCallId: name, input: input);

MockLanguageModelV4 _model(List<LanguageModelV4ToolCallPart> calls) =>
    MockLanguageModelV4(
      responses: [
        calls,
        [mockText('done')],
      ],
    );

/// Each call and result in [messages], such as `call pick` and `result pick`.
List<String> _toolParts(List<LanguageModelV4Message> messages) => [
  for (final message in messages)
    for (final part in message.content)
      if (part is LanguageModelV4ToolCallPart)
        'call ${part.toolCallId}'
      else if (part is LanguageModelV4ToolResultPart)
        'result ${part.toolCallId}',
];

/// Runs the same request through one of the three entry points.
Future<_Run> _run(
  String api, {
  required MockLanguageModelV4 model,
  required ToolSet tools,
  int maxSteps = 5,
  Object? stopWhen,
  List<ModelMessage>? messages,
  bool stop = true,
}) async {
  final history =
      messages ??
      const [ModelMessage(role: ModelMessageRole.user, content: 'go')];
  if (api == 'generateText') {
    final result = await generateText(
      model: model,
      messages: history,
      tools: tools,
      maxSteps: maxSteps,
      stopWhen: stopWhen,
      stopOnToolWithoutExecute: stop,
    );
    return (
      finishReason: result.finishReason,
      toolCalls: result.toolCalls,
      toolResults: result.toolResults,
      approvals: result.toolApprovalRequests,
      responseMessages: result.responseMessages,
      text: result.text,
    );
  }
  final result = api == 'streamText'
      ? await streamText(
          model: model,
          messages: history,
          tools: tools,
          maxSteps: maxSteps,
          stopWhen: stopWhen,
          stopOnToolWithoutExecute: stop,
        )
      : await ToolLoopAgent(
          model: model,
          tools: tools,
          maxSteps: maxSteps,
          stopOnToolWithoutExecute: stop,
        ).stream(messages: history);
  final steps = await result.steps;
  return (
    finishReason: await result.finishReason,
    toolCalls: await result.toolCalls,
    toolResults: await result.toolResults,
    approvals: [for (final step in steps) ...step.toolApprovalRequests],
    responseMessages: (await result.response).messages,
    text: await result.text,
  );
}

void main() {
  for (final api in ['generateText', 'streamText', 'ToolLoopAgent.stream']) {
    group('with stopOnToolWithoutExecute, $api', () {
      final pick = tool<Map<String, dynamic>, String>(inputSchema: _schema);
      final book = tool<Map<String, dynamic>, String>(
        inputSchema: _schema,
        execute: (_, _) async => 'booked',
      );

      for (final maxSteps in [1, 5]) {
        test('leaves the call to the app, maxSteps $maxSteps', () async {
          final model = _model([_call('pick')]);
          final tools = {'pick': pick};
          final run = await _run(
            api,
            model: model,
            tools: tools,
            maxSteps: maxSteps,
          );
          expect(run.finishReason, LanguageModelV4FinishReason.toolCalls);
          expect(run.toolCalls.single.toolCallId, 'pick');
          expect(run.toolResults, isEmpty);
          expect(_toolParts(run.responseMessages), ['call pick']);

          // The app runs the tool and goes on.
          final next = await _run(
            api,
            model: model,
            tools: tools,
            maxSteps: maxSteps,
            messages: [
              const ModelMessage(role: ModelMessageRole.user, content: 'go'),
              ...run.responseMessages.map(ModelMessage.fromProvider),
              const ModelMessage.parts(
                role: ModelMessageRole.tool,
                parts: [
                  LanguageModelV4ToolResultPart(
                    toolCallId: 'pick',
                    toolName: 'pick',
                    output: ToolResultOutputText('red'),
                  ),
                ],
              ),
            ],
          );
          expect(next.text, 'done');
          final requests = [...model.generateCalls, ...model.streamCalls];
          expect(requests, hasLength(2));
          expect(_toolParts(requests.last.prompt.messages), [
            'call pick',
            'result pick',
          ]);
        });
      }

      test('still runs the other tools of the step', () async {
        final model = _model([_call('pick'), _call('book')]);
        final run = await _run(
          api,
          model: model,
          tools: {'pick': pick, 'book': book},
        );
        expect(run.toolCalls.map((c) => c.toolCallId), ['pick', 'book']);
        expect(run.toolResults.single.toolCallId, 'book');
        expect(_toolParts(run.responseMessages), [
          'call pick',
          'call book',
          'result book',
        ]);
        expect(model.generateCalls.length + model.streamCalls.length, 1);
      });

      test('keeps an approval request of the same step', () async {
        var bookings = 0;
        final run = await _run(
          api,
          model: _model([_call('pick'), _call('book')]),
          tools: {
            'pick': pick,
            'book': tool(
              inputSchema: _schema,
              approvalPolicy: ToolApprovalPolicy.always,
              execute: (_, _) async => bookings++,
            ),
          },
        );
        expect(run.approvals.single.toolCall.toolCallId, 'book');
        expect(run.toolCalls, hasLength(2));
        expect(run.toolResults, isEmpty);
        expect(bookings, 0);
      });

      test('does not ask for approval of a tool that the app runs', () async {
        final run = await _run(
          api,
          model: _model([_call('pick')]),
          tools: {
            'pick': tool<Map<String, dynamic>, String>(
              inputSchema: _schema,
              approvalPolicy: ToolApprovalPolicy.always,
            ),
          },
        );
        expect(run.approvals, isEmpty);
        expect(run.toolResults, isEmpty);
        expect(run.toolCalls, hasLength(1));
      });

      test('gives the model the error for input that does not fit', () async {
        final run = await _run(
          api,
          model: _model([_call('pick', 'not an object')]),
          tools: {'pick': pick},
        );
        expect(run.text, 'done');
        expect(run.toolResults.single.isError, isTrue);
      });

      test('goes on with an error result when the flag is off', () async {
        final run = await _run(
          api,
          model: _model([_call('pick')]),
          tools: {'pick': pick},
          stop: false,
        );
        expect(run.text, 'done');
        expect(
          (run.toolResults.single.output as ToolResultOutputText).text,
          'Tool has no executor.',
        );
      });
    });
  }

  for (final api in ['generateText', 'streamText']) {
    test('a tool without execute stops $api before stopWhen does', () async {
      final model = _model([_call('pick')]);
      final run = await _run(
        api,
        model: model,
        tools: {
          'pick': tool<Map<String, dynamic>, String>(inputSchema: _schema),
        },
        stopWhen: stepCountIs(4),
      );
      expect(run.finishReason, LanguageModelV4FinishReason.toolCalls);
      expect(model.generateCalls.length + model.streamCalls.length, 1);
    });
  }

  test('ToolLoopAgent.generate leaves the call to the app', () async {
    final result = await ToolLoopAgent(
      model: _model([_call('pick')]),
      maxSteps: 5,
      stopOnToolWithoutExecute: true,
      tools: {'pick': tool<Map<String, dynamic>, String>(inputSchema: _schema)},
    ).generate(prompt: 'go');
    expect(result.finishReason, LanguageModelV4FinishReason.toolCalls);
    expect(result.toolResults, isEmpty);
  });

  test('a resumed agent also leaves a new call to the app', () async {
    final agent = ToolLoopAgent(
      model: MockLanguageModelV4(
        responses: [
          [_call('book')],
          [_call('pick')],
        ],
      ),
      maxSteps: 5,
      stopOnToolWithoutExecute: true,
      tools: {
        'pick': tool<Map<String, dynamic>, String>(inputSchema: _schema),
        'book': tool<Map<String, dynamic>, String>(
          inputSchema: _schema,
          approvalPolicy: ToolApprovalPolicy.always,
          execute: (_, _) async => 'booked',
        ),
      },
    );
    final paused = await agent.stream(prompt: 'go');
    final step = (await paused.steps).single;
    final request = step.toolApprovalRequests.single;
    final resumed = await agent.resume(
      messages: const [
        ModelMessage(role: ModelMessageRole.user, content: 'go'),
      ],
      replay: ToolApprovalReplay(
        messages: [
          ModelMessage.parts(
            role: ModelMessageRole.assistant,
            parts: [request.toolCall],
          ),
        ],
        requests: [request],
      ),
      toolApprovalResponses: [
        LanguageModelV4ToolApprovalResponse(
          approvalId: request.approvalId,
          approved: true,
          toolCallId: request.toolCall.toolCallId,
          toolName: request.toolCall.toolName,
          argumentsFingerprint: request.argumentsFingerprint,
          policyRevision: request.policyRevision,
        ),
      ],
    );
    expect(await resumed.finishReason, LanguageModelV4FinishReason.toolCalls);
    expect(await resumed.toolResults, isEmpty);
    expect(_toolParts((await resumed.response).messages), [
      'result book',
      'call pick',
    ]);
  });
}
