import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:test/test.dart';

LanguageModelV4ToolCallPart _pay() =>
    mockToolCall(toolName: 'pay', input: {'amount': 10}, toolCallId: 'call_0');

const _answer = LanguageModelV4ToolApprovalResponse(
  approvalId: 'approval_call_0',
  approved: true,
  toolCallId: 'call_0',
  toolName: 'pay',
  argumentsFingerprint: '{"amount":10}',
  policyRevision: 'default',
);

void main() {
  var paid = 0;
  late ToolSet tools;

  setUp(() {
    paid = 0;
    tools = {
      'pay': tool<Map<String, dynamic>, String>(
        inputSchema: jsonSchema(const {'type': 'object'}),
        approvalPolicy: ToolApprovalPolicy.always,
        execute: (input, options) async => 'paid ${++paid}',
      ),
    };
  });

  // Some servers give every call the same id, so a later call can look like
  // the one that the user approved.
  group('one approval runs one call', () {
    test('when generateText gets the same call in a later step', () async {
      final result = await generateText(
        model: MockLanguageModelV4(
          responses: [
            [_pay()],
            [_pay()],
            [mockText('Done.')],
          ],
        ),
        prompt: 'p',
        tools: tools,
        maxSteps: 5,
        toolApprovalResponses: const [_answer],
      );
      expect(paid, 1);
      expect(result.toolApprovalRequests.single.toolCall.toolCallId, 'call_0');
      expect(result.steps, hasLength(2));
    });

    test('when streamText gets the same call in a later step', () async {
      final result = await streamText(
        model: MockLanguageModelV4(
          responses: [
            [_pay()],
            [_pay()],
            [mockText('Done.')],
          ],
        ),
        prompt: 'p',
        tools: tools,
        maxSteps: 5,
        toolApprovalResponses: const [_answer],
      );
      final steps = await result.steps;
      expect(paid, 1);
      expect(steps, hasLength(2));
      expect(steps.last.toolApprovalRequests, hasLength(1));
    });

    for (final concurrency in [1, 4]) {
      test('when one step has the call twice ($concurrency)', () async {
        final result = await generateText(
          model: MockLanguageModelV4(
            responses: [
              [_pay(), _pay()],
              [mockText('Done.')],
            ],
          ),
          prompt: 'p',
          tools: tools,
          maxSteps: 5,
          maxToolConcurrency: concurrency,
          toolApprovalResponses: const [_answer],
        );
        expect(paid, 1);
        expect(result.toolApprovalRequests, hasLength(1));
      });
    }

    test('when the agent gets the same call in a later step', () async {
      final agent = ToolLoopAgent(
        model: MockLanguageModelV4(
          responses: [
            [_pay()],
            [_pay()],
            [mockText('Done.')],
          ],
        ),
        tools: tools,
        maxSteps: 5,
      );
      final result = await agent.generate(
        prompt: 'p',
        toolApprovalResponses: const [_answer],
      );
      expect(paid, 1);
      expect(result.toolApprovalRequests, hasLength(1));
    });
  });

  test('a denial is also for one call', () async {
    final result = await generateText(
      model: MockLanguageModelV4(
        responses: [
          [_pay()],
          [_pay()],
        ],
      ),
      prompt: 'p',
      tools: tools,
      maxSteps: 5,
      toolApprovalResponses: const [
        LanguageModelV4ToolApprovalResponse(
          approvalId: 'approval_call_0',
          approved: false,
          toolCallId: 'call_0',
          toolName: 'pay',
          argumentsFingerprint: '{"amount":10}',
          policyRevision: 'default',
        ),
      ],
    );
    expect(paid, 0);
    expect(result.toolResults.single.isError, isTrue);
    expect(result.toolApprovalRequests, hasLength(1));
  });

  test(
    'ToolApprovalReplay.fromResponse keeps a pending request when an earlier '
    'call of the same step already ran with the same id',
    () async {
      final result = await generateText(
        model: MockLanguageModelV4(
          responses: [
            [_pay(), _pay()],
            [mockText('Done.')],
          ],
        ),
        prompt: 'p',
        tools: tools,
        maxSteps: 5,
        toolApprovalResponses: const [_answer],
      );
      expect(paid, 1);
      expect(result.toolApprovalRequests, hasLength(1));

      final replay = ToolApprovalReplay.fromResponse(result.responseMessages);
      expect(replay.requests, hasLength(1));
      expect(replay.requests.single.toolCall.toolCallId, 'call_0');

      final resumed =
          await ToolLoopAgent(
            model: MockLanguageModelV4(response: [mockText('Done.')]),
            tools: tools,
            maxSteps: 5,
          ).resume(
            messages: const [
              ModelMessage(role: ModelMessageRole.user, content: 'p'),
            ],
            replay: replay,
            toolApprovalResponses: [
              replay.requests.single.answer(approved: true),
            ],
          );
      expect(await resumed.text, 'Done.');
      expect(paid, 2);

      final combined = ToolApprovalReplay.fromResponse([
        ...result.responseMessages,
        ...(await resumed.response).messages,
      ]);
      expect(combined.requests, isEmpty);
    },
  );

  group('ToolApprovalReplay.fromResponse', () {
    LanguageModelV4ToolCallPart call({bool hosted = false}) =>
        LanguageModelV4ToolCallPart(
          toolCallId: 'call_0',
          toolName: 'pay',
          input: const {'amount': 10},
          providerExecuted: hosted,
        );
    const result = LanguageModelV4ToolResultPart(
      toolCallId: 'call_0',
      toolName: 'pay',
      output: ToolResultOutputText('ok'),
    );
    final request = LanguageModelV4ToolApprovalRequestPart(
      approvalId: 'ask',
      toolCall: call(),
    );
    LanguageModelV4Message assistant(List<LanguageModelV4ContentPart> parts) =>
        LanguageModelV4Message(
          role: LanguageModelV4Role.assistant,
          content: parts,
        );
    const tool = LanguageModelV4Message(
      role: LanguageModelV4Role.tool,
      content: [result],
    );

    test('does not ask again beside a call of the provider with that id', () {
      final messages = [
        assistant([call(hosted: true), result, call(), request]),
      ];
      expect(ToolApprovalReplay.fromResponse(messages).requests, [request]);
      expect(
        ToolApprovalReplay.fromResponse([...messages, tool]).requests,
        isEmpty,
      );
    });

    test('keeps a question when a later step has a result with that id', () {
      for (final later in [
        [
          assistant([call(hosted: true), result]),
        ],
        [
          assistant([call()]),
          tool,
        ],
      ]) {
        final replay = ToolApprovalReplay.fromResponse([
          assistant([call(), request]),
          ...later,
        ]);
        expect(replay.requests, [request]);
      }
    });
  });
}
