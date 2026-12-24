import 'dart:async';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'schema_validation.dart';

/// The function that a tool runs, for the `execute` of [tool].
///
/// It gets the input after [Schema.fromJson]. The model reads a returned
/// [String] as it is, and any other value as JSON. When it returns a [Stream],
/// each value is a newer version of the result, and the model reads the last
/// one.
///
/// When it throws, the model reads the error's `toString`, and the run goes on.
/// An [AiOperationCancelledError] or a [TimeoutException] ends the run instead.
/// In an app for others, keep private data out of the error.
typedef ToolExecutor<INPUT, OUTPUT> =
    Future<OUTPUT> Function(INPUT input, ToolExecutionOptions options);

/// Like [ToolExecutor], with the context that you gave to [toolWithContext].
typedef ToolContextExecutor<INPUT, OUTPUT, CONTEXT> =
    Future<OUTPUT> Function(
      INPUT input,
      CONTEXT context,
      ToolExecutionOptions options,
    );

/// A [ToolExecutor] without its types, for [Tool.executeDynamic].
typedef UntypedToolExecutor =
    Future<Object?> Function(Object? input, ToolExecutionOptions options);

/// Holds the context of a tool, as it arrives in
/// [ToolExecutionOptions.toolContext].
///
/// [toolWithContext] takes the value out for you.
class ToolExecutionContext<T> {
  /// Wraps [value]. The SDK does this for a tool with a bound context.
  const ToolExecutionContext(this.value);

  /// The context as you gave it to [tool] or [toolWithContext].
  final T value;
}

/// Stops a run, and tells a tool that its run was stopped.
///
/// Pass it as `abortSignal`, and call [cancel] to stop:
///
/// ```dart
/// final stop = CancellationToken();
/// final result = await streamText(
///   model: model,
///   prompt: 'Tell me a long story.',
///   abortSignal: stop,
/// );
/// // Later, for example when the user taps a button:
/// stop.cancel();
/// ```
///
/// The futures of the run then fail with an [AiOperationCancelledError]. A
/// token cannot be reset, so use a new one for the next run.
///
/// A running tool is not stopped by force. A tool that takes long should check
/// [isCancelled], or listen to [cancellationEvents], and end early.
class CancellationToken implements ObservableAbortSignal {
  /// Creates a token that is not cancelled. It needs no dispose.
  CancellationToken() {
    _completer = Completer<void>();
  }

  late final Completer<void> _completer;
  StreamController<void>? _events;
  bool _isCancelled = false;

  /// Whether this token has been cancelled.
  @override
  bool get isCancelled => _isCancelled;

  /// A future that completes when cancellation is requested.
  @override
  Future<void> get onCancelled => _completer.future;

  /// A cancellable subscription for observers with a shorter lifetime than
  /// this token. Late subscribers receive one event if already cancelled.
  @override
  Stream<void> get cancellationEvents => isCancelled
      ? Stream<void>.value(null)
      : (_events ??= StreamController<void>.broadcast(sync: true)).stream;

  /// Cancel the operation.  Idempotent — safe to call multiple times.
  void cancel() {
    if (!_isCancelled) {
      _isCancelled = true;
      if (!_completer.isCompleted) _completer.complete();
      if (_events case final events?) {
        events.add(null);
        unawaited(events.close());
      }
    }
  }
}

/// What a tool gets besides its input.
class ToolExecutionOptions {
  /// Creates options. The SDK makes these; create them yourself only to call a
  /// tool in a test.
  const ToolExecutionOptions({
    this.toolCallId,
    this.messages,
    this.abortSignal,
    this.runtimeContext,
    this.generationContext,
    this.toolContext,
  });

  /// The id of this call. A repeated request can have the same id, so it fits
  /// as a key against doing the work twice. The SDK always sets it.
  final String? toolCallId;

  /// The history up to this call, with the message that holds the call. The SDK
  /// always sets it.
  final List<LanguageModelV4Message>? messages;

  /// Cancelled when the run is cancelled, fails or times out.
  ///
  /// The SDK always sets it, also when the caller passed no `abortSignal`. It
  /// is not the caller's own token: it belongs to this run.
  final CancellationToken? abortSignal;

  /// The `runtimeContext` that was given to [generateText] or [streamText], or
  /// null.
  final Map<String, Object?>? runtimeContext;

