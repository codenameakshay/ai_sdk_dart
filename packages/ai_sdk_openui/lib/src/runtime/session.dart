import 'dart:async';
import 'dart:math' show max, min;

import '../iui/functions/shared.dart' show Impure, OpenUiTimeZone;
import '../lang/ast.dart';
import '../lang/js.dart';
import '../lang/parser.dart';
import '../lang/policy.dart';
import '../lang/validation.dart' show ValidationCode;
import '../spec/bound.dart';
import '../spec/library.dart';
import 'errors.dart';
import 'evaluator.dart';
import 'host_actions.dart';
import 'plan_retry.dart';
import 'build_budget.dart';
import 'locale.dart';
import 'queries.dart';
import 'response_bundle.dart';
import 'calculated_defaults.dart';
import 'store.dart';

/// What a click, a submit or a library action asks the host to do. The
/// fields mirror lang-core's `ActionEvent`.
final class ActionEvent {
  const ActionEvent({
    required this.type,
    this.params = const {},
    this.humanFriendlyMessage = '',
    this.formState = const {},
    this.formName,
    this.results = const {},
  });

  /// `@ToAssistant`, a Button without an action, or a legacy action object.
  static const continueConversation = 'continue_conversation';

  /// `@OpenUrl`; the URL is in `params['url']`.
  static const openUrl = 'open_url';

  /// [continueConversation], [openUrl], or a library action name such as
  /// `CopyToClipboard`.
  final String type;
  final Map<String, Object?> params;

  /// The message a [continueConversation] event sends, as the user wrote it.
  final String humanFriendlyMessage;

  /// The enclosing Form's fields, or the whole state outside a Form.
  final Map<String, Object?> formState;
  final String? formName;

  /// The `ActionSuccess.data` of the handled actions that succeeded earlier
  /// in the same plan, by action name.
  final Map<String, Object?> results;
}

/// A prop's action: a step plan, or a legacy `{type, ...}` action object.
final class OpenUiAction {
  OpenUiAction._plan(ActionPlan this._plan, this._slot) : _legacy = null;
  OpenUiAction._legacy(Map<String, Object?> this._legacy, this._slot)
    : _plan = null;
  final ActionPlan? _plan;
  final Map<String, Object?>? _legacy;

  /// The steps that the slot of this action takes; null when it takes any.
  final Set<String>? _slot;

  /// A plan with no steps (an invalid step evaluates to one).
  bool get isEmpty =>
      _plan != null && _plan.steps.isEmpty && _plan.problem == null;
}

/// A `$binding` prop: reading and writing it goes through [OpenUiSession.field].
final class OpenUiBinding {
  const OpenUiBinding._(this._assign);
  final ReactiveAssign _assign;

  /// The bound `$variable`.
  String get variable => _assign.target;
}

/// An evaluated component instance. Its props hold JSON values, nested
/// [OpenUiElement]s, [OpenUiAction]s and [OpenUiBinding]s; never syntax.
final class OpenUiElement {
  OpenUiElement._(this._node, CompiledSchema schema)
    : props = Props._(_node, schema);
  final ElementNode _node;
  String get typeName => _node.typeName;
  String? get statementId => _node.statementId;

  /// Still being written: some of its props may not have streamed in yet.
  bool get isPartial => _node.partial;
  final Props props;
}

/// [v] as a host reads it. [shape] is its JSON Schema, where a param has one:
/// it says which steps an action slot takes.
///
/// [problem] is why a value in [v] is missing, if one is: a slot for an action
/// must not look as if it had none.
Object? _public(
  Object? v,
  CompiledSchema schema, [
  Object? shape,
  String? problem,
]) => switch (v) {
  null when problem != null && _takesAction(shape, schema) =>
    OpenUiAction._plan(ActionPlan.empty.stoppedBy(problem), slotSteps(shape)),
  ElementNode() => OpenUiElement._(v, schema),
  ActionPlan() => OpenUiAction._plan(v, slotSteps(shape)),
  ReactiveAssign() => OpenUiBinding._(v),
  List() => switch (_shape(shape, null)) {
    // `@Each` in a list gives a list in it, which hosts flatten.
    final item => [
      for (final x in v)
        _public(x, schema, item == false ? shape : item, problem),
    ],
  },
  Map() => {
    for (final MapEntry(:key, :value) in v.entries)
      '$key': _public(value, schema, _shape(shape, '$key'), problem),
  },
  _ => v,
};

/// Whether an action fits [shape]: one that has the `type` of a step or of a
/// library action, and not of another record.
bool _takesAction(Object? shape, CompiledSchema schema) =>
    (slotSteps(
          shape,
        )?.every((step) => schema.calls[step]?.kind == CallKind.action) ??
        false) ||
    _options(shape).any((option) => _takesAction(option, schema));

/// Whether a text fits [shape], or an item of it. Content of any kind, such as
/// the children of a Pressable, can have the text that a control sends.
bool _takesText(Object? shape) => switch (_options(shape)) {
  [] =>
    shape is! Map ||
        !shape.containsKey(r'$ref') &&
            switch (shape['type'] ?? 'string') {
              final List<Object?> types => types.contains('string'),
              'array' => _takesText(shape['items']),
              final type => type == 'string',
            },
  final options => options.any(_takesText),
};

List<Object?> _options(Object? shape) => switch (shape) {
  {'anyOf': final List<Object?> options} ||
  {'oneOf': final List<Object?> options} => options,
  _ => const [],
};

/// The JSON Schema that [shape] gives the field [key] of an object, or an
/// item of a list for a null [key]. Null when it can be anything; false when
/// [shape] takes no such object or list. A union gives a union of what its
/// options give.
Object? _shape(Object? shape, String? key) {
  if (shape is! Map) return null;
  final options = shape['anyOf'] ?? shape['oneOf'];
  if (options is List) {
    final shapes = [
      for (final option in options)
        if (_shape(option, key) case final found when found != false) found,
    ];
    if (shapes.isEmpty) return false;
    if (shapes.any((found) => found is! Map)) return null;
    return shapes.length == 1 ? shapes.single : {'anyOf': shapes};
  }
  // A `$ref` is a component here, which is no object or list.
  if (shape.containsKey(r'$ref')) return false;
  final type = shape['type'];
  final kind = key == null ? 'array' : 'object';
  if (type != null && type != kind && !(type is List && type.contains(kind))) {
    return false;
  }
  if (key == null) return shape['items'];
  final properties = shape['properties'];
  return properties is Map && properties.containsKey(key)
      ? properties[key]
      : shape['additionalProperties'];
}

/// Lenient, typed reads of an element's props. A wrong type reads as null.
final class Props {
  Props._(this._node, this._schema);
  final ElementNode _node;
  Map<String, Object?> get _raw => _node.props;
  String get _typeName => _node.typeName;
  final CompiledSchema _schema;
  final Map<String, Object?> _cache = {};

  bool has(String name) => _raw.containsKey(name) && _raw[name] != null;

  Object? operator [](String name) => _cache.putIfAbsent(
    name,
    () =>
        _public(_raw[name], _schema, _shapeOf(name), missingProps(_node)[name]),
  );

  Object? _shapeOf(String name) => _schema.components[_typeName]
      ?.where((param) => param.name == name)
      .firstOrNull
      ?.schema;

  String? string(String name) =>
      this[name] is String ? this[name] as String : null;

  /// A finite number.
  num? number(String name) {
    final v = this[name];
    return v is num && v.isFinite ? v : null;
  }

  bool? boolean(String name) => this[name] is bool ? this[name] as bool : null;

  List<Object?> list(String name) =>
      this[name] is List ? this[name] as List<Object?> : const [];

  /// The elements in a slot, with nested lists (from `@Each`) flattened.
  List<OpenUiElement> elements(String name) => [..._flatElements(this[name])];

  /// Whether no value in the props is missing because of a limit. A host must
  /// not send or store a value of an element that is not complete.
  bool get isComplete => missingProps(_node).isEmpty;

  /// The props in which a value is missing because of a limit.
  Set<String> get incompleteProps => {...missingProps(_node).keys};

  /// Why a text of the element is missing, if one is. It can be the label, and
  /// a control must not send a part of it.
  String? get _missingText => missingProps(_node).entries
      .where((entry) => _takesText(_shapeOf(entry.key)))
      .firstOrNull
      ?.value;

  OpenUiAction? action(String name) {
    final v = this[name];
    final sendsLabel =
        v == null ||
        v is Map &&
            (!Js.truthy(v['type']) ||
                _actionOfType[v['type']] == 'ToAssistant');
    if (missingProps(_node)[name] ?? (sendsLabel ? _missingText : null)
        case final problem?) {
      final plan = v is OpenUiAction ? v._plan : null;
      return OpenUiAction._plan(
        (plan ?? ActionPlan.empty).stoppedBy(problem),
        slotSteps(_shapeOf(name)),
      );
    }
    if (v is OpenUiAction) return v;
    final raw = _raw[name];
    if (raw is Map && raw['steps'] is List) {
      return OpenUiAction._plan(
        ActionPlan(dataSteps(raw)),
        slotSteps(_shapeOf(name)),
      );
    }
    if (v is Map) {
      return OpenUiAction._legacy(v.cast(), slotSteps(_shapeOf(name)));
    }
    return null;
  }

  OpenUiBinding? binding(String name) =>
      this[name] is OpenUiBinding ? this[name] as OpenUiBinding : null;
}

Iterable<OpenUiElement> _flatElements(Object? v) sync* {
  if (v is OpenUiElement) {
    yield v;
  } else if (v is List) {
    for (final x in v) {
      yield* _flatElements(x);
    }
  }
}

/// A form field or `$binding` value with its setter.
final class FieldState {
  const FieldState._(this.value, this._set);
  final Object? value;
  final void Function(Object? value) _set;
  void set(Object? value) => _set(value);
}

typedef _Run = ({
  ActionPhase phase,
  int attempt,
  String? message,
  Object? data,
});
typedef _ActiveAction = ({String base, ActionSpec spec});
typedef _PlanRun = ({ActionPhase phase, int cursor, String? message});
typedef _ActivePlan = ({int cursor, ActionPlan plan});

