import '../lang/ast.dart';
import 'build_budget.dart';
import 'builtins.dart';
import 'errors.dart';
import '../lang/js.dart';
import '../lang/parser.dart' show ParseResult, loopVarName;
import '../lang/validation.dart';

/// A two-way binding: writing `$value` runs [expr] and stores the result in
/// [target]. Bound inputs receive this instead of the state's value.
final class ReactiveAssign implements JsFields {
  const ReactiveAssign(this.target, this.expr, {this.eachLists = const []});
  final String target;
  final Ast expr;

  /// The lists of the `@Each` loops around the binding's control.
  final List<Ast> eachLists;

  @override
  Map<String, Object?> get jsFields => {
    '__reactive': 'assign',
    'target': target,
    'expr': expr,
  };
}

/// lang-core `ACTION_STEPS`: each built-in step's runtime step type.
const Map<String, String> actionSteps = {
  'Run': 'run',
  'ToAssistant': 'continue_conversation',
  'OpenUrl': 'open_url',
  'Set': 'set',
  'Reset': 'reset',
};

/// An evaluated action: the steps a click runs, in order.
final class ActionPlan implements JsFields {
  const ActionPlan(
    this.steps, {
    this.source,
    this.calls = const [],
    this.eachLists = const [],
    this.problem,
  });
  final List<ActionStep> steps;

  /// The call this plan was evaluated from, with loop variables filled in.
  final Ast? source;

  /// The call behind each of [steps]; null for a step read from data.
  final List<Ast?> calls;

  /// The lists of the `@Each` loops around the plan's control.
  final List<Ast> eachLists;

  /// Whether an `@Each` around the plan's control repeats it.
  bool get inEach => eachLists.isNotEmpty;
  static const empty = ActionPlan([]);

  /// Why the values of this plan are not complete: one of them reached a limit.
  /// Such a plan does not run. Null when they are.
  final String? problem;

  /// This plan with [problem], unless it has one.
  ActionPlan stoppedBy(String problem) => ActionPlan(
    steps,
    source: source,
    calls: calls,
    eachLists: eachLists,
    problem: this.problem ?? problem,
  );

  @override
  Map<String, Object?> get jsFields => {'steps': steps};
}

/// A step of a plan; [jsFields] are lang-core's step object.
sealed class ActionStep implements JsFields {
  const ActionStep();
}

final class RunStep extends ActionStep {
  const RunStep(this.statementId, this.refType);
  final String statementId;
  final RuntimeRefType refType;

  @override
  Map<String, Object?> get jsFields => {
    'type': 'run',
    'statementId': statementId,
    'refType': refType.name,
  };
}

final class ToAssistantStep extends ActionStep {
  const ToAssistantStep(this.message, [this.context]);
  final String message;
  final Object? context;

  @override
  Map<String, Object?> get jsFields => {
    'type': 'continue_conversation',
    'message': message,
    'context': ?context,
  };
}

final class OpenUrlStep extends ActionStep {
  const OpenUrlStep(this.url);
  final String url;

  @override
  Map<String, Object?> get jsFields => {'type': 'open_url', 'url': url};
}

final class SetStep extends ActionStep {
  const SetStep(this.target, this.valueAst);
  final String target;
  final Ast valueAst;

  @override
  Map<String, Object?> get jsFields => {
    'type': 'set',
    'target': target,
    'valueAST': valueAst,
  };
}

final class ResetStep extends ActionStep {
  const ResetStep(this.targets);
  final List<String> targets;

  @override
  Map<String, Object?> get jsFields => {'type': 'reset', 'targets': targets};
}

/// A library action call such as `@CopyToClipboard(text)`. Only an
/// evaluated call creates one, so data cannot pose as a custom action.
final class CustomStep extends ActionStep {
  const CustomStep._(this.name, this.params);
  final String name;
  final Map<String, Object?> params;

  @override
  Map<String, Object?> get jsFields => {
    'type': 'custom_action',
    'name': name,
    'params': params,
  };
}

/// A library `@function` as the runtime calls it.
final class RuntimeFunction {
  const RuntimeFunction({
    required this.params,
    required this.fn,
    this.returns,
    this.localized,
  });
  final JsonSchema params;
  final JsonSchema? returns;
  final Object? Function(Map<String, Object?> args) fn;
  final Object? Function(Map<String, Object?> args, String locale)? localized;
}

/// Thrown when one evaluation builds more components than its [NodeBudget].
final class NodeLimitExceeded implements Exception {
  const NodeLimitExceeded(this.max);
  final int max;
}

/// Counts the components one evaluation builds, so `@Each` cannot expand a
/// program past [max]; [spend] throws [NodeLimitExceeded] beyond it. An
/// `@Each` item that builds no component (a string, a number) still costs
/// one, so nested loops of plain values are capped too.
final class NodeBudget {
  NodeBudget(this.max);
  final int max;
  int _spent = 0;
  int get spent => _spent;

  void spend() {
    if (++_spent > max) throw NodeLimitExceeded(max);
  }

  /// Spends one per component in [value], an evaluated tree.
  void spendTree(Object? value) {
    switch (value) {
      case ElementNode(:final props):
        spend();
        props.values.forEach(spendTree);
      case List():
        value.forEach(spendTree);
      case Map():
        value.values.forEach(spendTree);
    }
  }
}

/// Thrown at a value that `$variables` repeat without an end, or too often.
final class _EndlessState implements Exception {
  const _EndlessState.itself(this.variable) : _limit = null;
  const _EndlessState.limit(this.variable, int this._limit);
  final String variable;
  final int? _limit;

  @override
  String toString() => _limit == null
      ? '$variable contains itself'
      : '$variable is repeated too often by variables that read each other '
            '(more than $_limit times)';
}

