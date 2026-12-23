import 'dart:math' show min;

import '../lang/ast.dart';

/// The longest text that `+` or a function builds.
const maxTextLength = 1000000;

/// Thrown by a function whose text would be longer than [maxTextLength].
final class TextTooLong implements Exception {
  const TextTooLong();

  @override
  String toString() => 'more than $maxTextLength characters';
}

/// Counts what one evaluation builds: items of lists, and text at four
/// characters each. A short program can build thousands of long texts, or
/// run loops inside loops, that each stay below their own limit.
final class BuildBudget {
  BuildBudget([int left = page]) : this._(left, _Pool(), {}, null, false);
  BuildBudget._(
    this._left,
    this._pool,
    this._reached,
    this._whole, [
    this._isPart = true,
  ]);

  /// The budget of a page. A table of 10,000 rows with 12 texts each needs a
  /// quarter of it.
  static const page = 60000000;

  int get left => _left;
  int _left;

  /// What all the [part]s of this budget share.
  final _Pool _pool;

  final bool _isPart;

  /// What a part was made from, when it counts there and not in the [_pool].
  final BuildBudget? _whole;

  /// The limits that values of this evaluation have reached, each with the
  /// message of its first value.
  final Map<String, String> _reached;

  /// What this evaluation could not build; null when it built everything.
  String? get problem => _problem;
  String? _problem;

  /// Why the last value is missing: the reason of the value that was just
  /// evaluated, when [misses] has grown.
  String? get lastProblem => _lastProblem;
  String? _lastProblem;

  /// How many values it could not build.
  int get misses => _misses;
  int _misses = 0;

  bool get isUsedUp => _left < 0;

  /// A budget for one value, so that small ones are complete also when this one
  /// is used up. All parts share a second budget: with it, a page costs at most
  /// twice as much. With [quiet], what a part reaches is not reported.
  BuildBudget part({bool quiet = false}) => BuildBudget._(
    // The last two thirds are only for small values.
    _pool.left > 2 * page ~/ 3
        ? _pool.left - 2 * page ~/ 3
        : min(_pool.left, 2000),
    _pool,
    quiet ? {} : _reached,
    null,
  );

  /// A quiet [part] for an action. While less than half of the page is used,
  /// it counts there: a table of actions can need as much as one of texts.
  BuildBudget forAction() =>
      (_left > page ~/ 2
            ? BuildBudget._(_left - page ~/ 2, _pool, {}, this)
            : part(quiet: true))
        .._isAction = true;

  /// Whether this is one [forAction]: the steps in it need no other.
  bool get isAction => _isAction;
  bool _isAction = false;

  /// Whether [size] more is within the budget.
  bool spend(int size) {
    if (_whole case final whole?) {
      whole._left -= size;
    } else if (_isPart) {
      _pool.left -= size;
    }
    return (_left -= size) >= 0;
  }

  /// Notes that a value is missing because of [problem], which is reported
  /// where it was found.
  void miss(String problem) {
    _misses++;
    _isKnown = _isKnown || _problem == null;
    _problem ??= problem;
    _lastProblem = problem;
  }

  /// Whether [problem] is reported where it was found, not here.
  bool get isKnown => _isKnown;
  bool _isKnown = false;

  /// Notes that a value is missing, and why. True for the first one that
  /// reaches the limit [key], so that a list reports it once and not for each
  /// row. The budget itself, '', is mostly used up by what has an error.
  bool reach(String key, String message) {
    _misses++;
    final isFirst = !_reached.containsKey(key);
    final hadOther = _reached.isNotEmpty;
    _lastProblem = _reached[key] ??= message;
    _problem ??= _lastProblem;
    return isFirst && !(key.isEmpty && hadOther);
  }
}

final class _Pool {
  int left = BuildBudget.page;
}

/// What a text of [length] counts as next to the items of a list.
int textSize(int length) => 1 + length ~/ 4;

int _units(String text) => textSize(text.length);

/// How much [value] holds: 1 for each item and field, also in the lists,
/// records and components in it, and [text] for each text and name of a
/// field. Stops soon after [most]. Without [records], a record or a component
/// counts 1, whatever it holds.
int sizeOf(
  Object? value, {
  int most = 1 << 30,
  int Function(String text) text = _units,
  bool records = true,
}) {
  var size = 0;
  void count(Object? value) {
    if (size > most) return;
    size += value is String ? text(value) : 1;
    switch (value) {
      case List():
        for (final item in value) {
          if (size > most) return;
          count(item);
        }
      case Map() when records:
        for (final MapEntry(:key, :value) in value.entries) {
          if (size > most) return;
          size += text('$key');
          count(value);
        }
      case ElementNode(:final props) when records:
        count(props);
    }
  }

  count(value);
  return size;
}

/// Whether [value] is over [maxTextLength] as text. With [records] false, as
/// the text that `+` makes of it: there a record is "[object Object]".
bool isTooLong(Object? value, {bool records = true}) =>
    value is! String &&
    sizeOf(
          value,
          most: maxTextLength,
          text: (text) => text.length,
          records: records,
        ) >
        maxTextLength;
