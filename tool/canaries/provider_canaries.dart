import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Environment configuration for one credentialed provider canary.
class ProviderCanaryConfig {
  const ProviderCanaryConfig({
    required this.name,
    required this.apiKey,
    required this.model,
    this.embeddingModel,
    this.speechModel,
  });

  final String name;
  final String? apiKey;
  final String? model;
  final String? embeddingModel;
  final String? speechModel;

  bool get isConfigured => apiKey?.isNotEmpty == true;

  void validate() {
    final hasKey = apiKey?.isNotEmpty == true;
    final hasModel = model?.isNotEmpty == true;
    if (hasKey != hasModel) {
      throw FormatException(
        '$name canary requires both its API key and explicit model ID.',
      );
    }
  }
}

/// Reads canary keys and explicit model IDs without exposing key values.
class ProviderCanaryConfiguration {
  const ProviderCanaryConfiguration(this.providers);

  factory ProviderCanaryConfiguration.fromEnvironment(
    Map<String, String> environment,
  ) => ProviderCanaryConfiguration([
    ProviderCanaryConfig(
      name: 'openai',
      apiKey: _value(environment, 'OPENAI_API_KEY'),
      model: _value(environment, 'OPENAI_CANARY_MODEL'),
    ),
    ProviderCanaryConfig(
      name: 'anthropic',
      apiKey: _value(environment, 'ANTHROPIC_API_KEY'),
      model: _value(environment, 'ANTHROPIC_CANARY_MODEL'),
    ),
    ProviderCanaryConfig(
      name: 'google',
      apiKey: _value(environment, 'GOOGLE_API_KEY'),
      model: _value(environment, 'GOOGLE_CANARY_MODEL'),
      embeddingModel: _value(environment, 'GOOGLE_CANARY_EMBEDDING_MODEL'),
      speechModel: _value(environment, 'GOOGLE_CANARY_SPEECH_MODEL'),
    ),
  ]);

  final List<ProviderCanaryConfig> providers;

  List<ProviderCanaryConfig> get configuredProviders {
    for (final provider in providers) {
      provider.validate();
    }
    return providers.where((provider) => provider.isConfigured).toList();
  }

  static String? _value(Map<String, String> environment, String name) {
    final value = environment[name]?.trim();
    return value == null || value.isEmpty ? null : value;
  }
}

/// The models of one provider, and how to release its HTTP client.
class CanaryModels {
  const CanaryModels({
    required this.language,
    this.embedding,
    this.speech,
    this.dispose,
  });

  final LanguageModelV4 Function(String modelId) language;
  final EmbeddingModelV2<String> Function(String modelId)? embedding;
  final SpeechModelV1 Function(String modelId)? speech;
  final void Function()? dispose;
}

/// Opens the live adapter for [config].
CanaryModels connectProvider(ProviderCanaryConfig config) {
  switch (config.name) {
    case 'openai':
      final provider = OpenAIProvider(apiKey: config.apiKey);
      return CanaryModels(
        language: provider.responses,
        dispose: provider.dispose,
      );
    case 'anthropic':
      final provider = AnthropicProvider(apiKey: config.apiKey);
      return CanaryModels(language: provider.call, dispose: provider.dispose);
    case 'google':
      final provider = GoogleGenerativeAIProvider(apiKey: config.apiKey);
      return CanaryModels(
        language: provider.call,
        embedding: provider.embedding,
        speech: provider.speech,
        dispose: provider.dispose,
      );
    default:
      throw ArgumentError('Unknown provider ${config.name}.');
  }
}

Future<void> main(List<String> arguments) async {
  exitCode = await runCanaryCommand(
    arguments,
    Platform.environment,
    stdout.writeln,
  );
}

/// Runs the command line and returns its exit code.
///
/// Every line goes through [redactSecrets], including errors that no check
/// caught, so [write] never receives the value of a `*_API_KEY` variable.
Future<int> runCanaryCommand(
  List<String> arguments,
  Map<String, String> environment,
  void Function(String line) write, {
  CanaryModels Function(ProviderCanaryConfig config) connect = connectProvider,
}) {
  final secrets = [
    for (final entry in environment.entries)
      if (entry.key.toUpperCase().endsWith('_API_KEY')) entry.value.trim(),
  ];
  void log(String line) => write(redactSecrets(line, secrets));
  final exitCode = Completer<int>();
  runZonedGuarded(
    () async {
      final code = await _runCommand(
        arguments,
        environment,
        log,
        connect,
        secrets,
      );
      if (!exitCode.isCompleted) exitCode.complete(code);
    },
    (error, _) {
      log('FAIL uncaught ${describeFailure(error, secrets)}');
      if (!exitCode.isCompleted) exitCode.complete(1);
    },
  );
  return exitCode.future;
}