final class _Visit {
  _Visit(this.source);

  /// The element, or the expression that builds one.
  final Object source;
  bool open = false;
  bool repeated = false;
}

/// The elements and expressions one evaluation has resolved. A `$variable` can
/// hold elements that read `$variables`, so an element can come back inside
/// itself without an end, or twice in each of two that come back twice, and
/// so on.
final class ElementTrail {
  /// The most components that one evaluation builds where a repeated component
  /// is inside another repeated one. A loop that shows the same card in each
  /// row does not count, however many components the card has. After the limit
  /// no component is repeated at all.
  static const maxRepeated = 10000;

  final Map<Object, _Visit> _visits = Map.identity();
  final Map<ElementNode, int> _sizes = Map.identity();
  final Map<Object, String> _holders = Map.identity();
  final Set<String> _read = {};

  /// Whether a variable that was read holds an element or an expression. Until
  /// then nothing can come back, and most pages need no trail.
  bool _holdsSyntax = false;
  final Map<String, Object?> _unsearched = {};
  final Set<String> _reported = {};
  var _last = r'A $variable';

  /// How many repeated sources, and how many results of this evaluation that
  /// are resolved once more, are open.
  int _repeatDepth = 0;
  int _againDepth = 0;
  int _repeated = 0;

  /// [el] with the props that [resolve] gives it.
  ElementNode visit(ElementNode el, Map<String, Object?> Function() resolve) {
    if (!_holdsSyntax) return el.withProps(resolve());
    final known = _visits[el];
    // A result of this evaluation, resolved once more.
    final again = known != null && !identical(known.source, el);
    if (again) _againDepth++;
    try {
      return _open(el, again ? 0 : 1, () {
        final out = el.withProps(resolve());
        _visits[out] = _visits[el]!;
        return out;
      });
    } finally {
      if (again) _againDepth--;
    }
  }

  /// What [resolve] gives for [expression], a prop's value. An expression that
  /// a result still holds counts: each time a result is resolved again, the
  /// lists and records of a `$variable` in it expand.
  Object? visitExpression(Ast expression, Object? Function() resolve) {
    if (!_holdsSyntax) return resolve();
    final again = _againDepth;
    if (again > 0) _spend(expression, 1);
    // What it gives is new, not a result that is resolved once more.
    _againDepth = 0;
    try {
      // What a variable holds is visited itself.
      return expression is StateRefNode
          ? resolve()
          : _open(expression, 0, resolve);
    } finally {
      _againDepth = again;
    }
  }

  T _open<T>(Object source, int cost, T Function() resolve) {
    final known = _visits[source];
    final visit = known ?? (_visits[source] = _Visit(source));
    if (visit.open) throw _EndlessState.itself(_holderOf(visit.source));
    if (known != null && identical(known.source, source)) visit.repeated = true;
    if (_repeatDepth > 1) _spend(source, cost);
    if (visit.repeated && _repeated > maxRepeated) _spend(source, 0);
    visit.open = true;
    if (visit.repeated) _repeatDepth++;
    try {
      return resolve();
    } finally {
      if (visit.repeated) _repeatDepth--;
      visit.open = false;
    }
  }

  /// Counts [el], which has nothing to resolve. In a result that is resolved
  /// once more it is counted already.
  void visitStatic(ElementNode el) {
    if (_repeatDepth > 1 && _againDepth == 0) _spend(el, _sizeOf(el));
  }

  /// Notes that `$variable` [name] gave [value].
  void read(String name, Object? value) {
    if (_read.add(name)) {
      _unsearched[name] = value;
      _holdsSyntax = _holdsSyntax || holdsSyntax(value);
    }
    _last = name;
  }

  /// Reports [error] with [report]: once for each variable that contains
  /// itself, and once for the limit.
  void _reportOnce(_EndlessState error, void Function(String)? report) {
    if (_reported.add(error._limit == null ? error.variable : '')) {
      report?.call('$error');
    }
  }

  void _spend(Object value, int count) {
    if ((_repeated += count) > maxRepeated) {
      throw _EndlessState.limit(_holderOf(value), maxRepeated);
    }
  }

  /// The variable that holds [value], an element or an expression. For one
  /// that this evaluation built, the last variable it read.
  String _holderOf(Object value) {
    void search(Object? held, String name) {
      if (held is ElementNode || held is Ast) {
        _holders.putIfAbsent(held!, () => name);
      }
      switch (held) {
        case ElementNode(:final props):
          search(props, name);
        case List():
          for (final item in held) {
            search(item, name);
          }
        case Map():
          for (final item in held.values) {
            search(item, name);
          }
      }
    }

    _unsearched.forEach((name, held) => search(held, name));
    _unsearched.clear();
    return _holders[value] ?? _last;
  }

  int _sizeOf(Object? value) => switch (value) {
    final ElementNode el => _sizes[el] ??= 1 + _sizeOf(el.props),
    List() => value.fold(0, (sum, item) => sum + _sizeOf(item)),
    Map() => _sizeOf(value.values.toList()),
    _ => 0,
  };
}

/// Whether [value] is or holds an element or an expression.
bool holdsSyntax(Object? value) => switch (value) {
  ElementNode() || Ast() => true,
  List() => value.any(holdsSyntax),
  Map() => value.values.any(holdsSyntax),
  _ => false,
};

/// What evaluation reads from: state, statement refs, library calls.
final class EvaluationContext {
  const EvaluationContext({
    required this.getState,
    required this.resolveRef,
    this.functions = const {},
    this.actions = const {},
    this.extraScope,
    this.reportError,
    this.locale,
    this.nodes,
    this.trail,
    this.budget,
    this.problemOf,
    this.eachLists = const [],
  });

