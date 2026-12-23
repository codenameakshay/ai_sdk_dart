import '../lang/js.dart';

/// Where a stopped plan goes on. A host action plan that failed, or that a
/// restore cut off, resumes at its stopped step. A plan is recognised by its
/// syntax, which a user's edit does not change, and not by the params it sent.
///
/// Saved beside the plan's phase and cursor, and gone once the plan finishes.
final class PlanRetry {
  PlanRetry({
    required this.id,
    required this.node,
    required this.calls,
    List<String?>? bases,
    Map<String, Object?>? before,
    this.at = 0,
    this.params,
    this.inputs = const {},
    this.restored = false,
  }) : bases = bases ?? List.filled(calls.length, null),
       before = before ?? {};

  /// Reads saved JSON, or returns null when it is not a retry.
  static PlanRetry? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final calls = json['calls'];
    final bases = json['bases'];
    final at = json['at'];
    if (id is! String || calls is! List || bases is! List || at is! num) {
      return null;
    }
    if (bases.length != calls.length ||
        !(at >= 0 && at < calls.length) ||
        !calls.every((c) => c is String && c.contains(':'))) {
      return null;
    }
    final node = json['node'];
    final params = json['params'];
    final inputs = json['inputs'];
    final before = json['before'];
    return PlanRetry(
      id: id,
      node: node is String ? node : null,
      calls: [for (final c in calls) '$c'],
      bases: [for (final b in bases) b is String ? b : null],
      at: at.toInt(),
      params: params is Map ? _json(params) : null,
      inputs: {
        if (inputs is Map)
          for (final MapEntry(:key, :value) in inputs.entries) '$key': '$value',
      },
      before: before is Map ? _json(before) : null,
      restored: true,
    );
  }

  /// The hash of the plan's syntax.
  final String id;

  /// The control that ran it; null when that does not identify the plan: a
  /// control without an id, or one in an `@Each`, whose id holds its position.
  /// A plan restored from a version without retries gets the first control
  /// that asks for it.
  String? node;

  /// Each step's name and the hash of its syntax: `Pay:<hash>`.
  final List<String> calls;

  /// The idempotency base each handled step was sent with.
  final List<String?> bases;

  /// The step that [params] and [inputs] belong to: the last one started.
  int at;

  /// What the handled step [at] was sent.
  Map<String, Object?>? params;

  /// Whether step [at] reads a host's record. Its [params] and [inputs] are
  /// then never saved: the state travels in the message text, which goes back
  /// to the model.
  bool readsRecord = false;

  /// The hash of each `$variable` that step [at] was computed from.
  Map<String, String> inputs;

  /// The values, before the plan ran, of the `$variables` its own `@Set` and
  /// `@Reset` steps wrote and nobody has changed since.
  final Map<String, Object?> before;

  /// The names in [before] whose value came from a host's record, not saved
  /// either.
  final Set<String> beforeFromRecord = {};

  /// Read from saved state, which a model can write.
  final bool restored;

  /// The name in one of [calls].
  static String nameOf(String call) => call.substring(0, call.lastIndexOf(':'));

  Map<String, Object?> toJson() => {
    'id': id,
    'node': ?node,
    'calls': calls,
    'bases': bases,
    'at': at,
    if (!readsRecord) 'params': ?params,
    if (!readsRecord && inputs.isNotEmpty) 'inputs': inputs,
    if (before.keys.any((name) => !beforeFromRecord.contains(name)))
      'before': _json({
        for (final MapEntry(:key, :value) in before.entries)
          if (!beforeFromRecord.contains(key)) key: value,
      }),
  };
}

Map<String, Object?> _json(Map<Object?, Object?> map) =>
    (Js.normalize(map, json: true)! as Map).cast();