Future<int> _runCommand(
  List<String> arguments,
  Map<String, String> environment,
  void Function(String line) log,
  CanaryModels Function(ProviderCanaryConfig config) connect,
  List<String> secrets,
) async {
  if (arguments.contains('--help')) {
    log(
      'Usage: dart run tool/canaries/provider_canaries.dart --live '
      '[--checks=<name>,<name>]',
    );
    log('Set each provider API key and matching explicit *_CANARY_MODEL.');
    log('Checks: ${canaryChecks.keys.join(', ')}');
    return 0;
  }

  var checks = canaryChecks.keys.toList();
  var live = false;
  for (final argument in arguments) {
    if (argument == '--live') {
      live = true;
    } else if (argument.startsWith('--checks=')) {
      checks = argument.substring('--checks='.length).split(',');
    } else {
      throw FormatException('Unknown argument "$argument". See --help.');
    }
  }
  for (final check in checks) {
    if (!canaryChecks.containsKey(check)) {
      throw FormatException('Unknown check "$check". See --help.');
    }
  }

  final providers = ProviderCanaryConfiguration.fromEnvironment(
    environment,
  ).configuredProviders;
  if (!live) {
    log(
      'Live provider canaries are opt-in. Configured providers: '
      '${providers.map((provider) => '${provider.name}:${provider.model}').join(', ')}',
    );
    log('Pass --live to make network requests.');
    return 0;
  }
  if (providers.isEmpty) {
    log('NOT RUN: no complete provider canary key/model pair is configured.');
    return 1;
  }

  var passed = 0;
  var failed = 0;
  for (final provider in providers) {
    final result = await _runProviderCanary(
      provider,
      checks: checks,
      log: log,
      connect: connect,
      secrets: secrets,
    );
    passed += result.passed;
    failed += result.failed;
  }
  if (passed + failed == 0) log('NOT RUN: no check ran.');
  return failed == 0 && passed > 0 ? 0 : 1;
}

/// Runs [checks] against one provider and logs a line for each.
///
/// A failed check does not stop the next one. The HTTP client is closed at the
/// end.
Future<({int passed, int failed})> runProviderCanary(
  ProviderCanaryConfig config, {
  required void Function(String line) log,
  Iterable<String>? checks,
  CanaryModels Function(ProviderCanaryConfig config) connect = connectProvider,
}) => _runProviderCanary(
  config,
  log: log,
  checks: checks,
  connect: connect,
  secrets: const [],
);

Future<({int passed, int failed})> _runProviderCanary(
  ProviderCanaryConfig config, {
  required void Function(String line) log,
  required Iterable<String> secrets,
  Iterable<String>? checks,
  CanaryModels Function(ProviderCanaryConfig config) connect = connectProvider,
}) async {
  if (config.apiKey?.trim().isEmpty != false ||
      config.model?.trim().isEmpty != false) {
    throw ArgumentError('Provider canary configuration is incomplete.');
  }
  final selected = (checks ?? canaryChecks.keys).toList();
  for (final name in selected) {
    if (!canaryChecks.containsKey(name)) {
      throw ArgumentError('Unknown check "$name".');
    }
  }
  final allSecrets = {config.apiKey!.trim(), ...secrets};
  void safeLog(String line) => log(redactSecrets(line, allSecrets));
  final id = 'provider=${config.name} model=${config.model}';
  final total = CanaryUsage();
  var passed = 0;
  var failed = 0;
  safeLog('RUN startedAt=${DateTime.now().toUtc().toIso8601String()} $id');
  final models = connect(config);
  try {
    for (final name in selected) {
      final context = CanaryContext(config, models);
      final stopwatch = Stopwatch()..start();
      String outcome;
      try {
        final detail = redactSecrets(
          await canaryChecks[name]!(context),
          allSecrets,
        );
        outcome = 'PASS check=$name detail=${jsonEncode(detail)}';
        passed++;
      } on _NotRun catch (reason) {
        final safeReason = redactSecrets(reason.message, allSecrets);
        safeLog('NOT RUN check=$name $id reason=${jsonEncode(safeReason)}');
        continue;
      } catch (error) {
        outcome = 'FAIL check=$name ${describeFailure(error, allSecrets)}';
        failed++;
      }
      total.add(context.usage);
      safeLog(
        '$outcome $id elapsedMs=${stopwatch.elapsedMilliseconds} '
        '${context.usage}',
      );
    }
  } finally {
    models.dispose?.call();
  }
  safeLog(
    'TOTAL completedAt=${DateTime.now().toUtc().toIso8601String()} $id '
    'passed=$passed failed=$failed $total',
  );
  return (passed: passed, failed: failed);
}