  final Object? Function(String name) getState;
  final Object? Function(String name) resolveRef;
  final Map<String, RuntimeFunction> functions;

  /// Library action param schemas by name.
  final Map<String, JsonSchema> actions;
  final Map<String, Object?>? extraScope;
  final void Function(String message)? reportError;

  /// The intl locale functions format in; null for the reference's en-US output.
  final String? locale;

  /// Caps the components this evaluation builds; null for no cap.
  final NodeBudget? nodes;

  /// Caps what this evaluation builds; null for no cap.
  final BuildBudget? budget;

  /// Why the statement or `$variable` of this name has no value, when a limit
  /// is the reason; else null.
  final String? Function(String name)? problemOf;

  /// The elements this evaluation has resolved; null before the first one.
  final ElementTrail? trail;

  /// The lists of the `@Each` loops whose template this evaluates.
  final List<Ast> eachLists;

  EvaluationContext copyWith({
    Object? Function(String name)? getState,
    Object? Function(String name)? resolveRef,
    Map<String, Object?>? extraScope,
    void Function(String message)? reportError,
    NodeBudget? nodes,
    ElementTrail? trail,
    BuildBudget? budget,
    List<Ast>? eachLists,
  }) => EvaluationContext(
    getState: getState ?? this.getState,
    resolveRef: resolveRef ?? this.resolveRef,
    functions: functions,
    actions: actions,
    extraScope: extraScope ?? this.extraScope,
    reportError: reportError ?? this.reportError,
    locale: locale,
    nodes: nodes ?? this.nodes,
    trail: trail ?? this.trail,
    budget: budget ?? this.budget,
    problemOf: problemOf,
    eachLists: eachLists ?? this.eachLists,
  );

  /// Whether [size] more, built by [what], is within the [budget].
  bool _spend(String what, int size) {
    final budget = this.budget;
    if (budget == null || budget.spend(size)) return true;
    _reportOnce('', '$what: the answer builds too much text or too many items');
    return false;
  }

  /// Reports [message] for the first value that reaches the limit [key].
  void _reportOnce(String key, String message) {
    if (budget?.reach(key, message) ?? true) reportError?.call(message);
  }

  void _noteProblem(String name) {
    if (problemOf?.call(name) case final problem?) budget?.miss(problem);
  }

  Object? _readState(String name) {
    final value = getState(name);
    _noteProblem(name);
    trail?.read(name, value);
    return value;
  }
}

/// Whether a component's prop is a `$binding` (two-way) prop.
typedef IsReactiveProp = bool Function(String component, String prop);

/// lang-core `evaluate`. [reactive] is lang-core's schema context: present
/// when evaluating props for rendering.
Object? evaluate(Ast node, EvaluationContext ctx, [IsReactiveProp? reactive]) {
  final budget = ctx.budget;
  final misses = budget?.misses;
  final result = _evaluate(node, ctx, reactive);
  // `large > 5 ? pay : refund` must not pick one without its condition.
  return result is ActionPlan && budget != null && budget.misses != misses
      ? result.stoppedBy(budget.lastProblem!)
      : result;
}

Object? _evaluate(Ast node, EvaluationContext ctx, IsReactiveProp? reactive) {
  switch (node) {
    case StrNode(:final value):
      return value;
    case NumNode(:final value):
      return value;
    case BoolNode(:final value):
      return value;
    case NullNode():
      return null;
    case PlaceholderNode(:final name):
      ctx._noteProblem(name);
      return null;
    case ValueNode(value: final _Incomplete item):
      ctx.budget?.miss(item.problem);
      return item.value;
    case ValueNode(:final value):
      return value;
    case StateRefNode(:final name):
      return ctx.extraScope?[name] ?? ctx._readState(name);
    case RefNode(:final name) || RuntimeRefNode(:final name):
      ctx._noteProblem(name);
      return ctx.resolveRef(name);
    case ArrNode(:final elements):
      if (!ctx._spend('A list', 1 + _itemSize * elements.length)) return null;
      final misses = ctx.budget?.misses;
      final problems = <Object, String>{};
      final list = [
        for (final (i, e) in elements.indexed)
          _evaluatePart(e, ctx, i, problems),
      ];
      if (ctx.budget?.misses != misses) _incompleteIn[list] = problems;
      return list;
    case ObjNode(:final entries):
      if (!ctx._spend('A record', 1 + _fieldSize * entries.length)) return null;
      final misses = ctx.budget?.misses;
      final problems = <Object, String>{};
      final record = Js.object([
        for (final (k, v) in entries)
          MapEntry(k, _evaluatePart(v, ctx, k, problems)),
      ]);
      if (ctx.budget?.misses != misses) _incompleteIn[record] = problems;
      return record;
    case CompNode():
      return _evaluateCall(node, ctx, reactive);
    case BinOpNode(:final op, :final left, :final right):
      if (op == '&&' || op == '||') {
        final (l, picks) = _evaluateChoice(left, ctx);
        if (!picks) return null;
        return Js.truthy(l) == (op == '&&') ? evaluate(right, ctx) : l;
      }
      if (op == '+') return _sum(node, ctx);
      final l = evaluate(left, ctx);
      final r = evaluate(right, ctx);
      switch (op) {
        case '-':
          return Js.toNumber(l).toDouble() - Js.toNumber(r).toDouble();
        case '*':
          return Js.toNumber(l).toDouble() * Js.toNumber(r).toDouble();
        case '/':
          final d = Js.toNumber(r);
          return d == 0 ? 0 : Js.toNumber(l) / d;
        case '%':
          final d = Js.toNumber(r);
          return d == 0 ? 0 : Js.toNumber(l).toDouble().remainder(d.toDouble());
        case '==':
          return Js.looseEquals(l, r);
        case '!=':
          return !Js.looseEquals(l, r);
        case '>':
          return Js.toNumber(l) > Js.toNumber(r);
        case '<':
          return Js.toNumber(l) < Js.toNumber(r);
        case '>=':
          return Js.toNumber(l) >= Js.toNumber(r);
        case '<=':
          return Js.toNumber(l) <= Js.toNumber(r);
      }
      return null;
    case UnaryOpNode(:final op, :final operand):
      if (op == '!') return !Js.truthy(evaluate(operand, ctx));
      if (op == '-') return -Js.toNumber(evaluate(operand, ctx)).toDouble();
      return null;
    case TernaryNode(:final condition, :final then, :final otherwise):
      final (value, picks) = _evaluateChoice(condition, ctx);
      if (!picks) return null;
      return evaluate(Js.truthy(value) ? then : otherwise, ctx);
    case MemberNode(:final object, :final field):
      final obj = evaluate(object, ctx);
      if (obj == null) return null;
      // A list plucks the field from every item.
      if (obj is List && field != 'length') {
        if (!ctx._spend('".$field"', obj.length)) return null;
        return [for (final item in obj) Js.property(item, field)];
      }
      return Js.property(obj, field);
    case IndexNode(:final object, :final index):
      final obj = evaluate(object, ctx);
      final (idx, picks) = _evaluateChoice(index, ctx);
      if (obj == null || idx == null || !picks) return null;
      return Js.property(
        obj,
        obj is List ? Js.numberToString(Js.toNumber(idx)) : Js.string(idx),
      );
    case AssignNode(:final target, :final value):
      return ReactiveAssign(target, value, eachLists: ctx.eachLists);
  }
}