  /// The `generationContext` that was given to the run. Without one, it is the
  /// `runtimeContext`. It is never sent to the provider.
  final Object? generationContext;

  /// The context that is bound to this tool, wrapped in a
  /// [ToolExecutionContext], or null when there is none. It is never sent to
  /// the provider.
  final Object? toolContext;
}

/// Decides, from its input, whether a tool call needs the user's approval.
///
/// When it throws, the tool does not run, and the model reads the error.
typedef ToolNeedsApproval<INPUT> =
    FutureOr<bool> Function(INPUT input, ToolExecutionOptions options);

/// A [ToolNeedsApproval] without its types, for [Tool.needsApprovalDynamic].
typedef UntypedToolNeedsApproval =
    FutureOr<bool> Function(Object? input, ToolExecutionOptions options);

/// How the core decides whether a tool call requires user approval.
enum ToolApprovalPolicy {
  /// Execute without asking for approval.
  never,

  /// Ask only when the tool's `needsApproval` returns true. A tool without
  /// `needsApproval` runs without a question.
  ///
  /// As the policy of a run, it also replaces a tool's own [always]. Such a
  /// tool then runs without a question, unless it has a `needsApproval`.
  conditional,

  /// Require approval for every call.
  always,
}

/// Chooses the policy for one call, from the tool's name and the input as the
/// model sent it.
///
/// Return null to use the `approvalPolicy` of the run, or else the tool's own.
typedef ToolApprovalPolicySelector =
    ToolApprovalPolicy? Function(String toolName, Object input);

/// An example of a tool's input, to show the model how to fill it.
///
/// The examples go to the provider with the tool. For a provider that does not
/// use them, add [addToolInputExamplesMiddleware].
class ToolInputExample {
  /// Creates an example.
  const ToolInputExample({required this.input});

  /// The input as JSON. It is not checked against the tool's schema.
  final Map<String, dynamic> input;
}

/// A JSON schema for the model, together with the code that turns the model's
/// JSON into a [T].
///
/// ```dart
/// final recipe = Schema<Recipe>(
///   jsonSchema: const {
///     'type': 'object',
///     'properties': {'name': {'type': 'string'}},
///     'required': ['name'],
///   },
///   fromJson: (json) => Recipe(json['name'] as String),
/// );
/// ```
///
/// The model does not have to follow the schema. Without a [validator], only
/// the code in `fromJson` finds a wrong answer.
class Schema<T> {
  /// Creates a schema. `fromJson` turns the decoded JSON into a [T], and throws
  /// when it cannot.
  const Schema({
    required this.jsonSchema,
    required T Function(Map<String, dynamic>) fromJson,
    this.validator,
  }) : _decoder = fromJson;

  /// Creates a schema that never has a [validator].
  const Schema.decoderOnly({
    required this.jsonSchema,
    required T Function(Map<String, dynamic>) fromJson,
  }) : _decoder = fromJson,
       validator = null;

  /// The JSON schema that goes to the provider.
  final Map<String, dynamic> jsonSchema;
  final T Function(Map<String, dynamic>) _decoder;

  /// Checks the JSON before it is converted. Null means that nothing but the
  /// conversion checks it.
  ///
  /// The package `ai_sdk_json_schema` has one that follows [jsonSchema].
  final SchemaValidator? validator;

  /// Checks [value] with the [validator] and converts it.
  ///
  /// Throws a [SchemaValidationException] when the validator finds a fault, and
  /// whatever your own conversion throws.
  T fromJson(Map<String, dynamic> value) {
    final issues =
        validator?.validate(value) ?? const <SchemaValidationIssue>[];
    if (issues.isNotEmpty) throw SchemaValidationException(issues);
    return _decoder(value);
  }
}