/// A saved plan that a control's plan goes on with. [plan] has the steps to
/// run now; [corrected] says its stopped step no longer sends what it sent.
typedef _StoppedPlan = ({
  String key,
  _PlanRun run,
  ActionPlan plan,
  bool corrected,
});

/// The action in `ValidationPolicy.allowedActions` that each `type` of an
/// action object runs.
const _actionOfType = {
  ActionEvent.continueConversation: 'ToAssistant',
  ActionEvent.openUrl: 'OpenUrl',
};

/// The step that a slot lists for each `type` of an action object.
final _stepOfType = {
  for (final MapEntry(:key, :value) in actionSteps.entries) value: key,
};

/// The name of [step] in `ValidationPolicy.allowedActions`.
String _actionOf(ActionStep step) => switch (step) {
  RunStep() => 'Run',
  ToAssistantStep() => 'ToAssistant',
  OpenUrlStep() => 'OpenUrl',
  SetStep() => 'Set',
  ResetStep() => 'Reset',
  CustomStep(:final name) => name,
};

const _actionPlansStateKey = '__plans';

/// Beside `__plans`, which older versions read: they skip this entry.
const _planRetriesStateKey = '__retries';

/// The names of the `$variables` filled from a host's record, also
/// beside `__plans`. Without them a restored session would save such a value
/// again with a stopped plan.
const _recordVariablesStateKey = '__records';

/// lang-core `unwrapFieldValue`: form fields store `{value, componentType}`.
Object? _unwrapField(Object? v) =>
    v is Map && v.containsKey('value') ? v['value'] : v;

/// One answer: streaming program text in, an evaluated element tree out.
///
/// Owns the streaming parser cache, the `$state` store, the Query manager
/// and the step executor. Call [update] with the full text on every chunk.
final class OpenUiSession {
  OpenUiSession(
    this.library, {
    List<OpenUiTool> tools = const [],
    Map<String, Object?> initialState = const {},
    this.onError,
    this.onStateUpdate,
    this.onParseResult,
    List<BoundRecord> records = const [],
    String? locale,
    this.actionScope = '',
    this.resolveAction,
    this.policy = const ValidationPolicy(),
    this.clock,
    this.random,
    this.timeZone,
  }) : locale = resolveLocale(locale),
       _tools = {for (final t in tools) t.name: t},
       _initialState = initialState,
       _bound = {for (final r in records) r.variable: Js.normalize(r.value)},
       _parser = StreamParser(
         library.compiled,
         rootName: library.rootName,
         boundNames: {for (final r in records) r.variable},
       ) {
    _queries = QueryManager(_tools.isEmpty ? null : _callTool);
    _cancelStore = _store.listen(_onStoreChange);
    _cancelQueries = _queries.subscribe(_onQueryChange);
    final schema = library.toJsonSchema();
    final fnSchemas =
        (schema['functions'] as Map?)?.cast<String, Map>() ?? const {};
    _context = EvaluationContext(
      getState: (name) => _bound.containsKey(name)
          ? _bound[name]
          : _unwrapField(_store.get(name)),
      resolveRef: (name) =>
          _queries.getMutationResult(name) ?? _queries.getResult(name),
      functions: {
        for (final f in library.functions)
          f.name: RuntimeFunction(
            params: (fnSchemas[f.name]!['params'] as Map).cast(),
            returns: (fnSchemas[f.name]!['returns'] as Map?)?.cast(),
            fn: (a) => _impure(() => f.fn(a)),
            localized: f.localized == null
                ? null
                : (a, locale) => _impure(() => f.localized!(a, locale)),
          ),
      },
      actions: {
        for (final MapEntry(:key, :value)
            in ((schema['actions'] as Map?) ?? const {}).entries)
          '$key': ((value as Map)['params'] as Map).cast(),
      },
      locale: this.locale,
      problemOf: _problemOfName,
    );
    _restoreActions(initialState[actionStateKey]);
  }

  final OpenUiLibrary library;

  /// The intl locale functions format in; null for the reference's en-US output.
  final String? locale;

  /// What `@Now` and `@Today` read; null uses the process clock.
  final DateTime Function()? clock;

  /// What `@Random`, `@Pick` and `@Shuffle` draw from, a double in [0, 1);
  /// null uses the process random source.
  final double Function()? random;

  /// The zone dates read and format in; null is the device's local zone.
  final OpenUiTimeZone? timeZone;

  T _impure<T>(T Function() body) =>
      Impure.run(body, now: clock, random: random, timeZone: timeZone);

  /// The current wall-clock time in [timeZone], from [clock].
  DateTime get localNow => _impure(() => Impure.toLocal(Impure.now()));

  /// react-lang `onError`: the settled answer's errors, once per change.
  final void Function(List<OpenUiError> errors)? onError;

  /// react-lang `onStateUpdate`: the store after each user or action change.
  final void Function(Map<String, Object?> state)? onStateUpdate;

  /// react-lang `onParseResult`: the raw parse result, each time the
  /// program, its bundle error or the streaming flag changes.
  final void Function(ParseResult? result)? onParseResult;
  Map<String, OpenUiTool> _tools;
  final Map<String, Object?> _initialState;
  late final String _initialStateKey = Js.stringify(
    _initialState,
    argsOnce: true,
  );

  /// Prefixed to every handled action's idempotency key: chat adapters pass the message id.
  final String actionScope;

  /// Settles a run that a restore cut off mid-flight. It gets the run's
  /// name, params and original idempotency key; until it returns, the run
  /// is [ActionPhase.unknown] and cannot run again. Without it, such a run
  /// restores as failed and a retry sends the same key.
  final Future<ActionResult> Function(ActionInvocation invocation)?
  resolveAction;

  /// The [ValidationPolicy] the answer runs under. A `fail`
  /// [ValidationPolicy.unknownComponents] gives no [root] when the program
  /// names a component the library lacks; [ValidationPolicy.maxNodes] caps the
  /// evaluated tree, `@Each` expansions included, and past it gives no [root]
  /// and a `too-many-nodes` error.
  ///
  /// [ValidationPolicy.allowedActions] is checked when a step runs, wherever it
  /// comes from: the program, a Query, saved state, or a control without an
  /// action, which is a `ToAssistant`. A refused step sends nothing, the steps
  /// after it do not run, and [errors] has a `runtime-error` with the message
  /// "Action @OpenUrl is not allowed".
  ///
  /// Its other limits apply only to `validate`.
  final ValidationPolicy policy;

  final Map<String, _Run> _actions = {};

  /// The name and params of each pending or unknown run, saved so a
  /// restore can ask [resolveAction] about it.
  final Map<String, ({String name, Map<String, Object?> params})> _calls = {};
  final Map<String, _PlanRun> _plans = {};

  /// How to resume each plan in [_plans] that has not finished, by its key.
  final Map<String, PlanRetry> _retries = {};
  final Set<String> _locallyRunActions = {};
  final Set<String> _locallyRunPlans = {};
  final Set<String> _runningActionNodes = {};
  final Set<String> _runningPlans = {};
  final Map<String, _ActiveAction> _activeActions = {};
  final Map<String, _ActivePlan> _activePlans = {};
  late final Map<String, ActionSpec> _handled = {
    for (final a in library.actions)
      if (a.handler != null) a.name: a,
  };

  /// Host-bound records by `$name`: read-only, never in [state].
  final Map<String, Object?> _bound;
  final StreamParser _parser;
  late final Store _store = Store(calculate: _calculated.valueOf);
  late final CalculatedDefaults _calculated = CalculatedDefaults(
    context: () => policy.maxNodes == null
        ? _context
        : _context.copyWith(nodes: NodeBudget(policy.maxNodes!)),
    expressionOf: (name) => _store.expressionOf(name),
    revision: () => (_store.revision, _queryRevision),
  );

  /// Grows whenever a Query or Mutation can have another value.
  int _queryRevision = 0;
  late QueryManager _queries;
  late final EvaluationContext _context;
  late final void Function() _cancelStore;
  late void Function() _cancelQueries;
  final List<void Function()> _listeners = [];

  String? _text;
  bool _streaming = true;
  bool _blocked = true;
  ResponseBundle? _bundle;
  String? _scriptRevision;
  Set<String> _scriptNames = const {};
  ParseResult? _result;
  OpenUiError? _parseException;
  List<OpenUiError> _runtimeErrors = const [];
  List<OpenUiError> _renderErrors = [];

  /// Why steps were refused since the answer last settled.
  final Set<String> _refused = {};
  bool _renderReportScheduled = false;
  (String, String?, bool)? _parseKey;
  String _lastErrorKey = '';
  String? _storeKey;
  String _restoredStateKey = '';
  OpenUiElement? _root;
  bool _dirty = true;
  bool _disposed = false;

  bool get _bundleBlocked => (_bundle?.isBundle ?? false) && _blocked;

  Future<Object?> _callTool(String name, Map<String, Object?> args) {
    final tool = _tools[name];
    if (tool == null) throw ToolNotFoundError(name, _tools.keys.toList());
    return tool.call(args);
  }