/// The value of [node], which picks something else, and whether it can: one
/// that misses a part picks nothing, neither "pay" nor "refund".
(Object?, bool) _evaluateChoice(Ast node, EvaluationContext ctx) {
  final misses = ctx.budget?.misses;
  final value = evaluate(node, ctx);
  return (value, ctx.budget?.misses == misses);
}

/// A value that a loop variable gives, which misses a part because of [problem].
final class _Incomplete implements JsFields {
  const _Incomplete(this.value, this.problem);
  final Object? value;
  final String problem;

  @override
  Map<String, Object?> get jsFields => {'incomplete': value};
}

/// The items of a list and the fields of a record that miss a value, and why.
/// A loop reads them after the expression that built them. A list or a record
/// that is written out in another one has its own, and none there.
final Expando<Map<Object, String>> _incompleteIn = Expando();

/// The value of [part], which is noted in [problems] under [key] when a value
/// in it is missing.
Object? _evaluatePart(
  Ast part,
  EvaluationContext ctx,
  Object key,
  Map<Object, String> problems,
) {
  final budget = ctx.budget;
  final misses = budget?.misses;
  final value = evaluate(part, ctx);
  if (budget == null || budget.misses == misses) return value;
  final saysIt =
      (part is ArrNode || part is ObjNode) &&
      value != null &&
      _incompleteIn[value] != null;
  if (!saysIt) problems[key] = budget.lastProblem!;
  return value;
}

/// [value] as an expression, like [literalAst], with the reason for each item
/// and field that is not complete.
Ast _literalWithProblems(Object? value) {
  final problems = value is List || value is Map ? _incompleteIn[value!] : null;
  Ast part(Object key, Object? value) => switch (problems?[key]) {
    null => _literalWithProblems(value),
    final problem => ValueNode(_Incomplete(value, problem)),
  };

  return switch (value) {
    List() => ArrNode([for (final (i, v) in value.indexed) part(i, v)]),
    Map() => ObjNode([
      for (final MapEntry(:key, value: v) in value.entries)
        ('$key', part('$key', v)),
    ]),
    _ => literalAst(value),
  };
}

/// The loop item [index] of [list], when evaluating the list missed a value
/// because of [problem].
Ast _incompleteItem(List<Object?> list, int index, String problem) {
  final item = list[index];
  final problems = _incompleteIn[list];
  // A function can have picked or sorted its items by what is missing.
  if (problems == null) return ValueNode(_Incomplete(item, problem));
  return switch (problems[index]) {
    null => _literalWithProblems(item),
    final problem => ValueNode(_Incomplete(item, problem)),
  };
}

/// `a + b + c`, from left to right. Null when it is too long: a part of a text
/// must not look like all of it.
Object? _sum(BinOpNode node, EvaluationContext ctx) {
  final rest = <Ast>[];
  Ast first = node;
  while (first is BinOpNode && first.op == '+') {
    rest.add(first.right);
    first = first.left;
  }
  var sum = evaluate(first, ctx);
  for (final part in rest.reversed) {
    final next = evaluate(part, ctx);
    if (sum is String || next is String) {
      final a = _text(sum, ctx, '"+"'), b = _text(next, ctx, '"+"');
      if (a == null || b == null) return null;
      final length = a.length + b.length;
      if (length > maxTextLength) return _tooLong('"+"', ctx);
      if (!ctx._spend('"+"', _textCost(length))) return null;
      sum = a + b;
    } else if (sum is List && next is List) {
      // lang-core makes a number of each side, so two lists are 0.
      if (!ctx._spend('"+"', sum.length + next.length)) return null;
      sum = [...sum, ...next];
    } else {
      sum = Js.toNumber(sum).toDouble() + Js.toNumber(next).toDouble();
    }
  }
  return sum;
}

/// [value] as text; null when that is too long.
String? _text(Object? value, EvaluationContext ctx, String what) =>
    value is List && isTooLong(value, records: false)
    ? _tooLong(what, ctx)
    : Js.string(value ?? '');