/// Describes [error] for a log: its type, HTTP status, provider error type and
/// code, and message.
///
/// The URL, headers, response body and cause of an [AiApiCallError] are left
/// out, because they can hold a credential. [secrets] are removed before the
/// message is cut to 500 characters, so a cut never leaves part of a key.
String describeFailure(Object error, Iterable<String> secrets) {
  var cause = error;
  while (cause is AiRetryError) {
    cause = cause.lastError;
  }
  final message = switch (cause) {
    _CheckFailed(:final message) => message,
    AiSdkError(:final message) => message,
    _ => '$cause',
  };
  String clean(String value) =>
      redactSecrets(value, secrets).replaceAll(RegExp(r'\s+'), ' ').trim();
  final safe = clean(message);
  final line = [
    'error=${cause is _CheckFailed ? 'CheckFailed' : cause.runtimeType}',
    if (cause is AiApiCallError) ...[
      'status=${cause.statusCode ?? 'none'}',
      if (cause.type != null) 'type=${clean(cause.type!)}',
      if (cause.code != null) 'code=${clean(cause.code!)}',
    ],
    'message=${jsonEncode(safe.length > 500 ? '${safe.substring(0, 500)}…' : safe)}',
  ].join(' ');
  return redactSecrets(line, secrets);
}

/// Replaces every known form of [secrets] in [text], and anything else that
/// looks like an OpenAI, Anthropic or Google API key.
String redactSecrets(String text, Iterable<String> secrets) {
  var safe = text;
  final forms = <String>{};
  for (final secret in secrets) {
    if (secret.isEmpty) continue;
    final json = jsonEncode(secret);
    final jsonInner = json.substring(1, json.length - 1);
    final doubleJson = jsonEncode(jsonInner);
    final doubleJsonInner = doubleJson.substring(1, doubleJson.length - 1);
    final bytes = utf8.encode(secret);
    final b64 = base64Encode(bytes);
    final b64Unpadded = b64.replaceAll('=', '');
    final b64Url = base64UrlEncode(bytes);
    final b64UrlUnpadded = b64Url.replaceAll('=', '');
    forms.addAll([
      secret,
      jsonInner,
      jsonInner.replaceAll('/', r'\/'),
      doubleJsonInner,
      Uri.encodeComponent(secret),
      Uri.encodeQueryComponent(secret),
      Uri.encodeFull(secret),
      b64,
      b64.replaceAll('/', r'\/'),
      b64Unpadded,
      b64Unpadded.replaceAll('/', r'\/'),
      b64Url,
      b64UrlUnpadded,
    ]);
  }
  final sorted = forms.where((form) => form.isNotEmpty).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final form in sorted) {
    safe = safe.replaceAll(
      RegExp(RegExp.escape(form), caseSensitive: false),
      '<redacted>',
    );
  }
  // Providers can echo a shortened key, such as `sk-ab***yz`.
  return safe.replaceAll(
    RegExp(r'\b(sk-|AIza|AQ\.)[\w.*…•-]{4,}', caseSensitive: false),
    '<redacted>',
  );
}

/// Requests and tokens of one check, or of a whole run.
class CanaryUsage {
  int requests = 0;
  int requestsWithoutUsage = 0;
  int inputTokens = 0;

  /// Includes [reasoningTokens].
  int outputTokens = 0;
  int reasoningTokens = 0;

  void addTokens(LanguageModelV4Usage usage) {
    if (usage.inputTokens.total == null && usage.outputTokens.total == null) {
      return;
    }
    requestsWithoutUsage--;
    inputTokens += usage.inputTokens.total ?? 0;
    outputTokens += usage.outputTokens.total ?? 0;
    reasoningTokens += usage.outputTokens.reasoning ?? 0;
  }

  void add(CanaryUsage other) {
    requests += other.requests;
    requestsWithoutUsage += other.requestsWithoutUsage;
    inputTokens += other.inputTokens;
    outputTokens += other.outputTokens;
    reasoningTokens += other.reasoningTokens;
  }