  /// Sets the full program text and any restored state. Identical text,
  /// streaming flag, and restored state is a no-op.
  void update(
    String text, {
    required bool streaming,
    Map<String, Object?>? restoredState,
  }) {
    final restoredStateKey = Js.stringify(
      restoredState ?? const {},
      argsOnce: true,
    );
    if (_disposed ||
        (text == _text &&
            streaming == _streaming &&
            restoredStateKey == _restoredStateKey)) {
      return;
    }
    if (_streaming && !streaming) {
      // A statement can be there now that was left out while it streamed.
      _refused.removeAll(_stopped.values);
      _stopped.clear();
    }
    // A refusal belongs to the answer that is shown. While that still streams,
    // each chunk is the same answer.
    if (text != _text && !_streaming) {
      _refused.clear();
      _stopped.clear();
      _unsent = {};
    }
    _text = text;
    _streaming = streaming;
    _restoredStateKey = restoredStateKey;
    final bundle = parseResponseBundle(text, streaming: streaming);
    _bundle = bundle;
    _blocked = streaming || !bundle.complete || bundle.error != null;
    if (!_blocked) {
      _scriptRevision = bundle.scriptRevision;
      _scriptNames = bundle.scripts;
    }
    final parseKey = (bundle.program, bundle.error, streaming);
    if (parseKey != _parseKey) {
      _parseKey = parseKey;
      _parseException = bundle.error == null
          ? null
          : OpenUiError(
              source: OpenUiErrorSource.parser,
              code: OpenUiErrorCode.parseFailed,
              message: bundle.error!,
            );
      ParseResult? result;
      if (bundle.program.isNotEmpty) {
        try {
          result = _parser.set(bundle.program, complete: !streaming);
        } catch (e) {
          // coverage:ignore-start
          _parseException = OpenUiError(
            source: OpenUiErrorSource.parser,
            code: OpenUiErrorCode.parseException,
            message: 'Parser crashed: ${errorMessage(e)}',
            hint: 'The response may contain syntax the parser cannot handle',
          );
          // coverage:ignore-end
        }
      }
      _result = result;
      onParseResult?.call(result);
      if (_disposed) return;
    }
    final declarations = {...?_result?.stateDeclarations}
      ..removeWhere((k, _) => _bound.containsKey(k));
    final key =
        '${Js.stringify(declarations, argsOnce: true)}::$_initialStateKey::$restoredStateKey';
    if (key != _storeKey) {
      _initializing = true;
      try {
        final persisted = <String, Object?>{};
        // initialState only fills keys the store lacks, so a re-parse never undoes user edits.
        for (final MapEntry(:key, value: raw) in _initialState.entries) {
          if (key == actionStateKey || _bound.containsKey(key)) continue;
          final value = Js.normalize(raw);
          if (!_store.has(key)) persisted[key] = value;
        }
        _store.initialize(declarations, persisted);
        _store.restoreUntouched(_restorableState(restoredState));
        _restoredSize = max(_restoredSize, sizeOf(restoredState));
        _followExpressions(declarations, restoredState);
        _restoreActions(restoredState?[actionStateKey]);
      } finally {
        _initializing = false;
      }
      _storeKey = key;
    }
    _syncQueries();
    _adoptSavedPlans();
    _onChange();
  }

  /// Lets the `$variables` that hold a saved calculated value follow their
  /// default again. Whether a value was calculated depends on the values it
  /// was saved with: the user may have changed one of them since.
  void _followExpressions(
    Map<String, Object?> declarations,
    Map<String, Object?>? restoredState,
  ) {
    final saved = {
      ..._restorableState(_initialState),
      ..._restorableState(restoredState),
    }..removeWhere((_, value) => holdsSavedExpression(value));
    _store.followExpressions(
      {
        for (final MapEntry(:key, :value) in declarations.entries)
          if (holdsSavedExpression(_store.get(key)) ||
              saved.containsKey(key) && !_isLeftOut(value))
            key: value,
      },
      (expression, value) {
        final calculated = _calculated.valueWith(
          expression,
          (name) => saved.containsKey(name)
              ? _unwrapField(saved[name])
              : _context.getState(name),
          saved,
        );
        // Saved JSON has the full form, unless that is too large.
        final argsOnce = Js.repeatsTooMuch([calculated, value]);
        return Js.stringify(calculated, argsOnce: argsOnce) ==
            Js.stringify(value, argsOnce: argsOnce);
      },
    );
  }

  /// Whether [state] leaves out a `$variable` that has the calculated value of
  /// [expression]: one from a host's record must not get there, and one from a
  /// Query, a Mutation or the clock is calculated again after a restore.
  bool _isLeftOut(Object? expression) =>
      _readsAny(expression, (n) => _isRecordRef(n) || _changesByItself(n));

  bool _isRecordRef(Ast node) =>
      node is StateRefNode && _bound.containsKey(node.name);

  static bool _changesByItself(Ast node) =>
      node is RuntimeRefNode ||
      node is CompNode && (node.name == 'Now' || node.name == 'Today');

  /// Whether [expression] has a node that is [wanted], also through the
  /// calculated defaults it reads.
  bool _readsAny(Object? expression, bool Function(Ast node) wanted) {
    final seen = <String>{};
    final open = [expression];
    var found = false;
    while (open.isNotEmpty && !found) {
      for (final node in expressionsIn(open.removeLast())) {
        walkAst(node, (n) {
          found = found || wanted(n);
          if (n is StateRefNode && seen.add(n.name)) {
            open.add(_store.expressionOf(n.name));
          }
        });
      }
    }
    return found;
  }

  /// The state without the calculated defaults that read a node that is
  /// [wanted], also through others.
  Map<String, Object?> _snapshotWithout(bool Function(Ast node) wanted) {
    final snapshot = _store.snapshot;
    final readers = <String, List<String>>{};
    final open = <String>[];
    for (final name in snapshot.keys) {
      for (final node in expressionsIn(_store.expressionOf(name))) {
        walkAst(node, (n) {
          if (wanted(n)) open.add(name);
          if (n is StateRefNode) (readers[n.name] ??= []).add(name);
        });
      }
    }
    final names = <String>{};
    while (open.isNotEmpty) {
      final name = open.removeLast();
      if (names.add(name)) open.addAll(readers[name] ?? const []);
    }
    return names.isEmpty
        ? snapshot
        : Map.unmodifiable({
            for (final MapEntry(:key, :value) in snapshot.entries)
              if (!names.contains(key)) key: value,
          });
  }

  bool _initializing = false;
  bool _settingDefaultValue = false;

  Map<String, Object?> _restorableState(Map<String, Object?>? state) {
    if (state == null) return const {};
    return {
      for (final MapEntry(:key, :value) in state.entries)
        if (key != actionStateKey && !_bound.containsKey(key))
          key: Js.normalize(value),
    };
  }