Null _tooLong(String what, EvaluationContext ctx) {
  ctx._reportOnce(what, '$what: ${const TextTooLong()}');
  return null;
}

final Set<String> _stepNames = {
  ...builtinStepSpecs.map((s) => s.name),
  'Action',
};

Object? _evaluateCall(
  CompNode node,
  EvaluationContext ctx,
  IsReactiveProp? reactive,
) {
  final builtin = builtinFunctions[node.name];
  if (builtin != null) {
    final result = builtin.fn(_builtinArgs(node, ctx));
    return ctx._spend('@${node.name}', _builtSize(result)) ? result : null;
  }
  if (node.name == 'Each') return _evaluateEach(node.args, ctx, reactive);
  if (_stepNames.contains(node.name)) {
    return _evaluateAction(ctx, (ctx) => _evaluateActionCall(node, ctx));
  }
  final fn = ctx.functions[node.name];
  if (fn != null) return _callFunction(node.name, fn, node, ctx);
  final action = ctx.actions[node.name];
  if (action != null) {
    return _evaluateAction(ctx, (ctx) {
      final args = _callArgs(node, ctx, action);
      // It does not run, but its control still has a status.
      if (ctx.budget?.problem != null) {
        return _single(CustomStep._(node.name, const {}), node, ctx);
      }
      if (_missesRequired(args, action)) return ActionPlan.empty;
      final params = _checkValue(
        args,
        action,
        node.name,
        '',
        ctx,
        strict: true,
      );
      if (identical(params, invalid)) return ActionPlan.empty;
      return _single(
        CustomStep._(node.name, (params as Map).cast()),
        node,
        ctx,
      );
    });
  }
  final mapped = node.mappedProps;
  if (mapped == null) return null;
  ctx.nodes?.spend();
  if (!ctx._spend(node.name, _componentSize)) return null;
  final props = <String, Object?>{};
  final missing = <String, String>{};
  for (final MapEntry(key: prop, :value) in mapped.entries) {
    if (value is StateRefNode && (reactive?.call(node.name, prop) ?? false)) {
      props[prop] = ReactiveAssign(value.name, const StateRefNode(r'$value'));
    } else if (value is StateRefNode) {
      props[prop] = reactive != null
          ? _noting(ctx, prop, missing, (ctx) => ctx._readState(value.name))
          : value;
    } else {
      props[prop] = _noting(
        ctx,
        prop,
        missing,
        (ctx) => evaluate(value, ctx, reactive),
      );
    }
  }
  final element = ElementNode(
    typeName: node.name,
    props: props,
    partial: false,
    hasDynamicProps: true,
  );
  if (missing.isNotEmpty) missingOf[element] = missing;
  if (reactive != null) {
    for (final MapEntry(:key, :value) in props.entries.toList()) {
      if (value is ElementNode) {
        props[key] = evaluateElement(value, ctx, reactive);
      } else if (value is List) {
        props[key] = [
          for (final item in value)
            item is ElementNode ? evaluateElement(item, ctx, reactive) : item,
        ];
      }
    }
  }
  return element;
}

/// An action with a budget of its own: it must be complete to run, whatever
/// the rest of the page needs. When it is not, the tap says so.
ActionPlan _evaluateAction(
  EvaluationContext ctx,
  ActionPlan Function(EvaluationContext ctx) build,
) {
  final page = ctx.budget;
  if (page == null || page.isAction) return build(ctx);
  final own = page.forAction();
  final messages = <String>[];
  final plan = build(ctx.copyWith(budget: own, reportError: messages.add));
  if (own.problem case final problem?) return plan.stoppedBy(problem);
  final report = ctx.reportError;
  if (report != null) messages.forEach(report);
  return plan;
}

Map<String, String> missingProps(ElementNode el) => missingOf[el] ?? const {};

/// What [build] gives for [prop], which is noted in [missing] when a value in
/// it is missing.
Object? _noting(
  EvaluationContext ctx,
  String prop,
  Map<String, String> missing,
  Object? Function(EvaluationContext ctx) build,
) {
  final page = ctx.budget;
  if (page == null) return build(ctx);
  final own = page.isUsedUp ? page.part() : page;
  final misses = own.misses;
  final value = build(identical(own, page) ? ctx : ctx.copyWith(budget: own));
  if (own.misses != misses) missing[prop] = own.lastProblem!;
  return value;
}

/// Built-in functions' and steps' param names, in order.
final Map<String, List<String>> _builtinParams = {
  for (final f in builtinFunctionSpecs) f.name: f.params.keys.toList(),
  for (final s in builtinStepSpecs) s.name: s.params.keys.toList(),
};

/// The built-ins whose only parameter is a list, with its name.
final Map<String, String> _listBuiltins = {
  for (final f in builtinFunctionSpecs)
    if (f.params.length == 1 && f.params.keys.single != 'number')
      f.name: f.params.keys.single,
};

/// A built-in's args. A function of one list also takes its values as separate
/// arguments: `@Max(\$n - 1, 1)`. lang-core gives 0 for that and reports
/// nothing, and models write it.
Map<String, Object?> _builtinArgs(CompNode node, EvaluationContext ctx) {
  final args = _evaluateArgs(node, ctx);
  final list = _listBuiltins[node.name];
  if (list == null || args[list] is List) return args;
  final first = args[list];
  // A Query that is still loading: a list, and not the first of the items.
  if (first == null && list == 'array') return args;
  if (node.args.length < 2 && !(first is num && list == 'numbers')) return args;
  return {
    list: [
      first,
      for (final arg in node.args.skip(1))
        if (evaluate(arg, ctx) case final value)
          if (value is List) ...value else value,
    ],
  };
}

