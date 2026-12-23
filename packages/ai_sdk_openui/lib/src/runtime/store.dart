import '../lang/js.dart';
import 'build_budget.dart';
import 'calculated_defaults.dart';

/// lang-core `createStore`: `$variables` and form fields. Keys still at
/// their declared default are pristine and follow new defaults while the
/// program streams; a key the user changed keeps its value.
final class Store {
  Store({this.calculate});

  /// The value of a key at a declared default that is an expression. Without
  /// it such a key holds the expression itself, as in lang-core.
  final Object? Function(String name, Object? expression)? calculate;

  final Map<String, Object?> _state = {};
  final Set<String> _pristine = {};
  final Set<String> _localWrites = {};

  /// The keys at a default that is an expression.
  final Set<String> _expressions = {};

  /// Grows with every change of the state.
  int get revision => _revision;
  int _revision = 0;
  final List<void Function()> _listeners = [];

  Object? get(String name) => _expressions.contains(name)
      ? calculate!(name, _state[name])
      : _state[name];

  /// The expression that [name] has as its value, or null.
  Object? expressionOf(String name) =>
      _expressions.contains(name) ? _state[name] : null;

  void _track(String name) {
    _revision++;
    if (calculate != null &&
        _pristine.contains(name) &&
        holdsExpression(_state[name])) {
      _expressions.add(name);
    } else {
      _expressions.remove(name);
    }
  }

  bool has(String name) => _state.containsKey(name);

  /// Whether [name] still has [value], its declared default.
  bool isAt(String name, Object? value) => _sameValue(_state[name], value);

  /// How much [name] holds, and how much all the others do.
  ({int own, int others}) sizes(String name) {
    var others = 0;
    for (final MapEntry(:key, :value) in _state.entries) {
      if (key != name) others += sizeOf(value);
    }
    return (own: sizeOf(_state[name]), others: others);
  }

  /// The state as JSON values (whole numbers as ints, see [Js.normalize]).
  Map<String, Object?> get snapshot => Map.unmodifiable(
    Js.normalize({for (final name in _state.keys) name: get(name)}, json: true)!
        as Map,
  );

  void set(
    String name,
    Object? value, {
    bool pristine = false,
    bool local = true,
  }) {
    if (local) _localWrites.add(name);
    if (pristine) {
      _pristine.add(name);
    } else {
      _pristine.remove(name);
    }
    final existing = _state[name];
    if (_state.containsKey(name) && Js.objectIs(existing, value)) return;
    if (value is Map && existing is Map && value.length == existing.length) {
      if (value.keys.every(
        (k) => existing.containsKey(k) && Js.objectIs(value[k], existing[k]),
      )) {
        return;
      }
    }
    _state[name] = value;
    _track(name);
    _notify();
  }

  /// Restores keys not written locally since this store was created.
  void restoreUntouched(Map<String, Object?> state) {
    initialize(
      const {},
      Map.fromEntries(
        state.entries.where((entry) => !_localWrites.contains(entry.key)),
      ),
    );
  }

  /// Applies declared defaults and persisted values; persisted wins.
  void initialize(
    Map<String, Object?> defaults,
    Map<String, Object?> persisted,
  ) {
    var changed = false;
    for (final MapEntry(:key, :value) in persisted.entries) {
      _pristine.remove(key);
      if (!_state.containsKey(key) || !Js.objectIs(_state[key], value)) {
        _state[key] = value;
        changed = true;
      }
      _track(key);
    }
    for (final MapEntry(:key, :value) in defaults.entries) {
      if (!_state.containsKey(key)) {
        _state[key] = value;
        _pristine.add(key);
        _track(key);
        changed = true;
      } else if (_pristine.contains(key) && !_sameValue(_state[key], value)) {
        _state[key] = value;
        _track(key);
        changed = true;
      }
    }
    if (changed) _notify();
  }

  /// Lets restored keys follow their expression in [defaults] again, unless
  /// the user had changed them: then the saved value is not the one that
  /// [wasCalculated] finds for it.
  void followExpressions(
    Map<String, Object?> defaults,
    bool Function(Object? expression, Object? saved) wasCalculated,
  ) {
    final restored = [
      for (final MapEntry(:key, :value) in defaults.entries)
        if (holdsExpression(value) &&
            !_pristine.contains(key) &&
            !_localWrites.contains(key))
          key,
    ];
    if (restored.isEmpty) return;
    void follow(String key) {
      _state[key] = defaults[key];
      _pristine.add(key);
      _track(key);
    }

    void keep(String key, Object? saved) {
      _state[key] = saved;
      _pristine.remove(key);
      _track(key);
    }

    // Versions before 4.0.0 saved the expression. Those keys come first,
    // because the others may read them.
    final (old, values) = (
      restored.where((key) => holdsSavedExpression(_state[key])).toList(),
      restored.where((key) => !holdsSavedExpression(_state[key])).toList(),
    );
    old.forEach(follow);
    final empty = <String>[];
    for (final key in values) {
      final saved = _state[key];
      final calculated = wasCalculated(defaults[key], saved);
      follow(key);
      final now = Js.normalize(get(key), json: true);
      // A circle of defaults has no value, so a saved one is the user's.
      if ((calculated && (now != null || saved == null)) ||
          _sameValue(now, saved)) {
        continue;
      }
      keep(key, saved);
      if (saved == null) empty.add(key);
    }
    // A default that was too large has no value. Whether it still is depends
    // on the others, which all follow by now.
    for (final key in empty) {
      follow(key);
      if (get(key) != null) keep(key, null);
    }
    _notify();
  }

  /// Declared defaults are freshly materialized on every parse, so a list or
  /// object default compares by value here; lang-core's identity check would
  /// see a change on every chunk.
  bool _sameValue(Object? a, Object? b) =>
      Js.objectIs(a, b) ||
      (a is! num &&
          Js.stringify(a, argsOnce: true) == Js.stringify(b, argsOnce: true));

  void Function() listen(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void _notify() {
    for (final l in [..._listeners]) {
      l();
    }
  }

  void dispose() {
    _state.clear();
    _pristine.clear();
    _expressions.clear();
    _localWrites.clear();
    _listeners.clear();
  }
}
