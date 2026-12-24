import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

class City {
  const City(this.name);
  final String name;
}

final _city = Schema<City>(
  jsonSchema: const {'type': 'object'},
  fromJson: (json) => City(json['name'] as String),
);

Future<String> _constExecute(City city, ToolExecutionOptions options) async =>
    'const ran for ${city.name}';
bool _constAsk(City city, ToolExecutionOptions options) => true;
City _constDecode(Map<String, dynamic> json) => City(json['name'] as String);

const _constTool = Tool<City, String>(
  inputSchema: Schema(jsonSchema: {'type': 'object'}, fromJson: _constDecode),
  execute: _constExecute,
  needsApproval: _constAsk,
);

class _AsksByTypedOverride extends Tool<City, String> {
  _AsksByTypedOverride(ToolExecutor<City, String> execute)
    : super(inputSchema: _city, execute: execute);

  @override
  ToolNeedsApproval<City>? get needsApproval =>
      (city, options) => true;
}

class _AsksByUntypedOverride extends Tool<City, String> {
  _AsksByUntypedOverride(
    ToolExecutor<City, String> execute, {
    super.approvalPolicy,
  }) : super(inputSchema: _city, execute: execute);

  @override
  UntypedToolNeedsApproval? get needsApprovalDynamic =>
      (city, options) => true;
}

MockLanguageModelV4 _callsTool({bool thenAnswers = false}) =>
    MockLanguageModelV4(
      responses: [
        [
          mockToolCall(
            toolName: 'visit',
            input: {'name': 'Paris'},
            toolCallId: 'call-1',
          ),
        ],
        if (thenAnswers) [mockText('Done.')],
      ],
    );

/// Whether each way to run [tool] stops for the user, without running it.
Future<void> _expectAsks(
  Tool<City, String> tool,
  List<String> ran, {
  ToolApprovalPolicy? runPolicy,
}) async {
  final tools = <String, Tool<dynamic, dynamic>>{'visit': tool};
  final generated = await generateText(
    model: _callsTool(),
    prompt: 'p',
    tools: tools,
    maxSteps: 3,
    approvalPolicy: runPolicy,
  );
  expect(generated.toolApprovalRequests, hasLength(1), reason: 'generateText');
  final streamed = await streamText(
    model: _callsTool(),
    prompt: 'p',
    tools: tools,
    maxSteps: 3,
    approvalPolicy: runPolicy,
  );
  expect(
    (await streamed.finalStep).toolApprovalRequests,
    hasLength(1),
    reason: 'streamText',
  );
  final agent = ToolLoopAgent(
    model: _callsTool(),
    tools: tools,
    approvalPolicy: runPolicy,
  );
  final fromAgent = await agent.generate(prompt: 'p');
  expect(fromAgent.toolApprovalRequests, hasLength(1), reason: 'agent');
  expect(ran, isEmpty, reason: 'No tool may run before the answer.');
}

Future<void> _expectRuns(Tool<City, String> tool) async {
  final result = await generateText(
    model: _callsTool(),
    prompt: 'p',
    tools: {'visit': tool},
  );
  expect(result.toolApprovalRequests, isEmpty);
  expect(result.toolResults.single.isError, isFalse);
}