/// A call's args by name. The parser names them in mappedProps; an AST
/// from parseExpression alone is named here, by [params] or the built-in's.
Map<String, Object?> _evaluateArgs(
  CompNode node,
  EvaluationContext ctx, [
  List<String>? params,
]) {
  final names = params ?? _builtinParams[node.name] ?? const [];
  final named =
      node.mappedProps ??
      {
        for (var i = 0; i < names.length && i < node.args.length; i++)
          names[i]: node.args[i],
      };
  return {
    for (final MapEntry(:key, :value) in named.entries)
      key: evaluate(value, ctx),
  };
}

/// A library call's args; an explicit null for an optional param is dropped
/// so its default applies.
Map<String, Object?> _callArgs(
  CompNode node,
  EvaluationContext ctx,
  JsonSchema params,
) {
  final required = (params['required'] as List?) ?? const [];
  final names = ((params['properties'] as Map?) ?? const {}).keys;
  final args = _evaluateArgs(node, ctx, [for (final n in names) '$n']);
  args.removeWhere((key, value) => value == null && !required.contains(key));
  return args;
}

Object? _checkValue(
  Object? value,
  JsonSchema schema,
  String name,
  String path,
  EvaluationContext ctx, {
  bool strict = false,
}) {
  final vctx = ValidationContext();
  final checked = validateSchemaValue(value, schema, name, path, vctx);
  for (final e in vctx.errors) {
    ctx.reportError?.call('@$name: ${e.message}');
  }
  return strict && vctx.errors.isNotEmpty ? invalid : checked;
}

bool _missesRequired(Map<String, Object?> args, JsonSchema params) {
  final required = (params['required'] as List?) ?? const [];
  final props = (params['properties'] as Map?) ?? const {};
  return required.any(
    (key) => args[key] == null && identical(schemaDefault(props[key]), absent),
  );
}

Object? _callFunction(
  String name,
  RuntimeFunction def,
  CompNode node,
  EvaluationContext ctx,
) {
  final raw = _callArgs(node, ctx, def.params);
  if (_missesRequired(raw, def.params)) return null;
  final args = _checkValue(raw, def.params, name, '', ctx);
  if (identical(args, invalid)) return null;
  final read = (args as Map).values.whereType<String>().fold(
    0,
    (size, text) => size + _textCost(text.length),
  );
  if (!ctx._spend('@$name', read)) return null;
  Object? result;
  try {
    final named = args.cast<String, Object?>();
    final locale = ctx.locale;
    final localized = def.localized;
    result = locale != null && localized != null
        ? localized(named, locale)
        : def.fn(named);
  } on TextTooLong {
    return _tooLong('@$name', ctx);
  } catch (e) {
    ctx.reportError?.call('@$name threw: ${errorMessage(e)}');
    return null;
  }
  if (!ctx._spend('@$name', _builtSize(result))) return null;
  final returns = def.returns;
  if (returns == null) return result;
  final checked = _checkValue(result, returns, name, '/returns', ctx);
  return identical(checked, invalid) ? null : checked;
}

int _builtSize(Object? result) => switch (result) {
  String() => _textCost(result.length),
  List() => result.length,
  _ => 1,
};

/// `Action([...])` flattens plans; a stray `{type: ...}` map from data becomes
/// a built-in step when it has a known legacy shape, and is dropped otherwise.
ActionPlan _flatten(
  List<Object?> values,
  CompNode source,
  EvaluationContext ctx,
) {
  final steps = <ActionStep>[];
  final calls = <Ast?>[];
  String? problem;
  for (final v in values) {
    if (v is ActionPlan) problem ??= v.problem;
    final own = v is ActionPlan ? v.steps : dataSteps(v);
    steps.addAll(own);
    calls.addAll(
      v is ActionPlan && v.calls.length == own.length
          ? v.calls
          : List.filled(own.length, null),
    );
  }
  return ActionPlan(
    steps,
    source: source,
    calls: calls,
    eachLists: ctx.eachLists,
    problem: problem,
  );
}

ActionPlan _single(ActionStep step, CompNode call, EvaluationContext ctx) =>
    ActionPlan([step], source: call, calls: [call], eachLists: ctx.eachLists);

/// [step] with [params] in place of its own, or null when the action's schema
/// does not accept them.
CustomStep? withParams(
  CustomStep step,
  Map<String, Object?> params,
  EvaluationContext ctx,
) {
  final schema = ctx.actions[step.name];
  if (schema == null || _missesRequired(params, schema)) return null;
  final checked = _checkValue(params, schema, step.name, '', ctx, strict: true);
  return identical(checked, invalid)
      ? null
      : CustomStep._(step.name, (checked as Map).cast());
}

/// The steps a value read from data may run: a `{steps: [...]}` plan's, or
/// one step object's, kept only as `open_url` (with a string URL) or
/// `continue_conversation`, so data cannot set state, fire Mutations or pose
/// as a library action.
List<ActionStep> dataSteps(Object? value) =>
    value is Map && value['steps'] is List
    ? [for (final s in value['steps'] as List) ?_legacyStep(s)]
    : [?_legacyStep(value)];

ActionStep? _legacyStep(Object? v) {
  if (v is! Map) return null;
  return switch (v['type']) {
    'open_url' when v['url'] is String => OpenUrlStep(v['url'] as String),
    'continue_conversation' => ToAssistantStep(
      Js.string(v['message'] ?? ''),
      v['context'],
    ),
    _ => null,
  };
}

