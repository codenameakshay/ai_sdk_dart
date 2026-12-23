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

  /// The value of variable [name], whose default is [expression].
  Object? valueOf(String name, Object? expression) {
    final revision = this.revision();
    if (revision != _revision) {
      _revision = revision;
      _current.clear();
    }
    final known = _known[name];
    if (known != null && identical(known.expression, expression)) {
      if (_current.contains(name) || _isCurrent(known)) {
        _current.add(name);
        return known.value;
      }
    }
    // `$a = $b` with `$b = $a` has no value.
    if (_readsItself(name, expression)) return null;
    final base = context();
    final state = <String, Object?>{}, refs = <String, Object?>{};
    Object? value;
    try {
      value = _calculate(
        expression,
        base.copyWith(
          getState: (name) => state[name] = base.getState(name),
          resolveRef: (name) => refs[name] = base.resolveRef(name),
        ),
      );
    } on NodeLimitExceeded {
      value = null;
    }
    _known[name] = (
      expression: expression,
      value: value,
      state: state,
      refs: refs,
    );
    _current.add(name);
    return value;
  }

  bool _isCurrent(_Known known) {
    final now = context();
    return known.state.entries.every(
          (read) => Js.objectIs(now.getState(read.key), read.value),
        ) &&
        known.refs.entries.every(
          (read) => Js.objectIs(now.resolveRef(read.key), read.value),
        );
  }

  bool _readsItself(String name, Object? expression) {
    final seen = <String>{};
    final open = [expression];
    while (open.isNotEmpty) {
      switch (open.removeLast()) {
        case final Ast node:
          walkAst(node, (n) {
            if (n is StateRefNode && seen.add(n.name)) {
              open.add(expressionOf(n.name));
            }
          });
        case final List<Object?> list:
          open.addAll(list);
        case final Map<Object?, Object?> map:
          open.addAll(map.values);
      }
    }
    return seen.contains(name);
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
