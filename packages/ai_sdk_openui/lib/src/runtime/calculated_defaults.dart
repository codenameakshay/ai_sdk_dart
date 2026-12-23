import '../lang/ast.dart';
import '../lang/js.dart';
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

typedef _Known = ({
  Object? expression,
  Object? value,
  Map<String, Object?> state,
  Map<String, Object?> refs,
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

  final Map<String, _Known> _known = {};
  final Set<String> _current = {};
  Object? _revision;
  bool _settling = false;

  /// The value of variable [name], whose default is [expression].
  Object? valueOf(String name, Object? expression) {
    final revision = this.revision();
    if (revision != _revision) {
      _revision = revision;
      _current.clear();
    }
    final known = _known[name];
    final same = known != null && identical(known.expression, expression);
    if (same && _current.contains(name)) return known.value;
    _settleReads(name, expression);
    // `$a = $b` with `$b = $a` has no value.
    if (_readsItself(name, expression)) return null;
    if (same && _isCurrent(known)) {
      _current.add(name);
      return known.value;
    }
    final base = context();
    final state = <String, Object?>{}, refs = <String, Object?>{};
    final value = _within(
      expression,
      base.copyWith(
        getState: (name) => state[name] = base.getState(name),
        resolveRef: (name) => refs[name] = base.resolveRef(name),
      ),
    );
    _known[name] = (
      expression: expression,
      value: value,
      state: state,
      refs: refs,
    );
    _current.add(name);
    return value;
  }

  /// The value of [expression] when its variables have the values of [read].
  Object? valueWith(Object? expression, Object? Function(String name) read) =>
      _within(expression, context().copyWith(getState: read));

  bool _isCurrent(_Known known) {
    final now = context();
    return known.state.entries.every(
          (read) => Js.objectIs(now.getState(read.key), read.value),
        ) &&
        known.refs.entries.every(
          (read) => Js.objectIs(now.resolveRef(read.key), read.value),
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

  Object? _within(Object? expression, EvaluationContext context) {
    try {
      return _calculate(expression, context);
    } on NodeLimitExceeded {
      return null;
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