ActionPlan _evaluateActionCall(CompNode node, EvaluationContext ctx) {
  final args = node.args;
  switch (node.name) {
    case 'Action':
      final list = args.isNotEmpty ? evaluate(args[0], ctx) : const [];
      return _flatten(list is List ? list : const [], node, ctx);
    case 'ToAssistant':
      final a = _evaluateArgs(node, ctx);
      return _single(
        ToAssistantStep(
          _text(a['message'], ctx, '@ToAssistant') ?? '',
          a['context'],
        ),
        node,
        ctx,
      );
    case 'OpenUrl':
      final a = _evaluateArgs(node, ctx);
      return _single(
        OpenUrlStep(_text(a['url'], ctx, '@OpenUrl') ?? ''),
        node,
        ctx,
      );
    case 'Run':
      final ref = args.isNotEmpty ? args[0] : null;
      return ref is RuntimeRefNode
          ? _single(RunStep(ref.name, ref.refType), node, ctx)
          : ActionPlan.empty;
    case 'Set':
      return args.length >= 2 && args[0] is StateRefNode
          ? _single(SetStep((args[0] as StateRefNode).name, args[1]), node, ctx)
          : ActionPlan.empty;
    case 'Reset':
      final targets = [
        for (final a in args)
          if (a is StateRefNode) a.name,
      ];
      return targets.isEmpty
          ? ActionPlan.empty
          : _single(ResetStep(targets), node, ctx);
  }
  return ActionPlan.empty;
}

/// Replaces `Ref(varName)` with the loop item's literal, so deferred steps
/// (like `@Set` inside an `@Each` template) capture the value.
Ast substituteRef(Ast node, String varName, Ast value) {
  Ast sub(Ast a) => substituteRef(a, varName, value);
  switch (node) {
    case RefNode(:final name):
      return name == varName ? value : node;
    case MemberNode(:final object, :final field):
      final subObj = sub(object);
      if (subObj is ObjNode) {
        for (final (k, v) in subObj.entries) {
          if (k == field) return v;
        }
      }
      return MemberNode(subObj, field);
    case IndexNode(:final object, :final index):
      return IndexNode(sub(object), sub(index));
    case BinOpNode(:final op, :final left, :final right):
      return BinOpNode(op, sub(left), sub(right));
    case UnaryOpNode(:final op, :final operand):
      return UnaryOpNode(op, sub(operand));
    case TernaryNode(:final condition, :final then, :final otherwise):
      return TernaryNode(sub(condition), sub(then), sub(otherwise));
    case ArrNode(:final elements):
      return ArrNode(elements.map(sub).toList());
    case ObjNode(:final entries):
      return ObjNode([for (final (k, v) in entries) (k, sub(v))]);
    case CompNode(:final args, :final mappedProps):
      if (node.name == 'Each' && args.length >= 3) {
        final innerVar = loopVarName(args[1]);
        if (innerVar == varName) {
          // The list is evaluated in the enclosing scope, but this Each's
          // declaration shadows the enclosing loop inside its template.
          return node.copyWith(
            args: [sub(args[0]), ...args.skip(1)],
            mappedProps: mappedProps,
          );
        }
      }
      // Most args are in mappedProps too: doing them twice at each level would
      // double the work with each call inside a call.
      final done = Map<Ast, Ast>.identity();
      return node.copyWith(
        args: [for (final arg in args) done[arg] = sub(arg)],
        mappedProps: mappedProps?.map((k, v) => MapEntry(k, done[v] ?? sub(v))),
      );
    case AssignNode(:final target, :final value):
      return AssignNode(target, sub(value));
    default:
      return node;
  }
}

List<Object?> _evaluateEach(
  List<Ast> args,
  EvaluationContext ctx,
  IsReactiveProp? reactive,
) {
  if (args.length < 3) return const [];
  final misses = ctx.budget?.misses;
  final list = evaluate(args[0], ctx);
  if (list is! List) return const [];
  final problem = ctx.budget?.misses == misses ? null : ctx.budget!.lastProblem;
  final varName = loopVarName(args[1]);
  if (varName == null) return const [];
  final rows = <Object?>[];
  final template = _nodeSize * _countNodes(args[2]);
  for (final (index, item) in list.indexed) {
    // With [EvaluationContext.nodes], each round counts there.
    final round = ctx.nodes == null ? _roundSize + template : 0;
    final copied = sizeOf(item, most: maxTextLength, text: (_) => 1);
    if (!ctx._spend('@Each', round + copied)) return const [];
    rows.add(() {
      final before = ctx.nodes?.spent;
      final childCtx = ctx.copyWith(
        resolveRef: (ref) => ref == varName ? item : ctx.resolveRef(ref),
        eachLists: [...ctx.eachLists, args[0]],
      );
      final result = evaluate(
        substituteRef(
          args[2],
          varName,
          problem == null
              ? literalAst(item)
              : _incompleteItem(list, index, problem),
        ),
        childCtx,
        reactive,
      );
      final out = reactive != null && result is ElementNode
          ? evaluateElement(result, childCtx, reactive)
          : result;
      if (before != null && ctx.nodes!.spent == before) ctx.nodes!.spend();
      return out;
    }());
  }
  return rows;
}

/// What these count as in a [BuildBudget] next to an item that is only copied:
/// about as much more as they take.
const _roundSize = 20, _nodeSize = 2;
const _componentSize = 30, _itemSize = 4, _fieldSize = 8;
int _countNodes(Ast node) =>
    childAsts(node).fold(1, (sum, child) => sum + _countNodes(child));
int _textCost(int length) => 2 * textSize(length);