  @override
  String toString() =>
      'requests=$requests requestsWithoutUsage=$requestsWithoutUsage '
      'inputTokens=$inputTokens outputTokens=$outputTokens '
      'reasoningTokens=$reasoningTokens';
}

/// What a check needs: the models, and a record of what was sent and used.
class CanaryContext {
  CanaryContext(this.config, this.models);

  final ProviderCanaryConfig config;
  final CanaryModels models;
  final usage = CanaryUsage();

  /// JSON of each request body that the language model adapter reported.
  final requestBodies = <String>[];

  late final LanguageModelV4 model = languageModel(config.model!);

  LanguageModelV4 languageModel(String modelId) => wrapLanguageModel(
    model: models.language(modelId),
    middleware: _Recorder(this),
  );

  void _countRequest() {
    usage.requests++;
    usage.requestsWithoutUsage++;
  }
}

class _Recorder extends LanguageModelMiddlewareBase {
  const _Recorder(this.context);

  final CanaryContext context;

  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    context._countRequest();
    final result = await doGenerate(options);
    context.requestBodies.add(jsonEncode(result.request?.body));
    context.usage.addTokens(result.usage);
    return result;
  }

  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    context._countRequest();
    final result = await doStream(options);
    context.requestBodies.add(jsonEncode(result.request?.body));
    var countedUsage = false;
    return LanguageModelV4StreamResult(
      stream: result.stream.map((part) {
        if (part is StreamPartFinish &&
            !countedUsage &&
            (part.usage.inputTokens.total != null ||
                part.usage.outputTokens.total != null)) {
          countedUsage = true;
          context.usage.addTokens(part.usage);
        }
        return part;
      }),
      warnings: result.warnings,
      request: result.request,
      response: result.response,
    );
  }
}

/// Every check by name. Each returns a short description of its evidence.
const canaryChecks = <String, Future<String> Function(CanaryContext context)>{
  'text': _text,
  'stream': _stream,
  'structured-output': _structuredOutput,
  'tool-loop': _toolLoop,
  'stream-tool-loop': _streamToolLoop,
  'stream-no-argument-tool': _streamNoArgumentTool,
  'reasoning-replay': _reasoningReplay,
  'cancel-stream': _cancelStream,
  'unknown-model': _unknownModel,
  'embeddings': _embeddings,
  'speech': _speech,
};

const _timeout = TimeoutConfiguration(
  total: Duration(minutes: 2),
  step: Duration(seconds: 60),
  tool: Duration(seconds: 30),
);

/// Current models think by default, and thinking counts against this limit.
const _maxOutputTokens = 4096;

