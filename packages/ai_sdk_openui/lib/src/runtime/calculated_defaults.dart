import 'dart:math';

import '../lang/ast.dart';
import '../lang/js.dart';
import 'build_budget.dart';
import 'evaluator.dart';

/// Whether [value], a declared default, holds an expression to calculate:
/// `$total = $rent + $food`, or a list or object with one inside.
bool holdsExpression(Object? value) => switch (value) {
  Ast() => true,
  List() => value.any(holdsExpression),
  Map() => value.values.any(holdsExpression),
  _ => false,
};

/// Whether [value] is such a default as versions before 4.0.0 saved it.
bool holdsSavedExpression(Object? value) => switch (value) {
  Map() => isAstJson(value) || value.values.any(holdsSavedExpression),
  List() => value.any(holdsSavedExpression),
  _ => false,
};

/// The syntax nodes in [value], a declared default.
Iterable<Ast> expressionsIn(Object? value) sync* {
  switch (value) {
    case Ast():
      yield value;
    case List():
      for (final item in value) {
        yield* expressionsIn(item);
      }
    case Map():
      for (final item in value.values) {
        yield* expressionsIn(item);
      }
  }
}

final class _TooLarge implements Exception {
  const _TooLarge([
    this.problem =
        'defaults that read each other add more than '
        '${CalculatedDefaults.maxAdded} items',
  ]) : isKnown = false;
  _TooLarge.of(BuildBudget budget)
    : problem = budget.problem!,
      isKnown = budget.isKnown;
  final String problem;

  /// Whether the problem is that of another default or statement it reads.
  final bool isKnown;
}

typedef _Known = ({
  Object? expression,
  Object? value,
  Map<String, Object?> state,
  Map<String, Object?> refs,
  int size,
  String? problem,
  bool isKnown,
});

/// The values of `$variables` whose declared default is an expression.
///
/// lang-core stores the expression itself, so its page shows
/// `[object Object]`. Models write such defaults although their instructions
/// forbid it, so here the variable has the calculated value. It follows the
/// variables and queries that it reads. It is calculated again only when one
/// of them changes, so `@Random` stays the same.
final class CalculatedDefaults {
  CalculatedDefaults({
    required this.context,
    required this.expressionOf,
    required this.revision,
  });

  /// A fresh context for one calculation.
  final EvaluationContext Function() context;

  /// The expression that a variable has as its value now, else null.
  final Object? Function(String name) expressionOf;

  /// Changes with every change of the state or of a query.
  final Object Function() revision;

  /// The most that the defaults of one answer add by reading each other: items
  /// of lists, fields of objects, and text at four characters each. What they
  /// start from does not count: the variables, the Queries and the defaults
  /// that read no other default, all together.
  static const maxAdded = 100000;

  /// What each default may add when the others have used up [maxAdded], so that
  /// a small one still has its value.
  static const _minAdded = 100;

  final Map<String, _Known> _known = {};
  final Set<String> _current = {};

  /// What the defaults in [_current] added.
  int _added = 0;

  /// The names of the values that the defaults in [_current] start from, and
  /// the size of those values together.
  final Set<String> _start = {};
  int _startSize = 0;

  /// What is left of the [BuildBudget] of all the defaults that read no other
  /// one, until the next change.
  int _left = BuildBudget.page;

  /// The sizes of the lists and records that later ones can hold.
  final Expando<int> _sizes = Expando();
  Object? _revision;
  bool _settling = false;

  /// The value of variable [name], whose default is [expression].
  Object? valueOf(String name, Object? expression) {
    final revision = this.revision();
    if (revision != _revision) {
      _revision = revision;
      _current.clear();
      _added = 0;
      _start.clear();
      _startSize = 0;
      _left = BuildBudget.page;
    }
    final known = _known[name];
    final same = known != null && identical(known.expression, expression);
    if (same && _current.contains(name)) return known.value;
    _settleReads(name, expression);
    // `$a = $b` with `$b = $a` has no value.
    if (_readsItself(name, expression)) return null;
    final base = context();
    final readsDefault = _readsDefault(expression, base);
    final room = max(maxAdded - _added, _minAdded);
    final most = _startSize + room;
    if (same &&
        known.problem == null &&
        (!readsDefault || known.size <= most) &&
        _isCurrent(known)) {
      return _use(name, known, readsDefault: readsDefault);
    }
    final state = <String, Object?>{}, refs = <String, Object?>{};
    final reading = base.copyWith(
      getState: (name) => state[name] = base.getState(name),
      resolveRef: (name) => refs[name] = base.resolveRef(name),
    );
    Object? value;
    String? problem;
    var isKnown = false;
    try {
      value = readsDefault
          ? _bounded(expression, reading, most)
          : _within(expression, reading);
    } on _TooLarge catch (e) {
      isKnown = e.isKnown;
      problem = isKnown
          ? e.problem
          : 'The default of $name is too large: ${e.problem}';
    }
    _keepSize(value);
    final now = (
      expression: expression,
      value: value,
      state: state,
      refs: refs,
      // One that is too large leaves no room for others.
      size: problem == null ? _sizeOf(value) : most,
      problem: problem,
      isKnown: isKnown,
    );
    _known[name] = now;
    return _use(name, now, readsDefault: readsDefault);
  }

  Object? _use(String name, _Known known, {required bool readsDefault}) {
    if (readsDefault) {
      _added += max(0, known.size - _startSize);
    } else {
      _startsFrom(name, known.value);
    }
    _current.add(name);
    return known.value;
  }

  /// A variable that has no value because its default is too large, and why.
  /// Those that read it have none either.
  (String, String)? get tooLarge {
    for (final name in _known.keys) {
      final problem = problemOf(name);
      if (problem != null && !_known[name]!.isKnown) return (name, problem);
    }
    return null;
  }