/// lang-core `evaluateElementProps`: evaluates each prop, reporting a failure to [errors] instead of throwing.
ElementNode evaluateElementProps(
  ElementNode el,
  EvaluationContext ctx,
  IsReactiveProp reactive,
  List<OpenUiError> errors,
) {
  if (!el.hasDynamicProps) {
    ctx.trail?.visitStatic(el);
    return el;
  }
  final trail = ctx.trail ?? ElementTrail();
  var key = '';
  void report(String message) => errors.add(
    OpenUiError(
      source: OpenUiErrorSource.runtime,
      code: OpenUiErrorCode.runtimeError,
      component: el.typeName,
      statementId: el.statementId,
      message: 'Evaluating prop "$key" on ${el.typeName} failed: $message',
      hint: 'Check the expression used for prop "$key"',
    ),
  );
  final propCtx = ctx.copyWith(reportError: report, trail: trail);
  final missing = {...?missingOf[el]};
  final resolved = trail.visit(el, () {
    final out = <String, Object?>{};
    for (final MapEntry(key: prop, :value) in el.props.entries) {
      key = prop;
      try {
        out[prop] = _noting(
          propCtx,
          prop,
          missing,
          (ctx) => evaluateProp(
            value,
            ctx,
            reactive,
            reactive(el.typeName, prop),
            recurseElement: (child) =>
                evaluateElementProps(child, ctx, reactive, errors),
          ),
        );
      } on NodeLimitExceeded {
        rethrow;
      } on _EndlessState catch (e) {
        out[prop] = null;
        missing[prop] = '$e';
        trail._reportOnce(e, report);
      } catch (e) {
        // lang-core keeps the raw value; Dart props never hold syntax, so it reads as null.
        out[prop] = null;
        report(errorMessage(e));
      }
    }
    return out;
  });
  if (missing.isNotEmpty) missingOf[resolved] = missing;
  return resolved;
}

/// lang-core `evaluateRoot`: the root element, or the component a runtime entry picks; null if none.
ElementNode? evaluateRoot(
  ParseResult result,
  EvaluationContext ctx,
  IsReactiveProp reactive,
  List<OpenUiError> errors,
) {
  final root = result.root;
  if (root != null) return evaluateElementProps(root, ctx, reactive, errors);
  final expression = result.rootExpression;
  if (expression == null) return null;
  final value = evaluate(expression, ctx, reactive);
  if (value is ElementNode) {
    return evaluateElementProps(value, ctx, reactive, errors);
  }
  errors.add(
    const OpenUiError(
      source: OpenUiErrorSource.runtime,
      code: OpenUiErrorCode.noRoot,
      statementId: 'root',
      message: 'root does not evaluate to a component',
    ),
  );
  return null;
}

/// lang-core `stripReactiveAssign`: a binding read as its current state value.
Object? stripReactiveAssign(Object? value, EvaluationContext ctx) =>
    value is ReactiveAssign ? ctx.getState(value.target) : value;

/// lang-core `evaluateElementInline` / `evaluateElementProps`: resolves every
/// prop of an element for rendering.
ElementNode evaluateElement(
  ElementNode el,
  EvaluationContext ctx,
  IsReactiveProp reactive,
) {
  if (!el.hasDynamicProps) {
    ctx.trail?.visitStatic(el);
    return el;
  }
  final trail = ctx.trail ?? ElementTrail();
  final propCtx = ctx.trail == null ? ctx.copyWith(trail: trail) : ctx;
  final missing = {...?missingOf[el]};
  Object? resolve(String prop, Object? value) {
    try {
      return _noting(
        propCtx,
        prop,
        missing,
        (ctx) =>
            evaluateProp(value, ctx, reactive, reactive(el.typeName, prop)),
      );
    } on _EndlessState catch (e) {
      missing[prop] = '$e';
      trail._reportOnce(e, ctx.reportError);
      return null;
    }
  }

  final resolved = trail.visit(
    el,
    () => {
      for (final MapEntry(:key, :value) in el.props.entries)
        key: resolve(key, value),
    },
  );
  if (missing.isNotEmpty) missingOf[resolved] = missing;
  return resolved;
}

/// lang-core `evaluatePropCore`.
Object? evaluateProp(
  Object? value,
  EvaluationContext ctx,
  IsReactiveProp reactive,
  bool isReactive, {
  ElementNode Function(ElementNode el)? recurseElement,
}) {
  final recurse =
      recurseElement ?? (ElementNode el) => evaluateElement(el, ctx, reactive);
  if (value == null ||
      value is String && !isReactive ||
      value is num ||
      value is bool) {
    return value;
  }
  if (value is String) return value;
  if (value is Ast) {
    if (value is StateRefNode && isReactive) {
      return ReactiveAssign(value.name, const StateRefNode(r'$value'));
    }
    Object? resolve() {
      final result = evaluate(value, ctx, reactive);
      if (result is ElementNode) return recurse(result);
      if (result is List) {
        return [
          for (final item in result) item is ElementNode ? recurse(item) : item,
        ];
      }
      if (result is ReactiveAssign && !isReactive) {
        return ctx._readState(result.target);
      }
      return result;
    }

    final trail = ctx.trail;
    return trail == null ? resolve() : trail.visitExpression(value, resolve);
  }
  if (value is List) {
    return [
      for (final v in value)
        evaluateProp(
          v,
          ctx,
          reactive,
          isReactive,
          recurseElement: recurseElement,
        ),
    ];
  }
  if (value is ElementNode) return recurse(value);
  if (value is ActionPlan || value is ReactiveAssign) return value;
  if (value is Map) {
    if (!value.values.any(
      (v) => v != null && v is! String && v is! num && v is! bool,
    )) {
      return value;
    }
    return <String, Object?>{
      for (final MapEntry(:key, value: v) in value.entries)
        '$key': evaluateProp(
          v,
          ctx,
          reactive,
          isReactive,
          recurseElement: recurseElement,
        ),
    };
  }
  return value;
}