/// Sends no system prompt and no other setting.
Future<String> _text(CanaryContext context) async {
  final result = await generateText(
    model: context.model,
    prompt: 'Reply with the single word READY.',
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  _require(
    result.text.contains('READY'),
    'the text was ${jsonEncode(result.text)}, not READY',
  );
  _require(
    result.finishReason == LanguageModelV4FinishReason.stop,
    'the finish reason was ${result.finishReason}',
  );
  _requireUsage(context);
  return 'no system prompt, text=${result.text.trim()}';
}

/// Sends a system prompt, and expects its effect in the streamed text.
Future<String> _stream(CanaryContext context) async {
  final result = await streamText(
    model: context.model,
    instructions: 'End every answer with the word HERON.',
    prompt: 'Write the numbers from 1 to 60 in digits, separated by commas.',
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  final chunks = await result.textStream.toList();
  final nonEmptyChunks = chunks.where((chunk) => chunk.isNotEmpty).length;
  final text = chunks.join();
  _require(text.isNotEmpty, 'the text stream was empty');
  _require(nonEmptyChunks > 1, 'the text came in one chunk');
  _require(
    text.contains('60') && text.contains('HERON'),
    'the streamed text was incomplete: ${jsonEncode(text)}',
  );
  _require(
    await result.text == text,
    'the streamed text did not match the final text',
  );
  _requireUsage(context);
  return 'chunks=$nonEmptyChunks';
}

Future<String> _structuredOutput(CanaryContext context) async {
  final result = await generateText<Map<String, dynamic>>(
    model: context.model,
    prompt:
        'Extract the order: "Order 4417 is for three blue mugs and one red '
        'teapot."',
    maxOutputTokens: _maxOutputTokens,
    output: Output.object(
      schema: _schema({
        'orderId': {'type': 'integer'},
        'items': {
          'type': 'array',
          'items': _objectSchema({
            'name': {'type': 'string'},
            'quantity': {'type': 'integer'},
          }),
        },
      }),
    ),
    maxRetries: 0,
    timeout: _timeout,
  );
  final output = result.output;
  final quantities = [
    for (final item in output['items'] as List) (item as Map)['quantity'],
  ];
  _require(
    output['orderId'] == 4417 && jsonEncode(quantities) == '[3,1]',
    'the object was ${jsonEncode(output)}',
  );
  return 'object=${jsonEncode(output)}';
}

const _question =
    'My name is Ada. Which seat do I have? First get my ticket number, then find the seat for '
    'that ticket. Call each tool once. Reply with the seat exactly as the '
    'tool gave it.';

/// Needs some thought before the first call, because a model that adapts its
/// thinking to the question skips it for [_question]. The answer is Ada.
const _puzzle =
    'Ada, Ben, Cyd and Dee stand in a queue. Dee is directly behind Ben. Cyd '
    'is neither first nor last. Ada is not first. Work out who is last. Then '
    'use the tools to look up the seat of that person: call get_ticket with '
    'their name, and find_seat with the ticket number that it returns. Call '
    'each tool once. Reply with the seat exactly as the tool gave it.';
const _ticket = 'TK-7319';
const _seat = '14F-heron';

/// Two tools, where the second needs the result of the first. The model cannot
/// know either result, so the final text proves that both calls worked.
///
/// The first tool takes no arguments, or the passenger's name when
/// [ticketNeedsName] is set.
class _SeatTools {
  _SeatTools({this.ticketNeedsName = false});

  final bool ticketNeedsName;

  /// The calls that ran, in order.
  final calls = <String>[];

  late final ticketCall = ticketNeedsName ? 'get_ticket Ada' : 'get_ticket';
  late final bothCalls = [ticketCall, 'find_seat $_ticket'];

  late final ToolSet tools = {
    'get_ticket': tool<Map<String, dynamic>, String>(
      description: 'Returns the ticket number of the user.',
      inputSchema: _schema({
        if (ticketNeedsName) 'passenger': {'type': 'string'},
      }),
      execute: (input, _) async {
        calls.add(
          ticketNeedsName
              ? 'get_ticket ${input['passenger']}'
              : ['get_ticket', ...input.values].join(' '),
        );
        return _ticket;
      },
    ),
    'find_seat': tool<Map<String, dynamic>, String>(
      description: 'Returns the seat for a ticket number.',
      inputSchema: _schema(const {
        'ticket': {'type': 'string'},
      }),
      execute: (input, _) async {
        calls.add('find_seat ${input['ticket']}');
        return _seat;
      },
    ),
  };

  void requireCalls(
    List<String> expected,
    List<LanguageModelV4ToolResultPart> results,
    String text,
  ) {
    for (final result in results.where((result) => result.isError)) {
      final output = result.output;
      throw _CheckFailed(
        'the ${result.toolName} call failed: '
        '${output is ToolResultOutputText ? output.text : output.runtimeType}',
      );
    }
    _require(
      jsonEncode(calls) == jsonEncode(expected),
      'the tool calls were $calls, not $expected, and the text was '
      '${jsonEncode(text)}',
    );
  }

  void requireAnswer(String text) => _require(
    text.contains(_seat),
    'the answer did not have the seat: ${jsonEncode(text)}',
  );
}

Future<String> _toolLoop(CanaryContext context) async {
  final seat = _SeatTools();
  final result = await generateText(
    model: context.model,
    prompt: _question,
    tools: seat.tools,
    maxSteps: 4,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  seat.requireCalls(seat.bothCalls, result.toolResults, result.text);
  seat.requireAnswer(result.text);
  return 'steps=${result.steps.length}';
}

Future<String> _streamToolLoop(CanaryContext context) async {
  final seat = _SeatTools(ticketNeedsName: true);
  final result = await streamText(
    model: context.model,
    prompt: _question,
    tools: seat.tools,
    maxSteps: 4,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  final streamed = await result.textStream.join();
  seat.requireCalls(seat.bothCalls, await result.toolResults, streamed);
  seat.requireAnswer(streamed);
  _require(
    streamed.endsWith(await result.text),
    'the streamed text did not end with the final text',
  );
  return 'steps=${(await result.steps).length}';
}

/// Streams a call that has no arguments, which some providers send as no JSON
/// at all.
Future<String> _streamNoArgumentTool(CanaryContext context) async {
  final seat = _SeatTools();
  final result = await streamText(
    model: context.model,
    prompt: 'What is my ticket number? Use the tool.',
    tools: {'get_ticket': seat.tools['get_ticket']!},
    maxSteps: 2,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  final text = await result.textStream.join();
  seat.requireCalls([seat.ticketCall], await result.toolResults, text);
  _require(
    text.contains(_ticket),
    'the answer did not have the ticket: ${jsonEncode(text)}',
  );
  return 'steps=${(await result.steps).length}';
}

/// Stops after a streamed step that reasoned and called a tool, saves the
/// history as JSON, and continues from the JSON. Then does so again for a
/// follow-up question.
///
/// The provider checks its signature when the history comes back, so this
/// fails when the SDK loses or changes one.
Future<String> _reasoningReplay(CanaryContext context) async {
  final seat = _SeatTools(ticketNeedsName: true);
  // Only OpenAI needs a native option: it returns no reasoning without it.
  final providerOptions = context.config.name == 'openai'
      ? {
          'openai': const OpenAILanguageModelOptions(
            reasoningSummary: 'auto',
          ).toMap(),
        }
      : null;

  final first = await streamText(
    model: context.model,
    prompt: _puzzle,
    tools: seat.tools,
    reasoning: LanguageModelV4Reasoning.high,
    providerOptions: providerOptions,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  final firstText = await first.textStream.join();
  seat.requireCalls([seat.ticketCall], await first.toolResults, firstText);
  final history = [
    const LanguageModelV4Message(
      role: LanguageModelV4Role.user,
      content: [LanguageModelV4TextPart(text: _puzzle)],
    ),
    ...(await first.response).messages,
  ];
  final signatures = _signatures(history);
  _require(
    signatures.isNotEmpty,
    'the model returned no signature, so the replay proves nothing',
  );

  final sentBefore = context.requestBodies.length;
  final second = await generateText(
    model: context.model,
    messages: _throughJson(history),
    tools: seat.tools,
    reasoning: LanguageModelV4Reasoning.high,
    providerOptions: providerOptions,
    maxSteps: 3,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  _require(
    signatures.every(context.requestBodies[sentBefore].contains),
    'the replayed request did not have every signature',
  );
  seat.requireCalls(seat.bothCalls, second.toolResults, second.text);
  seat.requireAnswer(second.text);

  final fullHistory = [...history, ...second.responseMessages];
  final allSignatures = _signatures(fullHistory);
  final sentBeforeThird = context.requestBodies.length;
  final third = await generateText(
    model: context.model,
    messages: [
      ..._throughJson(fullHistory),
      const ModelMessage(
        role: ModelMessageRole.user,
        content:
            'What was the ticket number? Reply from memory, without tools.',
      ),
    ],
    tools: seat.tools,
    reasoning: LanguageModelV4Reasoning.high,
    providerOptions: providerOptions,
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
  );
  _require(
    allSignatures.every(context.requestBodies[sentBeforeThird].contains),
    'the follow-up request did not have every signature',
  );
  _require(
    third.text.contains(_ticket),
    'the follow-up did not have the ticket: ${jsonEncode(third.text)}',
  );
  return 'signatures=${signatures.length}';
}

/// The opaque values that a provider wants back unchanged.
Set<String> _signatures(List<LanguageModelV4Message> messages) => {
  for (final part in messages.expand((message) => message.content))
    ...switch (part) {
      LanguageModelV4ReasoningPart(:final signature, :final providerOptions) =>
        [
          signature,
          providerOptions?['id'], // OpenAI generate
          ..._openAiReasoningTokens(providerOptions?['raw']),
          ..._openAiReasoningTokens(
            providerOptions?['openai'] is Map
                ? (providerOptions!['openai'] as Map)['raw']
                : null,
          ),
          providerOptions?['anthropic']?['redactedData'],
          providerOptions?['google']?['thoughtSignature'],
        ],
      LanguageModelV4RedactedReasoningPart(:final data) => [
        utf8.decode(data, allowMalformed: true),
      ],
      LanguageModelV4TextPart(:final providerOptions) ||
      LanguageModelV4ToolCallPart(
        :final providerOptions,
      ) => [providerOptions?['google']?['thoughtSignature']],
      _ => const <Object?>[],
    }.whereType<String>().where((value) => value.isNotEmpty),
};

List<Object?> _openAiReasoningTokens(Object? raw) =>
    raw is Map ? [raw['id'], raw['encrypted_content']] : const <Object?>[];

/// Encodes [messages] to a JSON string and reads them back, like an app that
/// stores a chat. Covers the parts that these checks produce.
List<ModelMessage> _throughJson(List<LanguageModelV4Message> messages) {
  final stored = jsonEncode([
    for (final message in messages)
      {
        'role': message.role.name,
        'parts': [
          for (final part in message.content)
            switch (part) {
              LanguageModelV4TextPart() => {
                'type': 'text',
                'text': part.text,
                'options': part.providerOptions,
              },
              LanguageModelV4ReasoningPart() => {
                'type': 'reasoning',
                'text': part.text,
                'signature': part.signature,
                'options': part.providerOptions,
              },
              LanguageModelV4RedactedReasoningPart() => {
                'type': 'redacted',
                'data': base64Encode(part.data),
                'options': part.providerOptions,
              },
              LanguageModelV4ToolCallPart() => {
                'type': 'call',
                'id': part.toolCallId,
                'tool': part.toolName,
                'input': part.input,
                'options': part.providerOptions,
              },
              LanguageModelV4ToolResultPart(
                output: ToolResultOutputText(:final text),
              ) =>
                {
                  'type': 'result',
                  'id': part.toolCallId,
                  'tool': part.toolName,
                  'text': text,
                  'options': part.providerOptions,
                },
              _ => throw _CheckFailed('cannot store a ${part.runtimeType}'),
            },
        ],
      },
  ]);
  return [
    for (final message in jsonDecode(stored) as List)
      ModelMessage.parts(
        role: ModelMessageRole.values.byName(message['role'] as String),
        parts: [
          for (final part in message['parts'] as List)
            switch (part['type']) {
              'text' => LanguageModelV4TextPart(
                text: part['text'] as String,
                providerOptions: part['options'] as Map<String, dynamic>?,
              ),
              'reasoning' => LanguageModelV4ReasoningPart(
                text: part['text'] as String,
                signature: part['signature'] as String?,
                providerOptions: part['options'] as Map<String, dynamic>?,
              ),
              'redacted' => LanguageModelV4RedactedReasoningPart(
                data: base64Decode(part['data'] as String),
                providerOptions: part['options'] as Map<String, dynamic>?,
              ),
              'call' => LanguageModelV4ToolCallPart(
                toolCallId: part['id'] as String,
                toolName: part['tool'] as String,
                input: part['input'] as Object,
                providerOptions: part['options'] as Map<String, dynamic>?,
              ),
              _ => LanguageModelV4ToolResultPart(
                toolCallId: part['id'] as String,
                toolName: part['tool'] as String,
                output: ToolResultOutputText(part['text'] as String),
                providerOptions: part['options'] as Map<String, dynamic>?,
              ),
            },
        ],
      ),
  ];
}

Future<String> _cancelStream(CanaryContext context) async {
  const cancelDeadline = Duration(seconds: 10);
  final token = CancellationToken();
  final result = await streamText(
    model: context.model,
    prompt: 'Write the numbers from 1 to 400 as English words.',
    maxOutputTokens: _maxOutputTokens,
    maxRetries: 0,
    timeout: _timeout,
    abortSignal: token,
  );
  final outcome = result.text.then<Object>(
    (text) => text,
    onError: (Object error) => error,
  );
  var characters = 0;
  final sinceCancel = Stopwatch();
  final iterator = StreamIterator(result.textStream);
  try {
    while (true) {
      final hasNext = sinceCancel.isRunning
          ? await iterator.moveNext().timeout(
              _remaining(cancelDeadline, sinceCancel.elapsed),
              onTimeout: () => throw const _CheckFailed(
                'the stream did not end within 10 seconds of cancellation',
              ),
            )
          : await iterator.moveNext();
      if (!hasNext) break;
      final chunk = iterator.current;
      if (!sinceCancel.isRunning) {
        characters = chunk.length;
        token.cancel();
        sinceCancel.start();
      }
    }
  } on AiOperationCancelledError {
    // Expected. The final text below says how the stream ended.
  } finally {
    await iterator.cancel();
  }
  _require(characters > 0, 'no text came before the cancellation');
  final end = await outcome.timeout(
    _remaining(cancelDeadline, sinceCancel.elapsed),
    onTimeout: () => const _CheckFailed(
      'the stream did not end within 10 seconds of cancellation',
    ),
  );
  if (end is String) {
    throw const _CheckFailed('the stream did not end as cancelled');
  }
  if (end is! AiOperationCancelledError) throw end;
  return 'charactersBeforeCancel=$characters '
      'endedAfterMs=${sinceCancel.elapsedMilliseconds}';
}

Duration _remaining(Duration limit, Duration elapsed) {
  final left = limit - elapsed;
  return left.isNegative ? Duration.zero : left;
}

Future<String> _unknownModel(CanaryContext context) async {
  final id = '${context.config.model}-does-not-exist';
  try {
    await generateText(
      model: context.languageModel(id),
      prompt: 'Reply with the single word READY.',
      maxOutputTokens: _maxOutputTokens,
      maxRetries: 0,
      timeout: _timeout,
    );
  } on AiApiCallError catch (error) {
    final status = error.statusCode;
    if ((status != 400 && status != 404) || !error.message.contains(id)) {
      rethrow;
    }
    return 'status=$status and the message names the model';
  }
  throw const _CheckFailed('a model that does not exist gave an answer');
}

Future<String> _embeddings(CanaryContext context) async {
  final create = context.models.embedding;
  final id = context.config.embeddingModel;
  if (create == null || id == null) {
    throw const _NotRun('no embedding model is configured');
  }
  context._countRequest();
  final result = await embedMany(
    model: create(id),
    values: const [
      'A cat sleeps on the sofa.',
      'A kitten naps on the couch.',
      'The central bank raised interest rates.',
    ],
    timeout: const Duration(minutes: 1),
  );
  if (result.usage?.tokens case final tokens?) {
    context.usage.addTokens(
      LanguageModelV4Usage(
        inputTokens: LanguageModelV4InputTokenUsage(total: tokens),
      ),
    );
  }
  final [cat, kitten, bank] = [
    for (final entry in result.embeddings) entry.embedding,
  ];
  final near = cosineSimilarity(cat, kitten);
  final far = cosineSimilarity(cat, bank);
  _require(
    near > far,
    'similar texts scored $near, and different texts scored $far',
  );
  return 'embeddingModel=$id dimensions=${cat.length} '
      'similar=${near.toStringAsFixed(3)} different=${far.toStringAsFixed(3)}';
}

Future<String> _speech(CanaryContext context) async {
  final create = context.models.speech;
  final id = context.config.speechModel;
  if (create == null || id == null) {
    throw const _NotRun('no speech model is configured');
  }
  context._countRequest();
  final result = await generateSpeech(
    model: create(id),
    text: 'The train to the coast leaves at half past nine.',
    timeout: const Duration(minutes: 1),
  );
  final audio = result.audio;
  String tag(int start) =>
      latin1.decode(audio.sublist(start, start + 4), allowInvalid: true);
  _require(
    audio.length > 44 && tag(0) == 'RIFF' && tag(8) == 'WAVE',
    'the audio was not a WAV file, but ${audio.length} bytes of '
    '${result.mediaType}',
  );
  final bytesPerSecond = ByteData.sublistView(
    audio,
  ).getUint32(28, Endian.little);
  final seconds = (audio.length - 44) / bytesPerSecond;
  _require(seconds > 1 && seconds < 15, 'the audio was $seconds seconds long');
  _require(audio.skip(44).toSet().length > 16, 'the audio was silent');
  return 'speechModel=$id mediaType=${result.mediaType} '
      'seconds=${seconds.toStringAsFixed(1)}';
}

Schema<Map<String, dynamic>> _schema(Map<String, Object?> properties) =>
    Schema(jsonSchema: _objectSchema(properties), fromJson: (json) => json);

Map<String, dynamic> _objectSchema(Map<String, Object?> properties) => {
  'type': 'object',
  'properties': properties,
  'required': properties.keys.toList(),
  'additionalProperties': false,
};

void _requireUsage(CanaryContext context) => _require(
  context.usage.inputTokens > 0 && context.usage.outputTokens > 0,
  'the token usage was missing',
);

void _require(bool condition, String message) {
  if (!condition) throw _CheckFailed(message);
}

/// The provider answered, but not as the check needs.
class _CheckFailed implements Exception {
  const _CheckFailed(this.message);

  final String message;
}

/// The check does not apply to this configuration.
class _NotRun implements Exception {
  const _NotRun(this.message);

  final String message;
}