  /// A count in saved state, which a model can write; null when it is not one.
  static int? _count(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value.toInt() : null;

  String? _restoredActions;

  void _restoreActions(Object? saved) {
    if (saved is! Map) return;
    // A new declaration applies the same saved state again. That must not
    // bring back what a user's edit has removed from a stopped plan since.
    final savedKey = Js.stringify(saved, argsOnce: true);
    if (savedKey == _restoredActions) return;
    _restoredActions = savedKey;
    for (final MapEntry(:key, :value) in saved.entries) {
      final attempt = value is Map ? _count(value['attempt']) : null;
      if (_locallyRunActions.contains('$key') ||
          value is! Map ||
          attempt == null) {
        continue;
      }
      final phase = ActionPhase.values.asNameMap()[value['phase']];
      if (phase == null || phase == ActionPhase.idle) continue;
      final cut = phase == ActionPhase.pending || phase == ActionPhase.unknown;
      // A model can write saved state: the host is not asked about an action
      // that is not allowed.
      final unknown =
          cut &&
          resolveAction != null &&
          _isAllowed(value['name'] is String ? value['name'] as String : '');
      final resolving = _actions['$key']?.phase == ActionPhase.unknown;
      _actions['$key'] = (
        phase: unknown
            ? ActionPhase.unknown
            : cut
            ? ActionPhase.failed
            : phase,
        attempt: attempt,
        message: cut || value['message'] is! String
            ? null
            : value['message'] as String,
        data: phase == ActionPhase.done
            ? Js.normalize(value['data'], json: true)
            : null,
      );
      if (unknown && !resolving) {
        _calls['$key'] = (
          name: value['name'] is String ? value['name'] as String : '',
          params: value['params'] is Map
              ? (Js.normalize(value['params'], json: true)! as Map)
                    .cast<String, Object?>()
              : const {},
        );
        _resolve('$key');
      }
    }
    if (saved[_recordVariablesStateKey] case final List names) {
      _recordVariables.addAll(names.whereType<String>());
    }
    final savedPlans = saved[_actionPlansStateKey];
    if (savedPlans is! Map) return;
    for (final MapEntry(:key, :value) in savedPlans.entries) {
      final cursor = value is Map ? _count(value['cursor']) : null;
      if (_locallyRunPlans.contains('$key') ||
          value is! Map ||
          cursor == null) {
        continue;
      }
      final phase = ActionPhase.values.asNameMap()[value['phase']];
      if (phase == null || phase == ActionPhase.idle) continue;
      final cut = phase == ActionPhase.pending || phase == ActionPhase.unknown;
      _plans['$key'] = (
        phase: cut
            ? resolveAction == null
                  ? ActionPhase.failed
                  : ActionPhase.unknown
            : phase,
        cursor: cursor,
        message: cut || value['message'] is! String
            ? null
            : value['message'] as String,
      );
      final retries = saved[_planRetriesStateKey];
      final retry = phase == ActionPhase.done || retries is! Map
          ? null
          : PlanRetry.fromJson(retries[key]);
      if (retry == null) {
        _retries.remove('$key');
      } else {
        // A model can write a message's saved state, so it must not stand in
        // for a host's record.
        retry.before.removeWhere((name, _) => _bound.containsKey(name));
        _retries['$key'] = retry;
      }
    }
  }

  /// Whether the answer may not run yet: it streams, or it is an incomplete or invalid Cloud bundle.
  bool get isStreaming => _blocked;

  /// Whether a Query is loading, or a bundle still streaming has Queries that will load.
  bool get isQueryLoading =>
      _queries.getSnapshot().loading.isNotEmpty ||
      (_streaming &&
          _bundleBlocked &&
          (_result?.queryStatements.length ?? 0) > 0);

  /// Whether the last [update] said the model is still writing: react-lang's
  /// `isStreaming` prop. [isStreaming] also stays true for an unfinished or
  /// invalid OpenUI Cloud bundle. True before the first update.
  bool get isGenerating => _streaming;

  /// The OpenUI Cloud metadata of the response, such as its `name`.
  ResponseMetadata get metadata =>
      _bundle?.metadata ?? const ResponseMetadata();

  /// The `$state` and form fields, as JSON to persist and pass back as
  /// `initialState`. A `$variable` still at a default that reads a Query, a
  /// Mutation, a [BoundRecord] or the clock is left out: it is calculated again.
  Map<String, Object?> get state {
    final values = _snapshotWithout(
      (node) => _isRecordRef(node) || _changesByItself(node),
    );
    return _actions.isEmpty && _plans.isEmpty && _recordVariables.isEmpty
        ? values
        : Map.unmodifiable({
            ...values,
            actionStateKey: {
              for (final MapEntry(:key, value: r) in _actions.entries)
                key: {
                  'phase': r.phase.name,
                  'attempt': r.attempt,
                  'message': ?r.message,
                  'data': ?r.data,
                  if (r.phase == ActionPhase.pending ||
                      r.phase == ActionPhase.unknown) ...{
                    'name': ?_calls[key]?.name,
                    'params': ?_calls[key]?.params,
                  },
                },
              if (_plans.isNotEmpty)
                _actionPlansStateKey: {
                  for (final MapEntry(:key, value: r) in _plans.entries)
                    key: {
                      'phase': r.phase.name,
                      'cursor': r.cursor,
                      'message': ?r.message,
                    },
                },
              if (_recordVariables.isNotEmpty)
                _recordVariablesStateKey: [..._recordVariables],
              if (_retries.isNotEmpty)
                _planRetriesStateKey: {
                  for (final MapEntry(:key, :value) in _retries.entries)
                    key: value.toJson(),
                },
            },
          });
  }

  /// lang-core `OpenUIError`s of the settled answer: parse, validation, runtime and tool errors. Empty while streaming.
  List<OpenUiError> get errors {
    if (_streaming) return const [];
    _evaluateIfDirty();
    final result = _result;
    return [
      ?_parseException,
      if ((_bundle?.program ?? '').isNotEmpty &&
          (result?.meta.statementCount ?? 0) == 0 &&
          _parseException == null)
        OpenUiError(
          source: OpenUiErrorSource.parser,
          code: OpenUiErrorCode.parseFailed,
          message: 'Response could not be parsed as valid openui-lang',
          hint:
              'The entire response must be valid openui-lang code starting with root = ${library.rootName}(...)',
        ),
      for (final issue in result?.meta.leftOut ?? const <ParseIssue>[])
        OpenUiError(
          source: OpenUiErrorSource.parser,
          code: OpenUiErrorCode.tooManyNodes,
          message: issue.message,
          statementId: issue.statementId,
        ),
      ...enrichErrors(
        result?.meta.errors ?? const [],
        library.toJsonSchema(),
        library.components.keys.toList(),
      ),
      ..._runtimeErrors,
      if (_calculated.tooLarge case (final name, final problem))
        OpenUiError(
          source: OpenUiErrorSource.runtime,
          code: OpenUiErrorCode.runtimeError,
          statementId: name,
          message: problem,
        ),
      for (final message in [..._refused, ?_queryProblem])
        OpenUiError(
          source: OpenUiErrorSource.runtime,
          code: OpenUiErrorCode.runtimeError,
          message: message,
        ),
      ..._renderErrors,
      ..._queries.getSnapshot().errors,
    ];
  }

  /// The errors from failed Queries: what a retry button acts on.
  List<OpenUiError> get queryErrors => [
    for (final e in _queries.getSnapshot().errors)
      if (e.source == OpenUiErrorSource.query) e,
  ];

  /// The messages of [errors].
  List<String> get issues => [for (final e in errors) e.message];

  /// The evaluated root, or null before a component has streamed in.
  OpenUiElement? get root {
    _evaluateIfDirty();
    return _root;
  }

  /// Calls [listener] synchronously after every change; returns a cancel.
  void Function() listen(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// react-lang's error boundary: [component]'s builder threw [error]. It is
  /// reported through [onError], with the answer's other errors, once the
  /// current synchronous work (a Flutter frame) ends; dropped while the model
  /// writes.
  void reportRenderError(String component, Object error) {
    if (_disposed || _streaming) return;
    _renderErrors.add(
      OpenUiError(
        source: OpenUiErrorSource.runtime,
        code: OpenUiErrorCode.renderError,
        component: component,
        message: 'Component $component render failed: ${errorMessage(error)}',
      ),
    );
    if (_renderReportScheduled) return;
    _renderReportScheduled = true;
    scheduleMicrotask(() {
      _renderReportScheduled = false;
      if (!_disposed) _reportErrors();
    });
  }

  void _onStoreChange() {
    if (_initializing) {
      _dirty = true;
      return;
    }
    if (!_settingDefaultValue) onStateUpdate?.call(state);
    _syncQueries();
    _onChange();
  }

  void _onQueryChange() {
    _queryRevision++;
    _sendReaders();
    _onChange();
  }

  /// Sends the Queries that waited for one whose defaults miss a value.
  void _sendReaders() {
    if (_waitedFor.any(_queries.hasData)) _syncQueries();
  }

  void _onChange() {
    if (_disposed) return;
    _dirty = true;
    for (final l in [..._listeners]) {
      l();
      if (_disposed) return;
    }
    _reportErrors();
  }

  void _reportErrors() {
    final onError = this.onError;
    if (onError == null) {
      _renderErrors = [];
      return;
    }
    if (_streaming) {
      _renderErrors = [];
      if (_lastErrorKey.isNotEmpty) {
        _lastErrorKey = '';
        onError(const []);
      }
      return;
    }
    final errors = this.errors;
    _renderErrors = [];
    final key = Js.stringify([for (final e in errors) e.toJson()]);
    if (key == _lastErrorKey) return;
    _lastErrorKey = key;
    onError(errors);
  }

  /// Why the statement or `$variable` [name] has no value, when a limit is the
  /// reason.
  String? _problemOfName(String name) =>
      _unsent[name] ??
      (_queries.hasData(name) ? null : _incompleteDefaults[name]) ??
      _leftOutReason(name) ??
      _calculated.problemOf(name);

  String? _leftOutReason(String name) {
    final result = _result;
    final reason = result?.meta.leftOutNames[name];
    if (reason == null || !name.startsWith(r'$')) return reason;
    // Something else can have set the variable since.
    return _store.isAt(name, result!.stateDeclarations[name]) ? reason : null;
  }

  /// Whether [errors] has [problem], where it was found.
  bool _isReported(String problem) =>
      _queryProblem == problem ||
      _calculated.tooLarge?.$2 == problem ||
      (_result?.meta.leftOut.any((issue) => issue.message == problem) ?? false);

  /// The Queries whose defaults miss a value, and why. What reads one is not
  /// complete until it has data.
  final Map<String, String> _incompleteDefaults = {};

  /// Those of [_incompleteDefaults] that had no data after the last sync.
  Set<String> _waitedFor = {};

  /// The Queries that are not sent, and why. What reads one is not complete.
  Map<String, String> _unsent = {};

  /// What a Query of this answer could not build for its call.
  String? _queryProblem;

  void _syncQueries() {
    if (_blocked || _disposed) return;
    final result = _result;
    if (_unsent.isNotEmpty) {
      _unsent = {};
      _queryRevision++;
    }
    final snapshot = _store.snapshot;
    final budget = BuildBudget();
    String? problem;
    _queryProblem = null;
    QueryNode queryNode(QueryStatementInfo q) {
      String? missing;
      Object? eval(Ast? node) {
        if (node == null) return null;
        final own = budget.isUsedUp ? budget.part() : budget;
        final misses = own.misses;
        final value = evaluate(node, _context.copyWith(budget: own));
        if (own.misses != misses) {
          missing ??= own.lastProblem;
          if (!_isReported(missing!)) problem ??= missing;
        }
        return value;
      }

      final toolName = Js.string(eval(q.toolAst) ?? '');
      final deps = <String, Object?>{
        for (final d in q.deps ?? const <String>[]) d: snapshot[d],
        if (_scriptNames.contains(toolName))
          '__openuiScriptRevision': _scriptRevision,
      };
      final args = eval(q.argsAst), refreshInterval = eval(q.refreshAst);
      final send = missing == null;
      if (missing case final missing?) _unsent[q.statementId] = missing;
      missing = null;
      final defaults = eval(q.defaultsAst);
      if (missing case final missing?) {
        _incompleteDefaults[q.statementId] = missing;
      }
      return QueryNode(
        statementId: q.statementId,
        toolName: toolName,
        args: args,
        defaults: defaults,
        refreshInterval: refreshInterval,
        send: send,
        deps: deps.isEmpty ? null : deps,
        complete: q.complete,
      );
    }

    final statements = result?.queryStatements ?? const <QueryStatementInfo>[];
    final nodes = <String, QueryNode>{};
    int unsent, incomplete;
    _incompleteDefaults.clear();
    _waitedFor = {};
    do {
      incomplete = _incompleteDefaults.length;
      // One that reads a Query above or below that is not sent isn't either.
      unsent = _unsent.length;
      for (final q in statements) {
        if (!_unsent.containsKey(q.statementId)) {
          nodes[q.statementId] = queryNode(q);
        }
      }
      // The defaults that read one are not complete either.
      if (_unsent.length != unsent ||
          _incompleteDefaults.length != incomplete) {
        _queryRevision++;
      }
    } while (_unsent.length != unsent ||
        _incompleteDefaults.length != incomplete);
    _queries.evaluateQueries([
      for (final q in statements) nodes[q.statementId]!,
    ]);
    _waitedFor = {
      for (final id in _incompleteDefaults.keys)
        if (!_queries.hasData(id)) id,
    };
    String toolOf(Ast? node) {
      if (node == null) return '';
      final own = budget.part();
      final name = evaluate(node, _context.copyWith(budget: own));
      if (own.problem case final missing? when !_isReported(missing)) {
        problem ??= missing;
      }
      return own.problem == null ? Js.string(name ?? '') : '';
    }

    _queries.registerMutations([
      for (final m
          in result?.mutationStatements ?? const <MutationStatementInfo>[])
        MutationNode(statementId: m.statementId, toolName: toolOf(m.toolAst)),
    ]);
    _queryProblem = problem;
    _queryRevision++;
  }

  void _evaluateIfDirty() {
    if (!_dirty) return;
    _dirty = false;
    final errors = <OpenUiError>[];
    _runtimeErrors = errors;
    final result = _result;
    if (result == null ||
        (result.root == null && result.rootExpression == null)) {
      _root = null;
      return;
    }
    if (policy.unknownComponents == UnknownComponentPolicy.fail &&
        result.meta.errors.any(
          (e) => e.code == ValidationCode.unknownComponent,
        )) {
      _root = null;
      return;
    }
    final max = policy.maxNodes;
    try {
      final node = evaluateRoot(
        result,
        _context.copyWith(
          nodes: max == null ? null : NodeBudget(max),
          budget: BuildBudget(),
        ),
        library.isReactive,
        errors,
      );
      if (max != null) NodeBudget(max).spendTree(node);
      _root = node == null ? null : OpenUiElement._(node, library.compiled);
    } on NodeLimitExceeded {
      errors.add(
        OpenUiError(
          source: OpenUiErrorSource.runtime,
          code: OpenUiErrorCode.tooManyNodes,
          statementId: result.root?.statementId ?? 'root',
          message:
              'The answer builds more than $max components; the limit is $max',
        ),
      );
      _root = null;
    } catch (e) {
      // coverage:ignore-start
      errors.add(
        OpenUiError(
          source: OpenUiErrorSource.runtime,
          code: OpenUiErrorCode.runtimeError,
          message: 'Prop evaluation failed: ${errorMessage(e)}',
        ),
      );
      _root = null;
      // coverage:ignore-end
    }
  }

  /// A field's value and setter: a `$binding` writes its `$variable`;
  /// anything else is a form field named [name] (inside [formName]), whose
  /// value starts as [bound]. Like react-lang's `useStateField`, the stored
  /// wrapper is `{value}`. Without [canSet] the setter does nothing: for a
  /// control that would store a value of props that are not complete.
  FieldState field(
    String name,
    Object? bound, {
    String? formName,
    bool canSet = true,
  }) {
    final field = _field(name, bound, formName: formName);
    return canSet ? field : FieldState._(field.value, (_) {});
  }

  FieldState _field(String name, Object? bound, {String? formName}) {
    final p = bound is OpenUiBinding ? bound._assign : null;
    if (p != null) {
      return FieldState._(
        _bound.containsKey(p.target) ? _bound[p.target] : _store.get(p.target),
        (value) {
          if (_bound.containsKey(p.target)) return;
          final budget = BuildBudget();
          final next = evaluate(
            p.expr,
            _context.copyWith(extraScope: {r'$value': value}, budget: budget),
          );
          // What the user gives can't double itself, however long it is.
          final isPlain = switch (p.expr) {
            StateRefNode(:final name) => name == r'$value',
            _ => false,
          };
          if (budget.problem ?? (isPlain ? null : _tooLargeFor(p.target, next))
              case final problem?) {
            _refuseOnce('${p.target}: $problem');
            return;
          }
          _write(
            p.target,
            next,
            fromRecord: _fromRecord([p.expr, ...p.eachLists], null),
          );
          _accept(p.target);
        },
      );
    }
    final raw = formName == null ? null : _store.get(formName);
    final hasValue = formName == null
        ? _store.has(name)
        : raw is Map && raw.containsKey(name);
    return FieldState._(
      hasValue ? fieldValue(name, formName: formName) : bound,
      (value) => _writeField(formName, name, null, value),
    );
  }

  /// react-lang `useSetDefaultValue`: stores [defaultValue] for a field that has no value yet, once the answer has settled.
  void setDefaultValue(
    String name,
    Object? defaultValue, {
    String? formName,
    String? componentType,
  }) {
    if (_disposed || isStreaming || defaultValue == null) return;
    final raw = formName == null ? null : _store.get(formName);
    final hasValue = formName == null
        ? _store.has(name)
        : raw is Map && raw.containsKey(name);
    if (hasValue) return;
    _settingDefaultValue = true;
    try {
      _writeField(formName, name, componentType, defaultValue, local: false);
    } finally {
      _settingDefaultValue = false;
    }
  }

  void _writeField(
    String? formName,
    String name,
    String? componentType,
    Object? value, {
    bool local = true,
  }) {
    if (_bound.containsKey(formName ?? name)) return;
    final wrapped = {'value': value, 'componentType': ?componentType};
    if (formName == null) {
      _store.set(name, wrapped, local: local);
    } else {
      final raw = _store.get(formName);
      _store.set(
        formName,
        Js.object([
          if (raw is Map) ...raw.cast<String, Object?>().entries,
          MapEntry(name, wrapped),
        ]),
        local: local,
      );
    }
  }

  /// react-lang `getFieldValue`: field [name] of form [formName], or the
  /// top-level field [name] without one.
  Object? fieldValue(String name, {String? formName}) {
    if (formName == null) return _unwrapField(_store.get(name));
    final data = _store.get(formName);
    return data is Map ? _unwrapField(data[name]) : null;
  }

  Map<String, Object?> _formPayload(String? formName) {
    if (formName != null) {
      final raw = _store.get(formName);
      if (raw is Map) return {formName: Js.normalize(raw, json: true)};
    }
    final snapshot = _snapshotWithout(_isRecordRef);
    final incomplete = {
      for (final name in snapshot.keys)
        if (_problemOfName(name) != null) name,
    };
    return incomplete.isEmpty
        ? snapshot
        : Map.unmodifiable({
            for (final MapEntry(:key, :value) in snapshot.entries)
              if (!incomplete.contains(key)) key: value,
          });
  }

  String _planKey(ActionPlan plan) {
    final steps = [
      for (final step in plan.steps)
        {
          'step': step.jsFields,
          if (step case RunStep(:final statementId, :final refType))
            'statement': switch (refType) {
              RuntimeRefType.mutation =>
                _result?.mutationStatements
                    .where((s) => s.statementId == statementId)
                    .firstOrNull,
              _ =>
                _result?.queryStatements
                    .where((s) => s.statementId == statementId)
                    .firstOrNull,
            }?.jsFields,
        },
    ];
    return actionBaseKey(actionScope, '__plan', {'steps': steps});
  }

  void _writePlan(String key, _PlanRun plan) {
    _setPlan(key, plan);
    _notifyStateChange();
  }

  void _setPlan(String key, _PlanRun plan) {
    _locallyRunPlans.add(key);
    _plans[key] = plan;
    if (plan.phase == ActionPhase.done) _retries.remove(key);
  }

  static String _nameOf(ActionStep step) => switch (step) {
    CustomStep(:final name) => name,
    _ => '${step.jsFields['type']}',
  };

  /// The Query or Mutation that [step] runs, whose text is part of its syntax.
  Object? _runs(ActionStep step) {
    if (step is! RunStep) return null;
    return switch (step.refType) {
      RuntimeRefType.mutation =>
        _result?.mutationStatements
            .where((s) => s.statementId == step.statementId)
            .firstOrNull,
      _ =>
        _result?.queryStatements
            .where((s) => s.statementId == step.statementId)
            .firstOrNull,
    }?.jsFields;
  }

  /// [plan]'s syntax: the same after a user's edit, another one after the
  /// model's.
  String _planId(ActionPlan plan) => actionBaseKey(actionScope, '__syntax', {
    'plan': plan.source ?? plan.jsFields,
    'runs': [for (final step in plan.steps) _runs(step)],
  });

  /// `<name>:<hash>` of step [i]'s syntax.
  String _callOf(ActionPlan plan, int i) {
    final step = plan.steps[i];
    final call = i < plan.calls.length ? plan.calls[i] : null;
    final hash = actionBaseKey('', '__call', {
      'call': call ?? step.jsFields,
      'runs': _runs(step),
    });
    return '${_nameOf(step)}:$hash';
  }

  /// The `$variables` and records that [nodes] read, also through a Query or a
  /// Mutation they refer to. A `$variable` at a calculated default counts as
  /// what that default reads, and is itself added to [calculated].
  Set<String> _refsOf(Iterable<Ast?> nodes, {Set<String>? calculated}) {
    final names = <String>{};
    final seen = <String>{};
    void visit(Ast? node) {
      if (node == null) return;
      walkAst(node, (n) {
        if (n is StateRefNode) {
          final expression = _store.expressionOf(n.name);
          if (expression == null) {
            names.add(n.name);
          } else if (seen.add(n.name)) {
            calculated?.add(n.name);
            expressionsIn(expression).forEach(visit);
          }
        }
        if (n is! RuntimeRefNode || !seen.add(n.name)) return;
        for (final q in _result?.queryStatements ?? const []) {
          if (q.statementId != n.name) continue;
          visit(q.toolAst);
          visit(q.argsAst);
          visit(q.defaultsAst);
        }
        for (final m in _result?.mutationStatements ?? const []) {
          if (m.statementId != n.name) continue;
          visit(m.toolAst);
          visit(m.argsAst);
        }
      });
    }

    nodes.forEach(visit);
    return names;
  }

  /// The hash of each `$variable` step [i] reads.
  Map<String, String> _inputsOf(
    ActionPlan plan,
    int i,
    Object? Function(String name) read,
  ) => {
    for (final name in _refsOf([plan.calls.elementAtOrNull(i)]))
      name: actionBaseKey('', name, {'value': read(name)}),
  };

  /// The `$variables` a `@Set` or a `$binding` filled from a host's record.
  final Set<String> _recordVariables = {};

  /// Whether [node] of [plan] can hold a value from a host's record. A loop
  /// variable is a literal by now, so the plan's `@Each` lists count too.
  bool _readsRecord(ActionPlan plan, Ast? node, PlanRetry? retry) {
    if (!_hasRecordValues(retry)) return false;
    final lists = <Ast>[...plan.eachLists];
    if (plan.source case final source?) {
      walkAst(source, (n) {
        if (n is CompNode && n.name == 'Each' && n.args.isNotEmpty) {
          lists.add(n.args.first);
        }
      });
    }
    return _fromRecord([node, ...lists], retry);
  }

  /// Also true without a record: a restored `$variable` can hold a value from
  /// one the host no longer gives.
  bool _hasRecordValues(PlanRetry? retry) =>
      _bound.isNotEmpty ||
      _recordVariables.isNotEmpty ||
      (retry?.beforeFromRecord.isNotEmpty ?? false);

  bool _fromRecord(Iterable<Ast?> nodes, PlanRetry? retry) =>
      _hasRecordValues(retry) &&
      _refsOf(nodes).any(
        (name) =>
            _bound.containsKey(name) ||
            _recordVariables.contains(name) ||
            (retry?.beforeFromRecord.contains(name) ?? false),
      );

  /// Reads `$variables` as they were before a stopped plan's own steps wrote
  /// them, so its retry computes what its first run did.
  Object? Function(String) _readBefore(PlanRetry retry) {
    final before = retry.before;
    final known = <String, Object?>{};
    Object? read(String name) {
      if (before.containsKey(name)) return _unwrapField(before[name]);
      if (known.containsKey(name)) return known[name];
      final expression = _store.expressionOf(name);
      if (before.isEmpty || expression == null) return _context.getState(name);
      final calculated = <String>{};
      final reads = _refsOf(
        expressionsIn(expression),
        calculated: calculated,
      ).union(calculated);
      // Null for a circle of defaults, until this one has its value.
      known[name] = null;
      return known[name] = reads.any(before.containsKey)
          ? _unwrapField(_calculated.valueWith(expression, read))
          : _context.getState(name);
    }

    return read;
  }

  /// Why [plan] of control [nodeId] can't run now. The plan that a retry goes
  /// on with can have complete values, from before its own steps.
  String? _problemOf(ActionPlan plan, String nodeId) => plan.problem == null
      ? null
      : (_stoppedPlan(plan, nodeId)?.plan ?? plan).problem;

  /// The [_planId]s of the plans that a tap could not run, and the errors.
  final Map<String, String> _stopped = {};

  /// A tap on [plan] sends nothing: its values are not complete, because of
  /// [problem]. That is in [errors], unless the page reported it already.
  void _stop(ActionPlan plan, String problem) {
    final id = _planId(plan), message = 'Action did not run: $problem';
    final isNew = !_stopped.containsKey(id);
    _stopped[id] = message;
    if (!issues.any((message) => message.endsWith(problem))) {
      _refuseOnce(message);
    } else if (isNew) {
      _onChange();
    }
  }

  /// [plan] runs, so the error of an earlier tap on it is gone.
  void _started(ActionPlan plan) {
    final message = _stopped.remove(_planId(plan));
    if (message == null || _stopped.containsValue(message)) return;
    if (_refused.remove(message)) _onChange();
  }

  /// Puts [message] in [errors], once, and gives it back.
  String _refuseOnce(String message) {
    if (_refused.add(message)) _onChange();
    return message;
  }

  /// The most that steps may add to the state that was saved: items, fields,
  /// and text at four characters each.
  static const _maxAdded = 500000;

  /// Where a value stops that grows with each save and restore, or with a tool
  /// that gives back what it got. 100,000 rows with 10 fields need two thirds.
  static const _maxState = 6000000;

  late final int _savedSize = sizeOf(_initialState);
  int _restoredSize = 0;

  /// Why `$variable` [name] can't get [value]: a step that repeats a variable
  /// doubles it with each tap. Null when it can. A value that is no larger than
  /// the one it replaces is always fine, and so is one up to four times as large
  /// as the result of a Query or a Mutation, or a record of the host.
  String? _tooLargeFor(String name, Object? value) {
    final (:own, :others) = _store.sizes(name);
    final saved = min(max(_savedSize, _restoredSize), _maxState);
    var most = max(max(own, 1000), saved + _maxAdded - others);
    if (sizeOf(value, most: most) <= most) return null;
    for (final given in [
      ..._bound.values,
      for (final q in _result?.queryStatements ?? const <QueryStatementInfo>[])
        _queries.getResult(q.statementId),
      for (final m
          in _result?.mutationStatements ?? const <MutationStatementInfo>[])
        _queries.getMutationResult(m.statementId),
    ]) {
      final size = sizeOf(given);
      most = max(most, max(size, min(4 * size, _maxState)));
    }
    return sizeOf(value, most: most) > most ? 'the value is too large' : null;
  }

  /// Takes the error of a value for `$variable` [name] out of [errors], which
  /// now has one.
  void _accept(String name) {
    final before = _refused.length;
    _refused.removeWhere(
      (m) => m.startsWith('@Set($name): ') || m.startsWith('$name: '),
    );
    if (_refused.length != before) _onChange();
  }

  /// Writes `$variable` [name] for someone other than [by]'s own plan: a
  /// stopped plan that set it before now sends this value.
  void _write(
    String name,
    Object? value, {
    PlanRetry? by,
    bool pristine = false,
    bool fromRecord = false,
  }) {
    var corrected = false;
    for (final retry in _retries.values) {
      if (identical(retry, by) || !retry.before.containsKey(name)) continue;
      retry.before.remove(name);
      retry.beforeFromRecord.remove(name);
      corrected = true;
    }
    if (fromRecord) {
      _recordVariables.add(name);
    } else {
      _recordVariables.remove(name);
    }
    final had = _store.get(name);
    _store.set(name, value, pristine: pristine);
    // The store is silent about a value it already holds.
    if (corrected && identical(had, _store.get(name))) _notifyStateChange();
  }

  PlanRetry _newRetry(ActionPlan plan, String nodeId, {PlanRetry? from}) =>
      PlanRetry(
        id: _planId(plan),
        node: nodeId.isEmpty || plan.inEach ? null : nodeId,
        calls: [for (var i = 0; i < plan.steps.length; i++) _callOf(plan, i)],
        bases: from == null
            ? null
            : [
                for (var i = 0; i < plan.steps.length; i++)
                  i < from.bases.length ? from.bases[i] : null,
              ],
        before: from?.before,
      )..beforeFromRecord.addAll(from?.beforeFromRecord ?? const {});

  /// Notes that step [i] of [plan] starts, and with what.
  void _startStep(PlanRetry retry, ActionPlan plan, int i) {
    final step = plan.steps[i];
    retry
      ..at = i
      ..params = _isHandled(step)
          ? Js.normalize((step as CustomStep).params, json: true)!
                as Map<String, Object?>
          : null
      ..inputs = _inputsOf(plan, i, _readBefore(retry))
      ..readsRecord = _readsRecord(plan, plan.calls.elementAtOrNull(i), retry);
    retry.bases[i] = _isHandled(step) ? _stepBase(step as CustomStep) : null;
  }

  Object? _plansOf;
  List<ActionPlan> _shown = const [];
  Set<String>? _shownIds;

  /// The actions the answer shows now.
  List<ActionPlan> get _shownPlans {
    final root = this.root;
    if (identical(root, _plansOf)) return _shown;
    final plans = <ActionPlan>[];
    void visit(Object? value) {
      switch (value) {
        case ActionPlan(:final source) when source != null:
          plans.add(value);
        case ElementNode(:final props):
          props.values.forEach(visit);
        case List():
          value.forEach(visit);
        case Map():
          value.values.forEach(visit);
      }
    }

    visit(root?._node);
    _plansOf = root;
    _shownIds = null;
    return _shown = plans;
  }

  /// The [_planId]s of [_shownPlans].
  Set<String> get _shownPlanIds {
    final plans = _shownPlans;
    return _shownIds ??= {for (final plan in plans) _planId(plan)};
  }

  /// The stopped plans that [_adoptSavedPlans] gave a retry, and that no
  /// control has asked for yet.
  final Set<String> _unowned = {};

  /// Gives each stopped plan saved by a version without retries its retry
  /// now. After a user's edit its params would no longer name it, and it
  /// would start again from its first step.
  void _adoptSavedPlans() {
    if (_streaming ||
        !_plans.entries.any(
          (e) =>
              e.value.phase != ActionPhase.done && !_retries.containsKey(e.key),
        )) {
      return;
    }
    // The tree may still be the one from before this update.
    _dirty = true;
    for (final plan in _shownPlans) {
      final key = _planKey(plan);
      if (_retries.containsKey(key) ||
          plan.problem != null ||
          !plan.steps.any(_isHandled)) {
        continue;
      }
      _resume(plan, key, key, '');
      if (_retries.containsKey(key)) _unowned.add(key);
    }
  }

  /// The saved plan that [plan] of control [nodeId] goes on with: one with the
  /// same syntax, one with the same steps and params, or one that this control
  /// ran and the model has since edited.
  _StoppedPlan? _stoppedPlan(ActionPlan plan, String nodeId) {
    final exact = _planKey(plan);
    if (_retries.isEmpty) return _resume(plan, exact, exact, nodeId);
    final id = _planId(plan);
    final keys = {
      for (final MapEntry(:key, :value) in _retries.entries.toList().reversed)
        if (value.id == id) key,
      exact,
      if (nodeId.isNotEmpty && !plan.inEach)
        for (final MapEntry(:key, :value) in _retries.entries.toList().reversed)
          if (value.node == nodeId && !_shownPlanIds.contains(value.id)) key,
    };
    for (final key in keys) {
      if (_resume(plan, key, exact, nodeId) case final stopped?) return stopped;
    }
    return null;
  }

  /// [plan] going on with the saved plan [key], or null when that is not the
  /// same plan: a finished step has changed, or its stopped step is another
  /// action.
  _StoppedPlan? _resume(
    ActionPlan plan,
    String key,
    String exact,
    String nodeId,
  ) {
    final run = _planState(plan, key);
    if (run == null) return null;
    if (run.phase == ActionPhase.done) {
      return key == exact
          ? (key: key, run: run, plan: plan, corrected: false)
          : null;
    }
    final cursor = run.cursor;
    if (cursor < 0 || cursor >= plan.steps.length) return null;
    var retry = _retries[key];
    if (retry == null) {
      // Saved by a version without retries: the plan is unchanged so far.
      retry = _newRetry(plan, nodeId);
      for (var i = 0; i <= cursor; i++) {
        _startStep(retry, plan, i);
      }
      _retries[key] = retry;
    }
    if (nodeId.isNotEmpty && !plan.inEach && _unowned.remove(key)) {
      retry.node = nodeId;
    }
    var next = plan;
    if (retry.before.isNotEmpty && plan.source != null) {
      final again = evaluate(
        plan.source!,
        _context.copyWith(getState: _readBefore(retry), budget: BuildBudget()),
      );
      if (again is ActionPlan) next = again;
    }
    if (cursor >= next.steps.length || cursor >= retry.calls.length) {
      return null;
    }
    for (var i = 0; i < cursor; i++) {
      if (_callOf(next, i) == retry.calls[i]) continue;
      // Rewritten, but it would send what the finished step sent.
      final step = next.steps[i];
      final sent = _isHandled(step) ? _stepBase(step as CustomStep) : null;
      if (sent == null || sent != retry.bases[i]) return null;
    }
    final step = next.steps[cursor];
    final call = _callOf(next, cursor);
    if (_nameOf(step) != PlanRetry.nameOf(retry.calls[cursor])) return null;
    if (step is CustomStep && retry.at == cursor) {
      final sent = retry.params;
      // A model can write saved state, so it cannot say what a record holds.
      final again =
          sent != null &&
              call == retry.calls[cursor] &&
              Js.stringify(retry.inputs) ==
                  Js.stringify(_inputsOf(next, cursor, _readBefore(retry))) &&
              !(retry.restored &&
                  (hasBoundOnly(_context.actions[step.name]) ||
                      _readsRecord(next, next.calls[cursor], retry)))
          ? withParams(step, sent, _context)
          : null;
      if (again != null) {
        next = ActionPlan(
          [...next.steps]..[cursor] = again,
          source: next.source,
          calls: next.calls,
          eachLists: next.eachLists,
          problem: next.problem,
        );
      }
      final base = retry.bases[cursor];
      return (
        key: key,
        run: run,
        plan: next,
        corrected: base != null && _stepBase(again ?? step) != base,
      );
    }
    return (key: key, run: run, plan: next, corrected: false);
  }

  void _notifyStateChange() {
    onStateUpdate?.call(state);
    _onChange();
  }

  bool _completedPlanIsDisabled(ActionPlan plan) {
    for (final step in plan.steps) {
      if (step case CustomStep(:final name)) {
        final spec = _handled[name];
        if (spec == null || !spec.disableAfterSuccess) continue;
        if (_actions[_stepBase(step)]?.phase == ActionPhase.done) return true;
      }
    }
    return false;
  }

  String _stepBase(CustomStep step) => actionBaseKey(
    actionScope,
    step.name,
    Js.normalize(step.params, json: true)! as Map<String, Object?>,
  );

  bool _isHandled(ActionStep step) =>
      step is CustomStep && _handled.containsKey(step.name);

  /// The data of the handled steps before [index] that succeeded, under the
  /// params each was sent with.
  Map<String, Object?> _resultsBefore(
    List<ActionStep> steps,
    int index,
    PlanRetry? retry,
  ) => {
    for (final (i, step) in steps.take(index).indexed)
      if (_isHandled(step))
        if (_actions[retry?.bases[i] ?? _stepBase(step as CustomStep)]
            case final r? when r.phase == ActionPhase.done && r.data != null)
          (step as CustomStep).name: r.data,
  };

  /// The saved state of [plan]; an unknown plan follows its cut-off step
  /// once [resolveAction] has settled that step.
  _PlanRun? _planState(ActionPlan plan, String key) {
    final saved = _plans[key];
    if (saved == null || saved.phase != ActionPhase.unknown) return saved;
    final step = saved.cursor < plan.steps.length
        ? plan.steps[saved.cursor]
        : null;
    final retry = _retries[key];
    final base = retry != null && retry.at == saved.cursor
        ? retry.bases[retry.at]
        : step != null && _isHandled(step)
        ? _stepBase(step as CustomStep)
        : null;
    final run = _actions[base];
    final next = saved.cursor + 1;
    return switch (run?.phase) {
      ActionPhase.unknown => saved,
      ActionPhase.done => (
        phase: next == (retry?.calls.length ?? plan.steps.length)
            ? ActionPhase.done
            : ActionPhase.failed,
        cursor: next,
        message: null,
      ),
      _ => (
        phase: ActionPhase.failed,
        cursor: saved.cursor,
        message: run?.message,
      ),
    };
  }

  _Run _settled(ActionResult result, int attempt) => switch (result) {
    ActionFailure(:final message) => (
      phase: ActionPhase.failed,
      attempt: attempt,
      message: message,
      data: null,
    ),
    ActionSuccess(:final data) => (
      phase: ActionPhase.done,
      attempt: attempt,
      message: null,
      data: Js.normalize(data, json: true),
    ),
  };

  Future<void> _resolve(String base) async {
    final call = _calls[base]!;
    final attempt = _actions[base]!.attempt;
    ActionResult result;
    try {
      result = await resolveAction!(
        ActionInvocation(
          name: call.name,
          params: call.params,
          idempotencyKey: '$base-$attempt',
          attempt: attempt,
        ),
      );
    } catch (e) {
      result = ActionFailure(errorMessage(e));
    }
    if (_disposed || _actions[base]?.phase != ActionPhase.unknown) return;
    _setRun(base, _settled(result, attempt));
  }

  bool _isAllowed(String action) =>
      policy.allowedActions?.contains(action) ?? true;

  /// Why [action] does not run: [policy] does not allow it, or its control
  /// takes only the steps of [slot], which lists it as [listed] when that is
  /// another name. That is then in [errors]. Null when it runs.
  String? _refuse(String action, Set<String>? slot, {String? listed}) {
    final message = !_isAllowed(action)
        ? 'Action @$action is not allowed'
        : slot != null && !slot.contains(listed ?? action)
        ? 'Action @$action is not allowed in this control, which takes '
              '${slot.map((step) => '@$step').join(', ')}'
        : null;
    if (message != null) _refuseOnce(message);
    return message;
  }

  /// Runs a click. A plan runs its steps in order: `@Set` evaluates at click
  /// time, a failed Mutation stops the plan, host steps go to [emit]. With
  /// no action, the [label] goes to the assistant (a Button without an
  /// action). Plain text runs while it streams; an OpenUI Cloud bundle
  /// does not run until it is complete and valid. A step that [policy] does
  /// not allow, or that is not one of those the control's slot takes
  /// ([Steps], [S.actionRef]), stops the plan and is in [errors].
  Future<void> run(
    OpenUiAction? action, {
    required String label,
    String? formName,
    required void Function(ActionEvent event) emit,
    bool confirmed = false,
    String nodeId = '',
  }) async {
    if (_disposed || _bundleBlocked) return;
    var results = const <String, Object?>{};
    ActionEvent event(
      String type,
      Map<String, Object?> params, [
      String message = '',
    ]) => ActionEvent(
      type: type,
      params: Js.normalize(params, json: true)! as Map<String, Object?>,
      humanFriendlyMessage: message,
      formState: _formPayload(formName),
      formName: formName,
      results: results,
    );
    final legacy = action?._legacy;
    if (legacy != null) {
      final type = Js.truthy(legacy['type'])
          ? Js.string(legacy['type'])
          : ActionEvent.continueConversation;
      if (library.actions.any((a) => a.name == type)) return;
      if (_refuse(
            _actionOfType[type] ?? type,
            action?._slot,
            listed: _stepOfType[type],
          ) !=
          null) {
        return;
      }
      emit(
        event(type, {
          if (legacy['params'] is Map)
            ...(legacy['params'] as Map).cast<String, Object?>(),
          if (Js.truthy(legacy['url'])) 'url': legacy['url'],
          if (Js.truthy(legacy['context'])) 'context': legacy['context'],
        }, label),
      );
      return;
    }
    final plan = action?._plan;
    if (plan == null) {
      if (_refuse('ToAssistant', null) != null) return;
      emit(event(ActionEvent.continueConversation, const {}, label));
      return;
    }
    if (_problemOf(plan, nodeId) case final problem?) {
      return _stop(plan, problem);
    }
    if (!confirmed &&
        plan.steps.any(
          (s) => s is CustomStep && _handled[s.name]?.confirm != null,
        )) {
      return;
    }
    final guarded = plan.steps.any(_isHandled);
    final stopped = guarded ? _stoppedPlan(plan, nodeId) : null;
    final resumes = stopped != null && stopped.run.phase != ActionPhase.done;
    final current = resumes ? stopped.plan : plan;
    if (current.problem case final problem?) return _stop(plan, problem);
    if (_stopped.isNotEmpty) _started(plan);
    final steps = current.steps;
    // A write the host is still checking never runs again meanwhile, and
    // blocks the rest of its plan.
    if (stopped?.run.phase == ActionPhase.unknown) return;
    if (steps.any(
      (s) =>
          _isHandled(s) &&
          _actions[_stepBase(s as CustomStep)]?.phase == ActionPhase.unknown,
    )) {
      return;
    }
    final planKey = guarded ? _planKey(current) : null;
    if (stopped?.run.phase == ActionPhase.done &&
        _completedPlanIsDisabled(plan)) {
      return;
    }
    final start = resumes ? stopped.run.cursor : 0;
    // Another node may run the same plan (same key): it waits for this run.
    if (guarded &&
        (_runningPlans.contains(planKey) ||
            _runningPlans.contains(stopped?.key) ||
            !_runningActionNodes.add(nodeId))) {
      return;
    }
    PlanRetry? retry;
    if (guarded) {
      _runningPlans.add(planKey!);
      retry = _newRetry(
        current,
        nodeId,
        from: resumes ? _retries[stopped.key] : null,
      );
      if (resumes && stopped.key != planKey) {
        // A corrected plan replaces the one that stopped.
        _plans.remove(stopped.key);
        _retries.remove(stopped.key);
        _locallyRunPlans.add(stopped.key);
      }
      _retries[planKey] = retry;
      _startStep(retry, current, start);
    }
    void stop(int index, String message) {
      if (!guarded || _disposed) return;
      _writePlan(planKey!, (
        phase: ActionPhase.failed,
        cursor: index,
        message: message,
      ));
    }

    try {
      if (guarded) {
        _activePlans[nodeId] = (cursor: start, plan: current);
        _writePlan(planKey!, (
          phase: ActionPhase.pending,
          cursor: start,
          message: null,
        ));
      }
      for (var index = start; index < steps.length; index++) {
        if (_disposed) return;
        final step = steps[index];
        final refusal = _refuse(_actionOf(step), action?._slot);
        if (refusal != null) return stop(index, refusal);
        final budget = BuildBudget();
        results = _resultsBefore(steps, index, retry);
        if (guarded) {
          _startStep(retry!, current, index);
          _activePlans[nodeId] = (cursor: index, plan: current);
        }
        switch (step) {
          case RunStep(:final statementId, :final refType):
            if (refType == RuntimeRefType.mutation) {
              final m = _result?.mutationStatements
                  .where((m) => m.statementId == statementId)
                  .firstOrNull;
              final args = m?.argsAst == null
                  ? null
                  : evaluate(m!.argsAst!, _context.copyWith(budget: budget));
              if (budget.problem case final problem?) {
                return stop(
                  index,
                  _isReported(problem) ? problem : _refuseOnce(problem),
                );
              }
              if (!await _queries.fireMutation(
                statementId,
                args is Map ? args.cast() : const {},
              )) {
                if (guarded && !_disposed) {
                  _writePlan(planKey!, (
                    phase: ActionPhase.failed,
                    cursor: index,
                    message: _queries
                        .getSnapshot()
                        .errors
                        .where(
                          (error) =>
                              error.source == OpenUiErrorSource.mutation &&
                              error.statementId == statementId,
                        )
                        .firstOrNull
                        ?.message,
                  ));
                }
                return;
              }
            } else {
              _queries.invalidate([statementId]);
            }
          case ToAssistantStep(:final message, :final context):
            emit(
              event(ActionEvent.continueConversation, {
                'context': ?context,
              }, message),
            );
          case OpenUrlStep(:final url):
            emit(event(ActionEvent.openUrl, {'url': url}));
          case CustomStep(:final name, :final params):
            final spec = _handled[name];
            if (spec == null) {
              emit(event(name, params));
            } else if (!await _runHandled(
              spec,
              Js.normalize(params, json: true)! as Map<String, Object?>,
              formName,
              nodeId,
              results: results,
              planKey: guarded ? planKey : null,
              cursor: index,
              nextCursor: index + 1,
              done: index + 1 == steps.length,
            )) {
              if (guarded &&
                  !_disposed &&
                  _plans[planKey!]?.phase == ActionPhase.pending) {
                _writePlan(planKey, (
                  phase: ActionPhase.done,
                  cursor: index,
                  message: null,
                ));
              }
              return;
            }
          case SetStep(:final target, :final valueAst):
            if (!_bound.containsKey(target)) {
              final value = evaluate(
                valueAst,
                _context.copyWith(budget: budget),
              );
              if (budget.problem ?? _tooLargeFor(target, value)
                  case final problem?) {
                return stop(
                  index,
                  _isReported(problem)
                      ? problem
                      : _refuseOnce('@Set($target): $problem'),
                );
              }
              _keepBefore(retry, target);
              _write(
                target,
                value,
                by: retry,
                fromRecord: _readsRecord(current, valueAst, null),
              );
              _accept(target);
            }
          case ResetStep(:final targets):
            final decls = _result?.stateDeclarations ?? const {};
            for (final t in targets) {
              if (_disposed) return;
              if (_bound.containsKey(t)) continue;
              _keepBefore(retry, t);
              _write(t, decls[t], by: retry, pristine: true);
            }
        }
        final isHandledCustom = switch (step) {
          CustomStep(:final name) when _handled.containsKey(name) => true,
          _ => false,
        };
        if (guarded && !isHandledCustom) {
          final next = index + 1;
          _writePlan(planKey!, (
            phase: next == steps.length
                ? ActionPhase.done
                : ActionPhase.pending,
            cursor: next,
            message: null,
          ));
        }
      }
    } finally {
      if (guarded) {
        _runningActionNodes.remove(nodeId);
        _runningPlans.remove(planKey);
        _activeActions.remove(nodeId);
        _activePlans.remove(nodeId);
        _onChange();
      }
    }
  }

  /// A plan's own `@Set` or `@Reset` is about to write [name].
  void _keepBefore(PlanRetry? retry, String name) {
    if (retry == null || retry.before.containsKey(name)) return;
    retry.before[name] = _store.get(name);
    if (_fromRecord([StateRefNode(name)], null)) {
      retry.beforeFromRecord.add(name);
    }
  }

  void _setRun(String base, _Run run, {String? planKey, _PlanRun? planRun}) {
    _locallyRunActions.add(base);
    _actions[base] = run;
    if (planKey != null && planRun != null) {
      _setPlan(planKey, planRun);
    }
    _notifyStateChange();
  }

  int _nextAttempt(_Run? r) => r == null
      ? 1
      : r.phase == ActionPhase.done
      ? r.attempt + 1
      : r.attempt;

  Future<bool> _runHandled(
    ActionSpec spec,
    Map<String, Object?> params,
    String? formName,
    String nodeId, {
    Map<String, Object?> results = const {},
    String? planKey,
    int cursor = 0,
    int nextCursor = 0,
    bool done = false,
  }) async {
    final base = actionBaseKey(actionScope, spec.name, params);
    final last = _actions[base];
    if (last?.phase == ActionPhase.pending) return false;
    if (last?.phase == ActionPhase.done && spec.disableAfterSuccess) {
      return false;
    }
    final attempt = _nextAttempt(last);
    _activeActions[nodeId] = (base: base, spec: spec);
    _calls[base] = (name: spec.name, params: params);
    _setRun(
      base,
      (phase: ActionPhase.pending, attempt: attempt, message: null, data: null),
      planKey: planKey,
      planRun: planKey == null
          ? null
          : (phase: ActionPhase.pending, cursor: cursor, message: null),
    );
    ActionResult result;
    try {
      result = await spec.handler!(
        ActionInvocation(
          name: spec.name,
          params: params,
          idempotencyKey: '$base-$attempt',
          attempt: attempt,
          formState: _formPayload(formName),
          formName: formName,
          results: results,
        ),
      );
    } catch (e) {
      result = ActionFailure(errorMessage(e));
    }
    if (_disposed) return false;
    final success = result is ActionSuccess;
    _setRun(
      base,
      _settled(result, attempt),
      planKey: planKey,
      planRun: planKey == null
          ? null
          : (
              phase: success
                  ? done
                        ? ActionPhase.done
                        : ActionPhase.pending
                  : ActionPhase.failed,
              cursor: success ? nextCursor : cursor,
              message: switch (result) {
                ActionFailure(:final message) => message,
                ActionSuccess() => null,
              },
            ),
    );
    return success;
  }

  /// The current/next handled step at the plan cursor, or the first handled
  /// step after completion; the enclosing plan's phase takes precedence.
  /// Null when [action] has no handled steps.
  /// [ActionStatus.confirm] is the first confirm of any handled step.
  ActionStatus? actionStatus(OpenUiAction? action, {String nodeId = ''}) {
    final plan = action?._plan;
    final steps = plan?.steps ?? const <ActionStep>[];
    final handled = [
      for (final s in steps)
        if (s is CustomStep && _handled.containsKey(s.name)) s,
    ];
    if (plan == null || handled.isEmpty) return null;
    final activePlan = _activePlans[nodeId];
    final problem = activePlan == null ? _problemOf(plan, nodeId) : null;
    if (problem != null) {
      final tapped = _stopped.containsKey(_planId(plan));
      // One that is part done has failed at its step already.
      final run = _stoppedPlan(plan, nodeId)?.run;
      final failed = tapped || run?.phase == ActionPhase.failed;
      return ActionStatus(
        phase: failed ? ActionPhase.failed : ActionPhase.idle,
        idempotencyKey: '${_stepBase(handled.first)}-1',
        message: tapped ? problem : run?.message,
      );
    }
    final stopped = activePlan == null ? _stoppedPlan(plan, nodeId) : null;
    // A step the user has corrected is a new write, which has not failed.
    final corrected =
        (stopped?.corrected ?? false) &&
        stopped!.run.phase == ActionPhase.failed;
    final planState = activePlan != null
        ? (phase: ActionPhase.pending, cursor: activePlan.cursor, message: null)
        : corrected
        ? null
        : stopped?.run;
    final activeSteps = activePlan?.plan.steps ?? stopped?.plan.steps ?? steps;
    final cursor = planState?.cursor ?? stopped?.run.cursor ?? 0;
    final statusStep =
        _handledStepAtOrAfter(activeSteps, cursor) ??
        _handledStepAtOrAfter(activeSteps, 0)!;
    var spec = _handled[statusStep.name]!;
    final isActiveHandledStep =
        activePlan != null &&
        cursor < activeSteps.length &&
        activeSteps[cursor] is CustomStep &&
        _handled.containsKey((activeSteps[cursor] as CustomStep).name);
    final active = isActiveHandledStep ? _activeActions[nodeId] : null;
    if (active != null) {
      spec = active.spec;
    }
    final base = active?.base ?? _stepBase(statusStep);
    final r = _actions[base];
    final phase = planState?.phase ?? r?.phase ?? ActionPhase.idle;
    final disableAfterSuccess =
        phase == ActionPhase.done && _completedPlanIsDisabled(plan);
    return ActionStatus(
      phase: phase,
      idempotencyKey: '$base-${_nextAttempt(r)}',
      message: planState?.message ?? r?.message,
      confirm: [
        for (final s in handled) ?_handled[s.name]!.confirm,
      ].firstOrNull,
      disabled:
          phase == ActionPhase.pending ||
          phase == ActionPhase.unknown ||
          disableAfterSuccess ||
          (planState == null &&
              phase == ActionPhase.done &&
              spec.disableAfterSuccess),
    );
  }

  CustomStep? _handledStepAtOrAfter(List<ActionStep> steps, int start) {
    for (var i = start; i < steps.length; i++) {
      final step = steps[i];
      if (step is CustomStep && _handled.containsKey(step.name)) return step;
    }
    return null;
  }

  /// react-lang `retryQueries`: refetches the failed Queries, or every Query
  /// when none failed.
  void retryQueries() {
    if (_bundleBlocked) return;
    _queries.invalidate([for (final e in queryErrors) e.statementId!]);
  }

  /// react-lang's `toolProvider` prop: Queries and Mutations call [tools]
  /// from now on. Going from no tools to some, or back, starts a new Query
  /// manager, as react-lang does, so every Query fetches again.
  void setTools(List<OpenUiTool> tools) {
    if (_disposed) return;
    final had = _tools.isNotEmpty;
    _tools = {for (final t in tools) t.name: t};
    if (had == _tools.isNotEmpty) return;
    _cancelQueries();
    _queries.dispose();
    _queries = QueryManager(_tools.isEmpty ? null : _callTool);
    _cancelQueries = _queries.subscribe(_onQueryChange);
    _syncQueries();
    _onChange();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _runningActionNodes.clear();
    _runningPlans.clear();
    _activeActions.clear();
    _activePlans.clear();
    _locallyRunActions.clear();
    _locallyRunPlans.clear();
    _cancelStore();
    _cancelQueries();
    _queries.dispose();
    _store.dispose();
    _listeners.clear();
  }
}