void main() {
  final ran = <String>[];
  Future<String> visit(City city, ToolExecutionOptions options) async {
    ran.add(city.name);
    return 'ran for ${city.name}';
  }

  Future<Object?> visitDynamic(Object? city, ToolExecutionOptions options) =>
      visit(city as City, options);

  setUp(ran.clear);

  group('Tool()', () {
    test('runs execute with the decoded input', () async {
      final result = await generateText(
        model: _callsTool(thenAnswers: true),
        prompt: 'p',
        tools: {
          'visit': Tool<City, String>(inputSchema: _city, execute: visit),
        },
        maxSteps: 2,
      );
      expect(ran, ['Paris']);
      expect(result.toolResults.single.isError, isFalse);
      expect(
        (result.toolResults.single.output as ToolResultOutputText).text,
        'ran for Paris',
      );
    });

    test(
      'asks when needsApproval says so',
      () => _expectAsks(
        Tool<City, String>(
          inputSchema: _city,
          execute: visit,
          needsApproval: (city, options) => city.name == 'Paris',
        ),
        ran,
      ),
    );

    test(
      'asks when needsApprovalDynamic says so',
      () => _expectAsks(
        Tool<City, String>(
          inputSchema: _city,
          executeDynamic: visitDynamic,
          needsApprovalDynamic: (city, options) async => true,
        ),
        ran,
      ),
    );

    for (final typed in [true, false]) {
      test(
        'asks when only one of the two functions says so ($typed)',
        () => _expectAsks(
          Tool<City, String>(
            inputSchema: _city,
            execute: visit,
            needsApproval: (city, options) => typed,
            needsApprovalDynamic: (city, options) => !typed,
          ),
          ran,
        ),
      );
    }

    test(
      'asks with the policy conditional for the whole run',
      () => _expectAsks(
        Tool<City, String>(
          inputSchema: _city,
          execute: visit,
          needsApproval: (city, options) => true,
          approvalPolicy: ToolApprovalPolicy.never,
        ),
        ran,
        runPolicy: ToolApprovalPolicy.conditional,
      ),
    );

    test(
      'does not ask when both functions say no',
      () => _expectRuns(
        Tool<City, String>(
          inputSchema: _city,
          execute: visit,
          needsApproval: (city, options) => false,
          needsApprovalDynamic: (city, options) => false,
        ),
      ),
    );

    test(
      'keeps an explicit never',
      () => _expectRuns(
        Tool<City, String>(
          inputSchema: _city,
          execute: visit,
          needsApproval: (city, options) => true,
          approvalPolicy: ToolApprovalPolicy.never,
        ),
      ),
    );

    test('does not run a tool whose needsApproval throws', () async {
      final result = await generateText(
        model: _callsTool(),
        prompt: 'p',
        tools: {
          'visit': Tool<City, String>(
            inputSchema: _city,
            execute: visit,
            needsApproval: (city, options) => throw StateError('no answer'),
          ),
        },
      );
      expect(result.toolResults.single.isError, isTrue);
      expect(ran, isEmpty);
    });

    test('can be constant', () async {
      expect(_constTool.approvalPolicy, ToolApprovalPolicy.conditional);
      await _expectAsks(_constTool, ran);
    });

    test('runs after the user has approved it', () async {
      final tools = <String, Tool<dynamic, dynamic>>{
        'visit': Tool<City, String>(
          inputSchema: _city,
          execute: visit,
          needsApproval: (city, options) => true,
        ),
      };
      final agent = ToolLoopAgent(
        model: _callsTool(thenAnswers: true),
        tools: tools,
      );
      final paused = await agent.generate(prompt: 'p');
      final request = paused.toolApprovalRequests.single;
      final resumed = await agent.resume(
        messages: const [
          ModelMessage(role: ModelMessageRole.user, content: 'p'),
        ],
        replay: ToolApprovalReplay(
          messages: [
            ModelMessage.parts(
              role: ModelMessageRole.assistant,
              parts: paused.toolCalls,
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
      expect(await resumed.text, 'Done.');
      expect(ran, ['Paris']);
    });
  });

  group('a subclass that overrides its approval function', () {
    test('asks with the typed function', () async {
      final made = _AsksByTypedOverride(visit);
      expect(made.approvalPolicy, ToolApprovalPolicy.conditional);
      await _expectAsks(made, ran);
    });

    test('asks with the untyped function', () async {
      final made = _AsksByUntypedOverride(visit);
      expect(made.approvalPolicy, ToolApprovalPolicy.conditional);
      await _expectAsks(made, ran);
    });

    test('keeps an explicit never', () async {
      final made = _AsksByUntypedOverride(
        visit,
        approvalPolicy: ToolApprovalPolicy.never,
      );
      expect(made.approvalPolicy, ToolApprovalPolicy.never);
      await _expectRuns(made);
    });
  });

  test('a copy that wraps the untyped functions still asks', () async {
    final Tool<dynamic, dynamic> original = Tool<City, String>(
      inputSchema: _city,
      execute: visit,
      needsApproval: (city, options) => true,
    );
    final copy = Tool<dynamic, dynamic>(
      inputSchema: original.inputSchema,
      executeDynamic: original.executeDynamic,
      needsApprovalDynamic: original.needsApprovalDynamic,
    );
    final result = await generateText(
      model: _callsTool(),
      prompt: 'p',
      tools: {'visit': copy},
    );
    expect(result.toolApprovalRequests, hasLength(1));
    expect(ran, isEmpty);
  });

  test('tool() and dynamicTool() ask needsApproval once per call', () async {
    var asked = 0;
    bool ask(Object? input, ToolExecutionOptions options) {
      asked++;
      return false;
    }

    for (final made in <Tool<dynamic, dynamic>>[
      tool<City, String>(
        inputSchema: _city,
        execute: visit,
        needsApproval: ask,
      ),
      dynamicTool(execute: (input, options) async => 'x', needsApproval: ask),
    ]) {
      asked = 0;
      await generateText(
        model: _callsTool(),
        prompt: 'p',
        tools: {'visit': made},
      );
      expect(asked, 1);
    }
  });
}