/// A function that the model can call.
///
/// Make one with [tool], [toolWithContext] or [dynamicTool]. The constructor of
/// this class is for a constant tool, or for a tool that wraps another one.
class Tool<INPUT, OUTPUT> {
  /// Creates a tool from its parts.
  ///
  /// To wrap a tool, pass its [executeDynamic], [needsApprovalDynamic] and
  /// [approvalPolicy]. The two functions take any input. Pass all three: a
  /// copy that leaves out the approval function or the policy can run without
  /// a question where the wrapped tool asks.
  ///
  /// When you pass [execute] and [executeDynamic], a run calls
  /// [executeDynamic]. When you pass [needsApproval] and [needsApprovalDynamic],
  /// a call needs approval when one of them says so.
  ///
  /// Without an [approvalPolicy], it is [ToolApprovalPolicy.conditional] for a
  /// tool with one of these approval functions, and [ToolApprovalPolicy.never]
  /// for a tool with none.
  const Tool({
    required this.inputSchema,
    this.description,
    this.execute,
    UntypedToolExecutor? executeDynamic,
    this.strict,
    this.inputExamples = const [],
    this.needsApproval,
    UntypedToolNeedsApproval? needsApprovalDynamic,
    ToolApprovalPolicy? approvalPolicy,
    this.dynamic = false,
    this.toolContext,
    this.toolContextIsBound = false,
  }) : _executeDynamic = executeDynamic,
       _needsApprovalDynamic = needsApprovalDynamic,
       _approvalPolicy = approvalPolicy;

  /// Tells the model what the tool does and when to use it.
  final String? description;

  /// The form of the input. An input that it refuses does not reach the tool,
  /// and the model reads the error.
  final Schema<INPUT> inputSchema;

  /// The function with its types. A run calls it through [executeDynamic].
  final ToolExecutor<INPUT, OUTPUT>? execute;

  final UntypedToolExecutor? _executeDynamic;

  /// The function that a run calls: the one that was given, or else [execute].
  /// Null when the tool has no code, for example because the app runs it.
  UntypedToolExecutor? get executeDynamic {
    // Only here is INPUT known. Seen as a Tool<dynamic, dynamic>, a tool cannot
    // give out its typed functions.
    final execute = this.execute;
    return _executeDynamic ??
        (execute == null
            ? null
            : (input, options) => execute(input as INPUT, options));
  }

  /// Asks the provider to follow [inputSchema] exactly. Null leaves it to the
  /// provider. Not every provider has this.
  final bool? strict;

  /// Example inputs for the model. See [ToolInputExample].
  final List<ToolInputExample> inputExamples;

  /// The approval function with its types. A run calls it through
  /// [needsApprovalDynamic].
  final ToolNeedsApproval<INPUT>? needsApproval;

  final UntypedToolNeedsApproval? _needsApprovalDynamic;

  /// The approval function that a run calls, when the policy is
  /// [ToolApprovalPolicy.conditional].
  ///
  /// For a tool that has two, it returns true when one of them does.
  UntypedToolNeedsApproval? get needsApprovalDynamic {
    final typed = needsApproval;
    final untyped = _needsApprovalDynamic;
    if (typed == null) return untyped;
    if (untyped == null) {
      return (input, options) => typed(input as INPUT, options);
    }
    return (input, options) async =>
        await untyped(input, options) || await typed(input as INPUT, options);
  }

  final ToolApprovalPolicy? _approvalPolicy;

  /// When to ask the user before this tool runs. An `approvalPolicy` or
  /// `approvalPolicyFor` of the run wins over it.
  ToolApprovalPolicy get approvalPolicy =>
      // Read here, so that an approval function that a subclass gives as an
      // override also counts.
      _approvalPolicy ??
      (needsApprovalDynamic == null
          ? ToolApprovalPolicy.never
          : ToolApprovalPolicy.conditional);

  /// Whether the input skips [inputSchema]. The function then gets the model's
  /// JSON as it is.
  final bool dynamic;

  /// The value that this tool gets in [ToolExecutionOptions.toolContext]. It
  /// counts only when [toolContextIsBound] is true.
  final Object? toolContext;

  /// Whether the tool has a context. It tells a context that is null from no
  /// context.
  final bool toolContextIsBound;
}

/// The tools of a run. The key is the name that the model sees and calls.
typedef ToolSet = Map<String, Tool<dynamic, dynamic>>;