  /// Why variable [name] has no value, when a limit is the reason. A value
  /// that something else sets has no problem.
  String? problemOf(String name) =>
      expressionOf(name) == null ? null : _known[name]?.problem;

  /// The value of [expression] when its variables have the values of [read],
  /// which come from [state].
  Object? valueWith(
    Object? expression,
    Object? Function(String name) read, [
    Map<String, Object?> state = const {},
  ]) {
    _keepSize(state);
    try {
      return _bounded(
        expression,
        context().copyWith(getState: read),
        max(_startSize, _sizeOf(state)) + maxAdded,
      );
    } on _TooLarge {
      return null;
    }
  }

  bool _isCurrent(_Known known) {
    final now = context();
    return known.state.entries.every(
          (read) =>
              Js.objectIs(now.getState(read.key), read.value) &&
              now.problemOf?.call(read.key) == null,
        ) &&
        known.refs.entries.every(
          (read) =>
              Js.objectIs(now.resolveRef(read.key), read.value) &&
              now.problemOf?.call(read.key) == null,
        );
  }

  /// Calculates what [expression] reads, the furthest first: a long chain of
  /// defaults must not become a deep recursion.
  void _settleReads(String name, Object? expression) {
    if (_settling) return;
    _settling = true;
    try {
      final seen = {name};
      final open = [(name, expression, false)];
      while (open.isNotEmpty) {
        final (next, value, readsAreDone) = open.removeLast();
        if (readsAreDone) {
          valueOf(next, value);
          continue;
        }
        if (next != name) open.add((next, value, true));
        for (final node in expressionsIn(value)) {
          walkAst(node, (n) {
            if (n is! StateRefNode || !seen.add(n.name)) return;
            final read = expressionOf(n.name);
            if (read != null && !_current.contains(n.name)) {
              open.add((n.name, read, false));
            }
          });
        }
      }
    } finally {
      _settling = false;
    }
  }

  /// A default in [_current] is not in a circle, so the search ends there.
  bool _readsItself(String name, Object? expression) {
    final seen = <String>{};
    final open = [expression];
    while (open.isNotEmpty) {
      for (final node in expressionsIn(open.removeLast())) {
        walkAst(node, (n) {
          if (n is! StateRefNode || !seen.add(n.name)) return;
          if (!_current.contains(n.name)) {
            open.add(expressionOf(n.name));
          }
        });
      }
    }
    return seen.contains(name);
  }

  /// Whether [expression] reads another default. What else it reads is noted
  /// as something that the defaults start from.
  bool _readsDefault(Object? expression, EvaluationContext context) {
    var found = false;
    for (final node in expressionsIn(expression)) {
      walkAst(node, (n) {
        switch (n) {
          case StateRefNode(:final name):
            if (expressionOf(name) != null) {
              found = true;
            } else {
              _startsFrom(name, context.getState(name));
            }
          case RuntimeRefNode(:final name):
            _startsFrom(name, context.resolveRef(name));
          default:
        }
      });
    }
    return found;
  }

  void _startsFrom(String name, Object? value) {
    if (!_start.add(name)) return;
    _keepSize(value);
    _startSize += _sizeOf(value);
  }

  void _keepSize(Object? value) {
    if (value is List || value is Map) _sizes[value!] ??= _sizeOf(value);
  }

  /// How much [value] holds. Throws [_TooLarge] when that is over [most].
  int _sizeOf(Object? value, [int? most]) {
    var size = 0;
    void count(Object? value) {
      final known = value is List || value is Map ? _sizes[value!] : null;
      size += known ?? (value is String ? textSize(value.length) : 1);
      if (most != null && size > most) throw const _TooLarge();
      if (known != null) return;
      switch (value) {
        case List():
          value.forEach(count);
        case Map():
          for (final MapEntry(:key, :value) in value.entries) {
            size += textSize('$key'.length);
            count(value);
          }
        case ElementNode(:final props):
          count(props);
      }
    }

    count(value);
    return size;
  }

  /// The value of [expression], which may hold [most]. Throws [_TooLarge]
  /// while it builds more.
  Object? _bounded(Object? expression, EvaluationContext context, int most) {
    final nodes = context.nodes;
    final own = nodes == null || most < nodes.max;
    // It also counts what a default builds on the way to its value.
    final budget = BuildBudget(most * 50);
    try {
      final value = _calculate(
        expression,
        context.copyWith(nodes: own ? NodeBudget(most) : nodes, budget: budget),
      );
      if (budget.problem != null) throw _TooLarge.of(budget);
      _sizeOf(value, most);
      return value;
    } on NodeLimitExceeded {
      throw own ? const _TooLarge() : _overNodes(nodes.max);
    }
  }

  static _TooLarge _overNodes(int max) =>
      _TooLarge('it builds more than $max components');

  Object? _within(Object? expression, EvaluationContext context) {
    final budget = BuildBudget(_left);
    try {
      final value = _calculate(expression, context.copyWith(budget: budget));
      if (budget.problem != null) throw _TooLarge.of(budget);
      return value;
    } on NodeLimitExceeded catch (e) {
      throw _overNodes(e.max);
    } finally {
      _left = budget.left;
    }
  }

  Object? _calculate(Object? value, EvaluationContext context) =>
      switch (value) {
        final Ast node => evaluate(node, context),
        List() => [for (final item in value) _calculate(item, context)],
        Map() => Js.object([
          for (final MapEntry(:key, :value) in value.entries)
            MapEntry('$key', _calculate(value, context)),
        ]),
        _ => value,
      };
}