/// Makes a tool that the model can call.
///
/// ```dart
/// final getWeather = tool(
///   description: 'Get the weather in a city.',
///   inputSchema: jsonSchema({
///     'type': 'object',
///     'properties': {'city': {'type': 'string'}},
///     'required': ['city'],
///   }),
///   execute: (input, options) async => 'Sunny in ${input['city']}, 18°C',
/// );
/// ```
///
/// Give it to a run as `tools: {'getWeather': getWeather}`, with a `maxSteps`
/// of more than 1, so that the model can read the result.
///
/// Without [execute], the tool has no code here. See `stopOnToolWithoutExecute`
/// of [generateText] for a tool that the app runs.
///
/// To ask the user first, set [approvalPolicy], or give [needsApproval] to
/// decide for each call. The policy is [ToolApprovalPolicy.conditional] when
/// only [needsApproval] is set, and [ToolApprovalPolicy.never] when neither is.
///
/// [toolContext] arrives in [ToolExecutionOptions.toolContext]. Set
/// [toolContextIsBound] to bind a context that is null.
Tool<INPUT, OUTPUT> tool<INPUT, OUTPUT>({
  required Schema<INPUT> inputSchema,
  String? description,
  ToolExecutor<INPUT, OUTPUT>? execute,
  bool? strict,
  List<ToolInputExample> inputExamples = const [],
  ToolNeedsApproval<INPUT>? needsApproval,
  ToolApprovalPolicy? approvalPolicy,
  Object? toolContext,
  bool toolContextIsBound = false,
}) {
  return Tool<INPUT, OUTPUT>(
    inputSchema: inputSchema,
    description: description,
    execute: execute,
    strict: strict,
    inputExamples: inputExamples,
    needsApproval: needsApproval,
    approvalPolicy: approvalPolicy,
    toolContext: toolContext,
    toolContextIsBound: toolContextIsBound || toolContext != null,
  );
}

/// Makes a tool whose [execute] also gets a value of yours, such as a database
/// or the user's id.
///
/// ```dart
/// final myOrders = toolWithContext(
///   description: 'List the orders of the user.',
///   inputSchema: jsonSchema(const {'type': 'object'}),
///   context: userId,
///   execute: (input, userId, options) async => ordersOf(userId),
/// );
/// ```
///
/// The model never sees [context]. The other arguments are those of [tool].
Tool<INPUT, OUTPUT> toolWithContext<INPUT, OUTPUT, CONTEXT>({
  required Schema<INPUT> inputSchema,
  required CONTEXT context,
  required ToolContextExecutor<INPUT, OUTPUT, CONTEXT> execute,
  String? description,
  bool? strict,
  List<ToolInputExample> inputExamples = const [],
  ToolNeedsApproval<INPUT>? needsApproval,
  ToolApprovalPolicy? approvalPolicy,
}) {
  return tool<INPUT, OUTPUT>(
    inputSchema: inputSchema,
    description: description,
    strict: strict,
    inputExamples: inputExamples,
    needsApproval: needsApproval,
    approvalPolicy: approvalPolicy,
    toolContext: context,
    toolContextIsBound: true,
    execute: (input, options) {
      final boundContext = options.toolContext as ToolExecutionContext<Object?>;
      return execute(input, boundContext.value as CONTEXT, options);
    },
  );
}

/// Makes a [Schema] whose value is the JSON map itself, for when you need no
/// class.
///
/// Nothing checks the map: the model can leave out a required key.
Schema<Map<String, dynamic>> jsonSchema(Map<String, dynamic> schema) {
  return Schema<Map<String, dynamic>>(
    jsonSchema: schema,
    fromJson: (json) => json,
  );
}

/// Makes a tool whose input is not known when you write the code, for example
/// one that a server describes.
///
/// The model is told only that the input is an object. [execute] gets it as the
/// model sent it. With [strict] true, an input that is not a JSON object is
/// refused.
Tool<Object?, OUTPUT> dynamicTool<OUTPUT>({
  String? description,
  ToolExecutor<Object?, OUTPUT>? execute,
  bool? strict,
  List<ToolInputExample> inputExamples = const [],
  ToolNeedsApproval<Object?>? needsApproval,
  ToolApprovalPolicy? approvalPolicy,
}) {
  return Tool<Object?, OUTPUT>(
    inputSchema: Schema<Object?>(
      jsonSchema: const {'type': 'object'},
      fromJson: (json) => json,
    ),
    description: description,
    execute: execute,
    strict: strict,
    inputExamples: inputExamples,
    needsApproval: needsApproval,
    approvalPolicy: approvalPolicy,
    dynamic: true,
  );
}
