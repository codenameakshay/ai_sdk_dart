import 'dart:convert';
import 'dart:math' as math;

import '../runtime/builtins.dart';
import '../runtime/evaluator.dart' show actionSteps;
import '../spec/schema.dart' show boundKeyword;
import 'ast.dart';
import 'js.dart';
import 'lexer.dart';
import 'statements.dart';
import 'validation.dart';

enum CallKind { function, action }

final class CallDef {
  const CallDef(
    this.kind,
    this.params, {
    this.builtin = false,
    this.lazy = false,
  });
  final CallKind kind;
  final List<ParamDef> params;
  final bool builtin;
  final bool lazy;
}

/// Built-in functions, steps and `Action`: the base of every call registry.
final Map<String, CallDef> builtinCalls = {
  for (final f in builtinFunctionSpecs)
    f.name: CallDef(
      CallKind.function,
      _paramNames(f.params.keys),
      builtin: true,
      lazy: lazyCalls.contains(f.name),
    ),
  for (final s in builtinStepSpecs)
    s.name: CallDef(
      CallKind.action,
      _paramNames(s.params.keys),
      builtin: true,
      lazy: lazyCalls.contains(s.name),
    ),
  'Action': const CallDef(
    CallKind.action,
    [ParamDef(name: 'steps', required: true, schema: null)],
    builtin: true,
    lazy: true,
  ),
};

List<ParamDef> _paramNames(Iterable<String> names) => [
  for (final n in names) ParamDef(name: n, required: false, schema: null),
];

const reservedCalls = {'Query', 'Mutation'};

/// The library schema compiled for parsing: component params by name, and
/// the call registry (built-ins plus library functions and actions).
final class CompiledSchema {
  CompiledSchema(this.components, this.calls, {this.isReactive});
  final Map<String, List<ParamDef>> components;
  final Map<String, CallDef> calls;

  /// Whether a component writes back into a prop, as an `Input` does. Null when
  /// it is not known: a JSON Schema does not say it.
  final bool Function(String component, String prop)? isReactive;

  /// lang-core `compileSchema`, from a library JSON Schema document.
  factory CompiledSchema.fromJsonSchema(
    JsonSchema schema, {
    bool Function(String component, String prop)? isReactive,
  }) {
    final defsJson = (schema[r'$defs'] as Map?)?.cast<String, Object?>() ?? {};
    final componentNames = (schema['properties'] as Map?)?.keys
        .cast<String>()
        .toSet();
    final actionsJson =
        (schema['actions'] as Map?)?.cast<String, Object?>() ?? {};
    final inline = <String, Object?>{};
    for (final name in [
      'ActionExpression',
      'OpenUrl',
      'ToAssistant',
      'Set',
      'Reset',
      ...actionsJson.keys,
    ]) {
      final body = defsJson[name];
      if (body != null && !(componentNames?.contains(name) ?? false)) {
        inline['#/\$defs/$name'] = body;
      }
    }
    // A slot also lists the step of an action that the library does not have.
    for (final MapEntry(:key, :value) in defsJson.entries) {
      if (componentNames != null &&
          !componentNames.contains(key) &&
          slotSteps(value) != null) {
        inline['#/\$defs/$key'] = value;
      }
    }
    final components = <String, List<ParamDef>>{};
    for (final MapEntry(:key, :value) in defsJson.entries) {
      final skip = componentNames != null
          ? !componentNames.contains(key)
          : inline.containsKey('#/\$defs/$key');
      if (skip) continue;
      components[key] = _compileParams(value as Map, inline);
    }
    final calls = {...builtinCalls};
    final fns = (schema['functions'] as Map?)?.cast<String, Object?>() ?? {};
    for (final MapEntry(:key, :value) in fns.entries) {
      calls[key] = CallDef(
        CallKind.function,
        _compileParams((value as Map)['params'] as Map, inline),
      );
    }
    for (final MapEntry(:key, :value) in actionsJson.entries) {
      calls[key] = CallDef(
        CallKind.action,
        _compileParams((value as Map)['params'] as Map, inline),
      );
    }
    return CompiledSchema(components, calls, isReactive: isReactive);
  }
}

Object? _inlineRefs(Object? node, Map<String, Object?> defs) {
  if (node is Map) {
    final ref = node[r'$ref'];
    if (ref is String) {
      if (!defs.containsKey(ref)) return node;
      final resolved = _inlineRefs(defs[ref], defs);
      if (node[boundKeyword] == true && resolved is Map) {
        return {...resolved, boundKeyword: true};
      }
      return resolved;
    }
    return {
      for (final MapEntry(:key, :value) in node.entries)
        key: _inlineRefs(value, defs),
    };
  }
  if (node is List) return [for (final v in node) _inlineRefs(v, defs)];
  return node;
}

List<ParamDef> _compileParams(Map def, Map<String, Object?> defs) {
  final properties = (def['properties'] as Map?) ?? const {};
  final required = (def['required'] as List?) ?? const [];
  return [
    for (final MapEntry(:key, :value) in properties.entries)
      ParamDef(
        name: key as String,
        required: required.contains(key),
        defaultValue: schemaDefault(value),
        schema: defs.isEmpty ? value : _inlineRefs(value, defs),
      ),
  ];
}

sealed class Statement {
  const Statement(this.id, {this.hasPower = false});
  final String id;

  /// Whether it has `**`, which is no operator: `2 ** 3` is `2 * null`.
  final bool hasPower;
}

final class ValueStatement extends Statement {
  const ValueStatement(super.id, this.expr, {super.hasPower});
  final Ast expr;
}

final class StateStatement extends Statement {
  const StateStatement(super.id, this.init, {super.hasPower});
  final Ast init;
}

final class QueryStatement extends Statement {
  const QueryStatement(super.id, this.expr, this.deps, {super.hasPower});
  final CompNode expr;
  final List<String>? deps;
}

final class MutationStatement extends Statement {
  const MutationStatement(super.id, this.expr, {super.hasPower});
  final CompNode expr;
}

final class QueryStatementInfo implements JsFields {
  const QueryStatementInfo({
    required this.statementId,
    this.toolAst,
    this.argsAst,
    this.defaultsAst,
    this.refreshAst,
    this.deps,
    this.complete = true,
  });
  final String statementId;
  final Ast? toolAst;
  final Ast? argsAst;
  final Ast? defaultsAst;
  final Ast? refreshAst;
  final List<String>? deps;
  final bool complete;

  @override
  Map<String, Object?> get jsFields => {
    'statementId': statementId,
    'toolAST': toolAst,
    'argsAST': argsAst,
    'defaultsAST': defaultsAst,
    'refreshAST': refreshAst,
    'deps': ?deps,
    'complete': complete,
  };
}

final class MutationStatementInfo implements JsFields {
  const MutationStatementInfo({
    required this.statementId,
    this.toolAst,
    this.argsAst,
  });
  final String statementId;
  final Ast? toolAst;
  final Ast? argsAst;

  @override
  Map<String, Object?> get jsFields => {
    'statementId': statementId,
    'toolAST': toolAst,
    'argsAST': argsAst,
  };
}

/// A problem that only this package reports, with the code it has in a
/// `ValidationReport`.
typedef ParseIssue = ({String code, String message, String statementId});

final class ParseMeta {
  const ParseMeta({
    required this.incomplete,
    required this.unresolved,
    required this.orphaned,
    required this.statementCount,
    required this.errors,
    this.leftOut = const [],
    this.warnings = const [],
    this.leftOutNames = const {},
  });
  final bool incomplete;
  final List<String> unresolved;
  final List<String> orphaned;
  final int statementCount;
  final List<ValidationError> errors;

  /// The statements that the parser left out because the program gets too large
  /// or too deep with them: at most one for each limit, and each one that is
  /// too deep itself. They are errors, and [ParseResult.toJson] lists them with
  /// [errors].
  final List<ParseIssue> leftOut;

  /// What lang-core does not report: mistakes that leave a value empty or 0.
  /// Not in [ParseResult.toJson]. Empty until the program is complete.
  final List<ParseIssue> warnings;

  /// Every name that has no value because of [leftOut], with the reason: all
  /// statements that are left out, and each `$variable` whose default uses one.
  final Map<String, String> leftOutNames;
}

final class ParseResult {
  const ParseResult({
    required this.root,
    required this.meta,
    this.rootExpression,
    this.stateDeclarations = const {},
    this.queryStatements = const [],
    this.mutationStatements = const [],
  });
  final ElementNode? root;
  final Ast? rootExpression;
  final ParseMeta meta;
  final Map<String, Object?> stateDeclarations;
  final List<QueryStatementInfo> queryStatements;
  final List<MutationStatementInfo> mutationStatements;

  /// lang-core's `ParseResult` as JSON, as `JSON.stringify` writes it.
  /// Its size doubles with each call inside a call, also with a
  /// `ValidationPolicy`: don't call it for a program that you don't trust.
  Map<String, Object?> toJson() =>
      jsonDecode(
            Js.stringify({
              'root': root,
              'rootExpression': ?rootExpression,
              'meta': {
                'incomplete': meta.incomplete,
                'unresolved': meta.unresolved,
                'orphaned': meta.orphaned,
                'statementCount': meta.statementCount,
                'errors': [
                  for (final issue in meta.leftOut)
                    {
                      'code': issue.code,
                      'component': '',
                      'path': '',
                      'message': issue.message,
                      'statementId': issue.statementId,
                    },
                  ...meta.errors,
                ],
              },
              'stateDeclarations': stateDeclarations,
              'queryStatements': queryStatements,
              'mutationStatements': mutationStatements,
            }),
          )
          as Map<String, Object?>;

  static ParseResult empty({bool incomplete = true}) => ParseResult(
    root: null,
    meta: ParseMeta(
      incomplete: incomplete,
      unresolved: const [],
      orphaned: const [],
      statementCount: 0,
      errors: const [],
    ),
  );
}

List<String> _stateRefs(Ast? node) {
  if (node == null) return const [];
  final refs = <String>{};
  walkAst(node, (n) {
    if (n is StateRefNode) refs.add(n.name);
  });
  return refs.toList();
}

Statement classify(RawStatement raw, Ast expr) {
  final tokens = raw.tokens;
  final hasPower = tokens.indexed.any(
    (t) =>
        t.$2.t == T.star &&
        t.$1 + 1 < tokens.length &&
        tokens[t.$1 + 1].t == T.star,
  );
  if (expr is CompNode && expr.name == 'Query') {
    final deps = _stateRefs(expr.args.length > 1 ? expr.args[1] : null);
    return QueryStatement(
      raw.id,
      expr,
      deps.isEmpty ? null : deps,
      hasPower: hasPower,
    );
  }
  if (expr is CompNode && expr.name == 'Mutation') {
    return MutationStatement(raw.id, expr, hasPower: hasPower);
  }
  if (raw.idTokenType == T.stateVar) {
    return StateStatement(raw.id, expr, hasPower: hasPower);
  }
  return ValueStatement(raw.id, expr, hasPower: hasPower);
}

/// What one statement holds: its nodes, with one more for each
/// [_textPerNode] characters of text, its components, how deep it nests, and
/// every name it uses.
typedef _Outline = ({int nodes, int components, int depth, List<String> refs});

final _outlines = Expando<_Outline>();

_Outline _outlineOf(Ast ast, CompiledSchema schema) => _outlines[ast] ??= () {
  var nodes = 0, text = 0, components = 0, deepest = 0;
  final refs = <String>[];
  void visit(Ast node, int depth, Set<String> loopVars) {
    nodes++;
    if (depth > deepest) deepest = depth;
    switch (node) {
      case StrNode(:final value):
        text += value.length;
      case RefNode(:final name):
        // A loop variable is no use of the statement with its name.
        if (!loopVars.contains(name)) refs.add(name);
      case CompNode(:final name, :final isAtCall):
        if (!isAtCall && schema.components.containsKey(name)) components++;
        final loopVar = _loopVarOf(node, schema);
        if (loopVar != null) loopVars = {...loopVars, loopVar};
      default:
    }
    for (final child in childAsts(node)) {
      visit(child, depth + 1, loopVars);
    }
  }

  visit(ast, 1, const {});
  return (
    nodes: nodes + text ~/ _textPerNode,
    components: components,
    depth: deepest,
    refs: refs,
  );
}();

/// The most nodes that the second and later uses of statements add to a
/// program. 30 lines that each use the next one twice would add a billion. A
/// stream that still runs pays for them again at each delta, so it gets less.
const _maxRepeatedNodes = 100000;
const _maxRepeatedNodesInStream = 25000;
const _textPerNode = 16;

final class _Ctx extends ValidationContext {
  _Ctx({
    required this.syms,
    required this.schema,
    required super.partial,
    required this.unreached,
    required this.boundNames,
    required this.boundSchemas,
    this.maxComponents,
    this.maxRepeatedNodes = _maxRepeatedNodes,
  }) : super(componentNames: schema.components.keys.toSet());
  final Map<String, Ast> syms;
  final CompiledSchema schema;
  final List<String> unresolved = [];
  final Set<String> visited = {};
  final Set<String> unreached;
  final Set<String> boundNames;
  final Set<String> boundLoopVars = {};

  /// JSON Schemas of bound records by `$name`; a record without one is unchecked.
  final Map<String, Object?> boundSchemas;

  /// The item schema of each bound loop variable, when its source has one.
  final Map<String, Object?> boundLoopSchemas = {};
  int syntheticValueDepth = 0;

  /// The most components that repeated uses may add, for a policy that
  /// allows fewer than fit into [maxRepeatedNodes].
  final int? maxComponents;
  final int maxRepeatedNodes;
  final Map<String, ({int nodes, int components})> _weights = {};
  final Set<String> _used = {};
  final List<ParseIssue> leftOut = [];
  final Set<String> _limitsReached = {};
  int _repeatedNodes = 0;
  int _repeatedComponents = 0;
  bool _repeating = false;
  int _depth = 0;

  /// Every name that is left out, and how often one was used so far.
  final Map<String, String> leftOutNames = {};
  int leftOutUses = 0;
  String lastLeftOut = '';

  /// Leaves out [name]. It is an error of its own only with [report]: a model
  /// needs to read each limit once.
  void leaveOut(String name, String reason, {bool report = true}) {
    if (leftOutNames.containsKey(name)) return;
    final message = 'Statement "$name" is left out: $reason';
    leftOutNames[name] = message;
    if (!report) return;
    leftOut.add((code: 'too-many-nodes', message: message, statementId: name));
  }

  /// Notes a use of [name], when it is left out.
  void noteUse(String name) {
    if (leftOutNames[name] case final message?) {
      leftOutUses++;
      lastLeftOut = message;
    }
  }

  bool isLeftOut(String name) => leftOutNames.containsKey(name);

  /// Starts at [ast], a statement that the parser builds without a use of its
  /// name: the page, a `$variable`, a Query or a Mutation. What it uses nests
  /// below it.
  void startAt(Ast ast) => _depth = _outlineOf(ast, schema).depth;

  /// What the program itself has, without any use of a name.
  late final _own = syms.values.fold((nodes: 0, components: 0), (sum, ast) {
    final outline = _outlineOf(ast, schema);
    return (
      nodes: sum.nodes + outline.nodes,
      components: sum.components + outline.components,
    );
  });

  /// What a use of [name] builds. A name that contains itself counts less than
  /// that, so [use] counts too.
  ({int nodes, int components}) _weightOf(String name) {
    final known = _weights[name];
    if (known != null) return known;
    final open = <String>{};
    final stack = [name];
    while (stack.isNotEmpty) {
      final at = stack.last;
      if (_weights.containsKey(at)) {
        stack.removeLast();
        continue;
      }
      final target = syms[at];
      if (target == null || _isRuntimeSource(target)) {
        _weights[at] = (nodes: 0, components: 0);
        continue;
      }
      final outline = _outlineOf(target, schema);
      if (outline.refs.isNotEmpty && open.add(at)) {
        stack.addAll(
          outline.refs.where(
            (ref) => !_weights.containsKey(ref) && !open.contains(ref),
          ),
        );
        continue;
      }
      var (:nodes, :components, depth: _, :refs) = outline;
      for (final ref in refs) {
        final weight = _weights[ref];
        if (weight == null) continue;
        nodes += weight.nodes;
        components += weight.components;
      }
      _weights[at] = (
        nodes: math.min(nodes, 1 << 30),
        components: math.min(components, 1 << 30),
      );
    }
    return _weights[name]!;
  }

  /// Runs [build] for a use of the statement [name], or leaves the statement
  /// out when the program gets too large or too deep with it. It decides that
  /// before it builds anything, as a stream parses again for each delta. For
  /// the same reason it does little for a statement that uses no other, and
  /// reads [_own] only for a weight over the limit.
  T? use<T>(String name, Ast target, T Function() build) {
    final outline = _outlineOf(target, schema);
    final again = !_used.add(name) || _repeating;
    final (:nodes, :components) = outline.refs.isEmpty
        ? (nodes: outline.nodes, components: outline.components)
        : _weightOf(name);
    final max = maxComponents;
    final reason = _depth + outline.depth > maxNesting
        ? 'the statements that use each other nest more than $maxNesting deep'
        : max != null &&
              (again
                  ? _repeatedComponents + components > max
                  : components > max && components - _own.components > max)
        ? tooManyComponents(max)
        : (again
              ? _repeatedNodes + nodes > maxRepeatedNodes
              : nodes > maxRepeatedNodes &&
                    nodes - _own.nodes > maxRepeatedNodes)
        ? 'statements that are used again add more than $maxRepeatedNodes nodes'
        : null;
    if (reason != null) {
      // One that is left out already has its error, for another limit maybe:
      // the next statement over this one still needs to say so.
      leaveOut(
        name,
        reason,
        report: !leftOutNames.containsKey(name) && _limitsReached.add(reason),
      );
      return null;
    }
    final wasRepeating = _repeating;
    _repeating = again;
    if (again) {
      _repeatedNodes += outline.nodes;
      _repeatedComponents += outline.components;
    }
    _depth += outline.depth;
    try {
      return build();
    } finally {
      _depth -= outline.depth;
      _repeating = wasRepeating;
    }
  }
}

/// Why the parser leaves out a statement that goes over `maxNodes`.
String tooManyComponents(int max) =>
    'statements that are used again add more than $max components';

/// Whether a statement with this value is a Query or a Mutation, which other
/// statements read by name.
bool _isRuntimeSource(Ast ast) =>
    ast is CompNode && reservedCalls.contains(ast.name);

/// Whether [schema] marks itself, or any field or item inside it, bound-only.
bool hasBoundOnly(Object? schema) => switch (schema) {
  Map() => schema[boundKeyword] == true || schema.values.any(hasBoundOnly),
  List() => schema.any(hasBoundOnly),
  _ => false,
};

/// The part of [schema] for a value of JSON type [type]: itself, or the one
/// `anyOf`/`oneOf` option of that type (null when there is not exactly one).
Map? _schemaFor(Map schema, String type) {
  if (schema['type'] == type) return schema;
  final options = schema['anyOf'] ?? schema['oneOf'];
  if (options is! List) return null;
  final matching = [
    for (final o in options)
      if (o is Map && o['type'] == type) o,
  ];
  return matching.length == 1 ? matching.single : null;
}

/// The fields of an object value or the items of a list value, keyed as a
/// path segment; null for anything else.
List<(String, Object?)>? _children(Object? value) => switch (value) {
  Map() => [
    for (final MapEntry(:key, :value) in value.entries) ('$key', value),
  ],
  ObjNode(:final entries) => entries,
  List() => [for (var i = 0; i < value.length; i++) ('$i', value[i])],
  ArrNode(:final elements) => [
    for (var i = 0; i < elements.length; i++) ('$i', elements[i]),
  ],
  _ => null,
};

/// A path into a bound record: `$name`, then `.field` or `[index]`, or a loop
/// variable over one. An index must be a literal or a bound path itself: a
/// computed one (`$order[$k]`) lets the program pick the field.
bool _isBoundPath(Object? v, _Ctx ctx) => switch (v) {
  StateRefNode(:final name) =>
    !(ctx.syntheticValueDepth > 0 && name == r'$value') &&
        ctx.boundNames.contains(name),
  RefNode(:final name) => ctx.boundLoopVars.contains(name),
  MemberNode(:final object) => _isBoundPath(object, ctx),
  IndexNode(:final object, :final index) =>
    _isBoundPath(object, ctx) &&
        (literalValue(index).found || _isBoundPath(index, ctx)),
  _ => false,
};

/// The schema at bound path [node]: a schema map, [absent] when the record
/// schema has no such path, or null when it is not known.
Object? _boundSchemaAt(Ast node, _Ctx ctx) => switch (node) {
  StateRefNode(:final name) => ctx.boundSchemas[name],
  RefNode(:final name) => ctx.boundLoopSchemas[name],
  MemberNode(:final object, :final field) => _fieldSchema(
    _boundSchemaAt(object, ctx),
    field,
  ),
  IndexNode(:final object, :final index) => _fieldSchema(
    _boundSchemaAt(object, ctx),
    switch (literalValue(index)) {
      (found: true, :final value) => Js.string(value),
      _ => null,
    },
  ),
  _ => null,
};

/// The schema of field or item [key] in [schema]; a null [key] (a bound index)
/// is any item or field. A field is known when `properties` lists it or
/// `additionalProperties` is a schema or true.
Object? _fieldSchema(Object? schema, String? key) {
  if (schema is! Map) return schema;
  final type = schema['type'];
  if (key == 'length' && (type == 'array' || type == 'string')) {
    return const {'type': 'number'};
  }
  if (type == 'array') {
    if (key != null && !Js.isArrayIndex(key)) return absent;
    return schema['items'] is Map ? schema['items'] : null;
  }
  if (type == 'object') {
    final props = schema['properties'];
    if (key != null && props is Map && props[key] is Map) return props[key];
    final extra = schema['additionalProperties'];
    if (extra is Map) return extra;
    if (extra == true || key == null || (props == null && extra == null)) {
      return null;
    }
    return absent;
  }
  return type is String ? absent : null;
}

/// The JSON types [schema] allows (`integer` counts as `number`), or null
/// when it allows any.
Set<String>? _jsonTypes(Map schema) {
  final options = schema['anyOf'] ?? schema['oneOf'];
  if (options is List) {
    final types = <String>{};
    for (final o in options) {
      final t = o is Map ? _jsonTypes(o) : null;
      if (t == null) return null;
      types.addAll(t);
    }
    return types;
  }
  final type = schema['type'];
  final list = type is String ? [type] : type;
  if (list is! List) return null;
  return {for (final t in list) t == 'integer' ? 'number' : '$t'};
}

/// `$order.items[0].price`, for a message.
String _pathText(Ast node) => switch (node) {
  MemberNode(:final object, :final field) => '${_pathText(object)}.$field',
  IndexNode(:final object, :final index) =>
    '${_pathText(object)}[${switch (literalValue(index)) {
      (found: true, :final value) => jsonEncode(value),
      _ => _pathText(index),
    }}]',
  StateRefNode(:final name) => name,
  _ => (node as RefNode).name,
};

/// Checks bound path [arg] against the record schemas: it must exist, and its
/// type must fit [schema]. Reports and returns true when it does not.
bool _violatesBoundSchema(
  Object? schema,
  Ast arg,
  String component,
  String path,
  _Ctx ctx,
) {
  final at = _boundSchemaAt(arg, ctx);
  if (identical(at, absent)) {
    pushIssue(ctx, component, path, UnknownBoundPath(_pathText(arg)));
    return true;
  }
  if (at is! Map || schema is! Map) return false;
  final want = _jsonTypes(schema), got = _jsonTypes(at);
  if (want == null || got == null || want.intersection(got).isNotEmpty) {
    return false;
  }
  pushIssue(
    ctx,
    component,
    path,
    TypeMismatch(want.join('|'), '${_pathText(arg)} (${got.join('|')})'),
  );
  return true;
}

/// Reports each place in [arg] where a bound-only part of [schema] gets
/// something other than a bound path, at any depth of object fields and list
/// items, and each bound path the record schemas reject. Returns true when it
/// reported any.
///
/// A container that holds bound-only parts must be a bound path itself, an
/// object or list written out in the program, or null: a computed one (state,
/// a ternary, a call) fails, because its fields cannot be checked here.
bool _violatesBound(
  Object? schema,
  Object? arg,
  String component,
  String path,
  _Ctx ctx,
) {
  if (arg == null || arg is NullNode) return false;
  if (_isBoundPath(arg, ctx)) {
    return _violatesBoundSchema(schema, arg as Ast, component, path, ctx);
  }
  final bound = hasBoundOnly(schema);
  if (!bound && ctx.boundSchemas.isEmpty) return false;
  final s = schema is Map ? schema : const {};
  if (s[boundKeyword] != true) {
    final options = s['anyOf'] ?? s['oneOf'];
    if (bound && options is List) {
      final type = switch (arg) {
        String() || StrNode() => 'string',
        num() || NumNode() => 'number',
        bool() || BoolNode() => 'boolean',
        List() || ArrNode() => 'array',
        Map() || ObjNode() => 'object',
        _ => null,
      };
      var violated = false;
      var matched = false;
      for (final option in options) {
        final types = option is Map ? _jsonTypes(option) : null;
        if (type != null && types != null && !types.contains(type)) continue;
        matched = true;
        if (_violatesBound(option, arg, component, path, ctx)) violated = true;
      }
      if (matched) return violated;
    }

    final children = _children(arg);
    if (children != null) {
      final isObject = arg is Map || arg is ObjNode;
      final sub = _schemaFor(s, isObject ? 'object' : 'array');
      if (sub != null || !bound) {
        final props = sub?['properties'];
        var violated = false;
        for (final (key, value) in children) {
          final child = sub == null
              ? null
              : !isObject
              ? sub['items']
              : props is Map && props.containsKey(key)
              ? props[key]
              : sub['additionalProperties'];
          if (_violatesBound(child, value, component, '$path/$key', ctx)) {
            violated = true;
          }
        }
        return violated;
      }
    } else if (!bound || arg is! Ast || literalValue(arg).found) {
      // A scalar has no fields; the type check reports the mismatch.
      return false;
    }
  }
  pushIssue(ctx, component, path, const BoundOnly());
  return true;
}

/// Built-in step names by runtime step type (`set` is `Set`).
final _stepNames = {
  for (final MapEntry(:key, :value) in actionSteps.entries) value: key,
};

/// The steps the action slot [schema] takes, by name, or null when it is no
/// restricted slot. A restricted slot is a step shape (an object whose `type`
/// property is a const, as `Steps` and `S.actionRef` emit) or a union of them,
/// optionally with null.
Set<String>? slotSteps(Object? schema) {
  if (schema is! Map) return null;
  final options = schema['anyOf'] ?? schema['oneOf'];
  if (options is List) {
    final names = <String>{};
    for (final o in options) {
      if (o is Map && o['type'] == 'null') continue;
      final steps = slotSteps(o);
      if (steps == null) return null;
      names.addAll(steps);
    }
    return names.isEmpty ? null : names;
  }
  final props = schema['properties'];
  final type = props is Map ? props['type'] : null;
  final value = type is Map ? type['const'] : null;
  return value is String ? {_stepNames[value] ?? value} : null;
}

/// The `@` steps written out in [node]: itself, each step in `Action([...])`,
/// and those of both branches of a ternary. A session checks the steps of a
/// value that is computed or data.
List<String> _steps(Object? node, _Ctx ctx) => switch (node) {
  CompNode(name: 'Action', :final args) => [
    if (args.firstOrNull case ArrNode(:final elements))
      for (final e in elements) ..._steps(e, ctx),
  ],
  CompNode(:final name) when ctx.schema.calls[name]?.kind == CallKind.action =>
    [name],
  TernaryNode(:final then, :final otherwise) => [
    ..._steps(then, ctx),
    ..._steps(otherwise, ctx),
  ],
  _ => const [],
};

/// Reports a step in [arg] that the action slot [schema] does not take.
bool _violatesSlot(
  Object? schema,
  Object? arg,
  String component,
  String path,
  _Ctx ctx,
) {
  final allowed = slotSteps(schema);
  if (allowed == null) return false;
  final outside = {
    for (final step in _steps(arg, ctx))
      if (!allowed.contains(step)) '@$step',
  };
  if (outside.isEmpty) return false;
  pushIssue(
    ctx,
    component,
    path,
    TypeMismatch(allowed.map((s) => '@$s').join(' | '), outside.join(', ')),
  );
  return true;
}

/// [_violatesBound] and [_violatesSlot] for a prop or param: reports both.
bool _violatesProp(
  Object? schema,
  Object? arg,
  String component,
  String path,
  _Ctx ctx,
) =>
    _violatesBound(schema, arg, component, path, ctx) |
    _violatesSlot(schema, arg, component, path, ctx);

/// Runs [body] with loop variable [name] over [source] in scope: bound, with
/// the item schema, when [source] is a bound path.
T _withLoopVar<T>(String? name, Ast source, _Ctx ctx, T Function() body) {
  if (name == null) return body();
  final wasBound = ctx.boundLoopVars.contains(name);
  final hadSchema = ctx.boundLoopSchemas.containsKey(name);
  final previousSchema = ctx.boundLoopSchemas[name];
  if (_isBoundPath(source, ctx)) {
    ctx.boundLoopVars.add(name);
    ctx.boundLoopSchemas[name] = _fieldSchema(
      _boundSchemaAt(source, ctx),
      null,
    );
  } else {
    ctx.boundLoopVars.remove(name);
    ctx.boundLoopSchemas.remove(name);
  }
  try {
    return body();
  } finally {
    if (wasBound) {
      ctx.boundLoopVars.add(name);
    } else {
      ctx.boundLoopVars.remove(name);
    }
    if (hadSchema) {
      ctx.boundLoopSchemas[name] = previousSchema;
    } else {
      ctx.boundLoopSchemas.remove(name);
    }
  }
}

bool _isRuntimeCall(String name, _Ctx ctx) =>
    ctx.schema.calls.containsKey(name) || reservedCalls.contains(name);

Object? _resolveRef(String name, _Ctx ctx, {required bool asExpr}) {
  if (ctx.visited.contains(name) || !ctx.syms.containsKey(name)) {
    // Models write `nil` for null, and it already acts like it.
    if (name != 'nil') ctx.unresolved.add(name);
    return asExpr ? PlaceholderNode(name) : null;
  }
  final target = ctx.syms[name]!;
  ctx.unreached.remove(name);
  if (_isRuntimeSource(target)) {
    return RuntimeRefNode(
      name,
      (target as CompNode).name == 'Mutation'
          ? RuntimeRefType.mutation
          : RuntimeRefType.query,
    );
  }
  ctx.visited.add(name);
  final previous = ctx.currentStatementId;
  ctx.currentStatementId = name;
  try {
    if (asExpr) {
      final result = ctx.use(
        name,
        target,
        () => _materializeExpr(target, ctx, const {}),
      );
      return result == null || ctx.isLeftOut(name)
          ? PlaceholderNode(name)
          : result;
    }
    final result = ctx.use(name, target, () => _materializeValue(target, ctx));
    if (result is ElementNode) result.statementId = name;
    return result;
  } finally {
    ctx.noteUse(name);
    ctx.currentStatementId = previous;
    ctx.visited.remove(name);
  }
}

Map<String, Ast> _nameArgs(List<Ast> args, List<ParamDef> params) => {
  for (var i = 0; i < params.length && i < args.length; i++)
    params[i].name: args[i],
};

Map<String, Ast>? _mapCallArgs(
  String name,
  List<Ast> args,
  CallDef def,
  _Ctx ctx,
) {
  final params = def.params;
  if (args.length > params.length) {
    pushIssue(ctx, name, '', ExcessArgs(params.length, args.length));
  }
  final mapped = _nameArgs(args, params);
  var isInvalid = false;
  final errorsBefore = ctx.errors.length;
  var leftOut = 0;
  for (final p in params) {
    final arg = mapped[p.name];
    if (_violatesProp(p.schema, arg, name, '/${p.name}', ctx)) {
      isInvalid = true;
      continue;
    }
    final isLeftOut = arg is PlaceholderNode && ctx.isLeftOut(arg.name);
    final lit = arg != null && !isLeftOut
        ? literalValue(arg)
        : (found: true, value: null);
    if (!lit.found) continue;
    if (lit.value == null) {
      if (!p.required || !identical(p.defaultValue, absent)) continue;
      pushIssue(
        ctx,
        name,
        '/${p.name}',
        Missing(
          present: arg != null,
          signature: buildParamsSignature(name, params),
        ),
      );
      // The call stays, for the session to say why it can't run.
      isLeftOut ? leftOut++ : isInvalid = true;
      continue;
    }
    var next = validateSchemaValue(
      lit.value,
      p.schema,
      name,
      '/${p.name}',
      ctx,
    );
    if (identical(next, invalid)) {
      next = resolveInvalidValue(p.required, p.defaultValue);
    }
    if (identical(next, invalid)) {
      isInvalid = true;
    } else if (identical(next, absent)) {
      mapped.remove(p.name);
    } else if (!identical(next, lit.value)) {
      mapped[p.name] = literalAst(next);
    }
  }
  if (def.kind == CallKind.action &&
      ctx.errors.length > errorsBefore + leftOut) {
    isInvalid = true;
  }
  return isInvalid ? null : mapped;
}

Ast _materializeCall(
  CompNode node,
  _Ctx ctx,
  Ast Function(Ast) materializeArg,
) {
  final args = node.args.map(materializeArg).toList();
  final def = ctx.schema.calls[node.name];
  if (def == null || def.lazy) return node.copyWith(args: args);
  final mapped = def.builtin
      ? _nameArgs(args, def.params)
      : _mapCallArgs(node.name, args, def, ctx);
  if (mapped != null) return node.copyWith(args: args, mappedProps: mapped);
  return def.kind == CallKind.action
      ? CompNode('Action', [const ArrNode([])])
      : const NullNode();
}

List<Ast> _nameRawCallArgs(List<Ast> args, _Ctx ctx, String statementId) {
  final previous = ctx.currentStatementId;
  ctx.currentStatementId = statementId;
  try {
    return [for (final arg in args) _nameRawCalls(arg, ctx)];
  } finally {
    ctx.currentStatementId = previous;
  }
}

Ast _nameRawCalls(Ast node, _Ctx ctx, [Set<String> scoped = const {}]) {
  Ast map(Ast child) => _nameRawCalls(child, ctx, scoped);
  switch (node) {
    case RefNode(:final name):
      return scoped.contains(name)
          ? node
          : _resolveRef(name, ctx, asExpr: true) as Ast;
    case CompNode():
      final def = ctx.schema.calls[node.name];
      final mappedArgs = <Ast>[];
      if (def?.lazy == true && node.name == 'Each' && node.args.length >= 3) {
        mappedArgs.add(map(node.args[0]));
        mappedArgs.add(node.args[1]);
        final name = loopVarName(node.args[1]);
        _withLoopVar(name, mappedArgs[0], ctx, () {
          for (var i = 2; i < node.args.length; i++) {
            mappedArgs.add(
              _nameRawCalls(node.args[i], ctx, {...scoped, ?name}),
            );
          }
        });
      } else {
        mappedArgs.addAll(node.args.map(map));
      }
      if (def == null || def.lazy) return node.copyWith(args: mappedArgs);
      final errorsBefore = ctx.errors.length;
      final mapped = def.builtin
          ? _nameArgs(mappedArgs, def.params)
          : _mapCallArgs(node.name, mappedArgs, def, ctx);
      if (mapped != null) {
        return node.copyWith(args: mappedArgs, mappedProps: mapped);
      }
      final hasBoundOnlyError = ctx.errors
          .skip(errorsBefore)
          .any((error) => error.code == ValidationCode.boundOnly);
      if (hasBoundOnlyError) return const NullNode();
      return node.copyWith(
        args: mappedArgs,
        mappedProps: _nameArgs(mappedArgs, def.params),
      );
    case AssignNode(:final target, :final value):
      ctx.syntheticValueDepth++;
      try {
        return AssignNode(target, map(value));
      } finally {
        ctx.syntheticValueDepth--;
      }
    case ArrNode(:final elements):
      return ArrNode(elements.map(map).toList());
    case ObjNode(:final entries):
      return ObjNode([for (final (key, value) in entries) (key, map(value))]);
    case BinOpNode(:final op, :final left, :final right):
      return BinOpNode(op, map(left), map(right));
    case UnaryOpNode(:final op, :final operand):
      return UnaryOpNode(op, map(operand));
    case TernaryNode(:final condition, :final then, :final otherwise):
      return TernaryNode(map(condition), map(then), map(otherwise));
    case MemberNode(:final object, :final field):
      return MemberNode(map(object), field);
    case IndexNode(:final object, :final index):
      return IndexNode(map(object), map(index));
    default:
      return node;
  }
}

String? loopVarName(Ast arg) => switch (arg) {
  RefNode(:final name) => name,
  StrNode(:final value) => value,
  _ => null,
};

/// The loop variable of [node], when it is a call such as `@Each` that has
/// one.
String? _loopVarOf(CompNode node, CompiledSchema schema) {
  final def = schema.calls[node.name];
  if (def?.kind != CallKind.function || !def!.lazy || node.args.length < 3) {
    return null;
  }
  return loopVarName(node.args[1]);
}

Ast? _materializeLazyBuiltin(CompNode node, _Ctx ctx, Set<String> scoped) {
  final varName = _loopVarOf(node, ctx.schema);
  if (varName == null) return null;
  final nextScoped = {...scoped, varName};
  final list = _materializeExpr(node.args[0], ctx, nextScoped);
  return _withLoopVar(
    varName,
    list,
    ctx,
    () => node.copyWith(
      args: [
        list,
        node.args[1],
        for (var i = 2; i < node.args.length; i++)
          _materializeExpr(node.args[i], ctx, nextScoped),
      ],
    ),
  );
}

Ast _materializeExpr(Ast node, _Ctx ctx, Set<String> scoped) {
  Ast m(Ast a) => _materializeExpr(a, ctx, scoped);
  switch (node) {
    case RefNode(:final name):
      return scoped.contains(name)
          ? node
          : _resolveRef(name, ctx, asExpr: true) as Ast;
    case PlaceholderNode():
      return node;
    case CompNode():
      if (node.isAtCall && !_isRuntimeCall(node.name, ctx)) {
        pushIssue(ctx, node.name, '', const UnknownFunction());
        return const NullNode();
      }
      final lazy = _materializeLazyBuiltin(node, ctx, scoped);
      if (lazy != null) return lazy;
      if (_isRuntimeCall(node.name, ctx)) return _materializeCall(node, ctx, m);
      final args = node.args.map(m).toList();
      final params = ctx.schema.components[node.name];
      if (params != null) {
        final checked = [
          for (var i = 0; i < args.length; i++)
            i < params.length &&
                    _violatesProp(
                      params[i].schema,
                      args[i],
                      node.name,
                      '/${params[i].name}',
                      ctx,
                    )
                ? const NullNode()
                : args[i],
        ];
        return node.copyWith(
          args: checked,
          mappedProps: _nameArgs(checked, params),
        );
      }
      pushIssue(
        ctx,
        node.name,
        '',
        UnknownComponent(ctx.schema.components.keys.toList()),
      );
      return node.copyWith(args: args);
    case ArrNode(:final elements):
      return ArrNode(elements.map(m).toList());
    case ObjNode(:final entries):
      return ObjNode([for (final (k, v) in entries) (k, m(v))]);
    case BinOpNode(:final op, :final left, :final right):
      return BinOpNode(op, m(left), m(right));
    case UnaryOpNode(:final op, :final operand):
      return UnaryOpNode(op, m(operand));
    case TernaryNode(:final condition, :final then, :final otherwise):
      return TernaryNode(m(condition), m(then), m(otherwise));
    case MemberNode(:final object, :final field):
      return MemberNode(m(object), field);
    case IndexNode(:final object, :final index):
      return IndexNode(m(object), m(index));
    case AssignNode(:final target, :final value):
      ctx.syntheticValueDepth++;
      try {
        return AssignNode(target, m(value));
      } finally {
        ctx.syntheticValueDepth--;
      }
    default:
      return node;
  }
}

bool _containsDynamic(Object? v) {
  if (v == null) return false;
  if (v is Ast) return true;
  if (v is List) return v.any(_containsDynamic);
  if (v is ElementNode) return v.props.values.any(_containsDynamic);
  if (v is Map) return v['steps'] is List || v.values.any(_containsDynamic);
  return false;
}

Object? _materializeValue(Ast node, _Ctx ctx) {
  switch (node) {
    case RefNode(:final name):
      return _resolveRef(name, ctx, asExpr: false);
    case StrNode(:final value):
      return value;
    case NumNode(:final value):
      return value;
    case BoolNode(:final value):
      return value;
    case NullNode() || PlaceholderNode():
      return null;
    case ArrNode(:final elements):
      final items = <Object?>[];
      for (final e in elements) {
        if (e is PlaceholderNode) continue;
        final value = _materializeValue(e, ctx);
        if (value == null && (e is CompNode || e is RefNode)) continue;
        items.add(value);
      }
      return items;
    case ObjNode(:final entries):
      return Js.object([
        for (final (k, v) in entries) MapEntry(k, _materializeValue(v, ctx)),
      ]);
    case CompNode(:final name, :final args):
      if (node.isAtCall && !_isRuntimeCall(name, ctx)) {
        pushIssue(ctx, name, '', const UnknownFunction());
        return null;
      }
      if (reservedCalls.contains(name)) {
        pushIssue(ctx, name, '', const InlineReserved());
        return null;
      }
      if (_isRuntimeCall(name, ctx)) {
        return _materializeLazyBuiltin(node, ctx, const {}) ??
            _materializeCall(
              node,
              ctx,
              (a) => _materializeExpr(a, ctx, const {}),
            );
      }
      final params = ctx.schema.components[name];
      if (params == null) {
        pushIssue(
          ctx,
          name,
          '',
          UnknownComponent(ctx.schema.components.keys.toList()),
        );
        return null;
      }
      final props = <String, Object?>{};
      final incomplete = <String, String>{};
      var drop = false;
      for (var i = 0; i < params.length && i < args.length; i++) {
        final param = params[i];
        final leftOutUses = ctx.leftOutUses;
        final value = _materializeValue(args[i], ctx);
        if (ctx.leftOutUses != leftOutUses) {
          incomplete[param.name] = ctx.lastLeftOut;
        }
        props[param.name] = value;
        if (param.schema == null) continue;
        var next =
            _violatesProp(param.schema, value, name, '/${param.name}', ctx)
            ? invalid
            : validateSchemaValue(
                value,
                param.schema,
                name,
                '/${param.name}',
                ctx,
              );
        if (identical(next, invalid)) {
          next = resolveInvalidValue(param.required, param.defaultValue);
          if (identical(next, invalid)) {
            drop = true;
          } else if (identical(next, absent)) {
            props.remove(param.name);
          }
        }
        if (!identical(next, invalid) && !identical(next, absent)) {
          props[param.name] = next;
        }
      }
      if (args.length > params.length) {
        pushIssue(ctx, name, '', ExcessArgs(params.length, args.length));
      }
      final missing = params.where(
        (p) =>
            p.required && (!props.containsKey(p.name) || props[p.name] == null),
      );
      final stillInvalid = <ParamDef>[];
      for (final p in missing.toList()) {
        if (!identical(p.defaultValue, absent)) {
          props[p.name] = p.defaultValue;
        } else {
          stillInvalid.add(p);
        }
      }
      if (stillInvalid.isNotEmpty) {
        for (final p in stillInvalid) {
          pushIssue(
            ctx,
            name,
            '/${p.name}',
            Missing(
              present: props.containsKey(p.name),
              signature: buildParamsSignature(name, params),
            ),
          );
        }
        return null;
      }
      if (drop) return null;
      final element = ElementNode(
        typeName: name,
        props: props,
        partial: ctx.partial,
        hasDynamicProps: props.values.any(_containsDynamic),
      );
      if (incomplete.isNotEmpty) missingOf[element] = incomplete;
      return element;
    default:
      return isRuntimeExpr(node) ? _materializeExpr(node, ctx, const {}) : node;
  }
}

bool _isComponentCall(Ast? node) =>
    node is CompNode &&
    !node.isAtCall &&
    !builtinNames.contains(node.name) &&
    !reservedCalls.contains(node.name);

({String id, bool fallback})? _pickEntry(
  Map<String, Statement> stmts,
  String? rootName,
) {
  if (stmts.containsKey('root')) return (id: 'root', fallback: false);
  for (final s in stmts.values) {
    if (s is ValueStatement &&
        _isComponentCall(s.expr) &&
        (s.expr as CompNode).name == rootName) {
      return (id: s.id, fallback: true);
    }
  }
  return null;
}

bool _resolvesToComponentCall(Ast? node, Map<String, Ast> syms) {
  final seen = <String>{};
  while (node is RefNode && seen.add(node.name)) {
    node = syms[node.name];
  }
  return _isComponentCall(node);
}

bool _containsComponent(Ast node) {
  var found = false;
  walkAst(node, (n) {
    if (_isComponentCall(n)) found = true;
  });
  return found;
}

/// Reports `**`, and each `$name` that has no value although `name` is a
/// statement. A bound name has one, and so can one that a control or an action
/// writes.
List<ParseIssue> _warnings(Map<String, Statement> stmtMap, _Ctx ctx) {
  final _Ctx(:schema, :syms, :boundNames) = ctx;
  final warnings = <ParseIssue>[];
  final reads = <String, String>{}; // The first statement that has the name.
  final written = {...boundNames, r'$value'};
  final bindings = <Ast>[]; // What a control or an action can write to.
  for (final stmt in stmtMap.values) {
    if (stmt.hasPower) {
      warnings.add((
        code: 'unknown-operator',
        message:
            '"**" is not an operator: '
            '${schema.calls.containsKey('Pow') ? 'use @Pow(base, exponent)' : 'multiply instead'}',
        statementId: stmt.id,
      ));
    }
    walkAst(syms[stmt.id]!, (node) {
      switch (node) {
        case StateRefNode(:final name):
          reads.putIfAbsent(name, () => stmt.id);
        case AssignNode(:final target):
          written.add(target);
        case CompNode(:final args):
          for (final (i, arg) in args.indexed) {
            if (_canWrite(node, i, schema)) bindings.add(arg);
          }
        default:
      }
    });
  }
  // A limit left something out: that is the mistake to report, and the text of
  // a statement that nests too deep is not known, so it can write any name.
  if (ctx.leftOut.isNotEmpty) return warnings;
  // It can be in a list or a record, or be named by a statement: `f = $name`.
  final followed = <String>{};
  for (var i = 0; i < bindings.length; i++) {
    switch (bindings[i]) {
      case StateRefNode(:final name):
        written.add(name);
      case ArrNode(:final elements):
        bindings.addAll(elements);
      case ObjNode(:final entries):
        bindings.addAll([for (final (_, value) in entries) value]);
      case RefNode(:final name) when followed.add(name):
        if (syms[name] case final target?) bindings.add(target);
      default:
    }
  }
  for (final MapEntry(key: name, value: id) in reads.entries) {
    final plain = name.substring(1);
    if (written.contains(name) ||
        stmtMap.containsKey(name) ||
        !stmtMap.containsKey(plain)) {
      continue;
    }
    warnings.add((
      code: 'undeclared-state',
      message:
          '$name is never declared, so it is empty. '
          'The statement "$plain" is read without the \$',
      statementId: id,
    ));
  }
  return warnings;
}

/// Whether [call] can write to a variable that is its argument [index].
bool _canWrite(CompNode call, int index, CompiledSchema schema) {
  final def = schema.calls[call.name];
  if (def != null) {
    return def.kind == CallKind.action &&
        (!def.builtin ||
            call.name == 'Reset' ||
            call.name == 'Set' && index == 0);
  }
  final params = call.isAtCall ? null : schema.components[call.name];
  return params != null &&
      index < params.length &&
      (schema.isReactive?.call(call.name, params[index].name) ?? true);
}

ParseResult _buildResult(
  Map<String, Statement> stmtMap,
  bool wasIncomplete,
  int stmtCount,
  CompiledSchema schema,
  String? rootName, {
  ({String name, Set<Statement> stmts})? partialRef,
  Set<String> boundNames = const {},
  Map<String, Object?> boundSchemas = const {},
  int? maxNodes,
  bool complete = true,
}) {
  final entry = _pickEntry(stmtMap, rootName);
  final syms = <String, Ast>{
    for (final MapEntry(:key, :value) in stmtMap.entries)
      key: switch (value) {
        StateStatement(:final init) => init,
        ValueStatement(:final expr) => expr,
        QueryStatement(:final expr) => expr,
        MutationStatement(:final expr) => expr,
      },
  };
  final unreached = <String>{
    for (final MapEntry(:key, :value) in stmtMap.entries)
      if (key != entry?.id && value is ValueStatement) key,
  };
  final ctx = _Ctx(
    syms: syms,
    schema: schema,
    partial: wasIncomplete,
    unreached: unreached,
    boundNames: {...boundNames, ...boundSchemas.keys},
    boundSchemas: boundSchemas,
    maxComponents: maxNodes,
    maxRepeatedNodes: complete ? _maxRepeatedNodes : _maxRepeatedNodesInStream,
  )..currentStatementId = entry?.id;
  for (final MapEntry(key: name, value: ast) in syms.entries) {
    if (identical(ast, nestedTooDeep)) {
      ctx.leaveOut(name, 'it nests more than $maxNesting deep');
    }
  }
  ElementNode? root;
  Ast? rootExpression;
  if (entry != null) {
    ctx.startAt(syms[entry.id]!);
    final materialized = _materializeValue(syms[entry.id]!, ctx);
    if (materialized is ElementNode) {
      root = materialized..statementId = entry.id;
    } else if (materialized is Ast && _containsComponent(materialized)) {
      rootExpression = materialized;
    }
  }

  final stateDeclarations = <String, Object?>{};
  final queries = <QueryStatementInfo>[];
  final mutations = <MutationStatementInfo>[];
  Ast? arg(List<Ast> args, int i) => i < args.length ? args[i] : null;
  for (final stmt in stmtMap.values) {
    if (stmt is! ValueStatement) ctx.startAt(syms[stmt.id]!);
    switch (stmt) {
      case StateStatement(:final id, :final init):
        final previous = ctx.currentStatementId;
        ctx.currentStatementId = id;
        final leftOutUses = ctx.leftOutUses;
        try {
          stateDeclarations[id] = _materializeValue(init, ctx);
          if (ctx.leftOutUses != leftOutUses) {
            ctx.leftOutNames.putIfAbsent(id, () => ctx.lastLeftOut);
          }
        } finally {
          ctx.currentStatementId = previous;
        }
      case QueryStatement(:final id, :final expr, :final deps):
        final args = _nameRawCallArgs(expr.args, ctx, id);
        queries.add(
          QueryStatementInfo(
            statementId: id,
            toolAst: arg(args, 0),
            argsAst: arg(args, 1),
            defaultsAst: arg(args, 2),
            refreshAst: arg(args, 3),
            deps: deps,
          ),
        );
      case MutationStatement(:final id, :final expr):
        final args = _nameRawCallArgs(expr.args, ctx, id);
        mutations.add(
          MutationStatementInfo(
            statementId: id,
            toolAst: arg(args, 0),
            argsAst: arg(args, 1),
          ),
        );
      case ValueStatement():
    }
  }
  for (final stmt in stmtMap.values) {
    final nodes = switch (stmt) {
      StateStatement(:final init) => [init],
      ValueStatement(:final expr) => [expr],
      QueryStatement(:final expr) => expr.args,
      MutationStatement(:final expr) => expr.args,
    };
    for (final node in nodes) {
      for (final dep in _stateRefs(node)) {
        if (dep == partialRef?.name && partialRef!.stmts.contains(stmt)) {
          continue;
        }
        stateDeclarations.putIfAbsent(dep, () => null);
      }
    }
  }

  ctx.currentStatementId = entry?.id;
  final component = rootName ?? '';
  if (entry == null) {
    pushIssue(ctx, component, '', const NoRoot(NoRootReason.missing));
  } else if (root == null &&
      rootExpression == null &&
      !_resolvesToComponentCall(syms[entry.id], syms)) {
    pushIssue(ctx, component, '', const NoRoot(NoRootReason.notComponent));
  } else if (entry.fallback) {
    pushIssue(
      ctx,
      component,
      '',
      NoRoot(root != null ? NoRootReason.fallback : NoRootReason.missing),
    );
  }
  return ParseResult(
    root: root,
    rootExpression: rootExpression,
    meta: ParseMeta(
      incomplete: wasIncomplete,
      unresolved: ctx.unresolved,
      // What is only used in a statement that is left out is no orphan.
      orphaned: entry != null && ctx.leftOut.isEmpty
          ? unreached.toList()
          : const [],
      statementCount: stmtCount,
      errors: ctx.errors,
      leftOut: ctx.leftOut,
      warnings: complete && !wasIncomplete ? _warnings(stmtMap, ctx) : const [],
      leftOutNames: ctx.leftOutNames,
    ),
    stateDeclarations: stateDeclarations,
    queryStatements: queries,
    mutationStatements: mutations,
  );
}

Map<String, Statement> _statements(String text) {
  final map = <String, Statement>{};
  for (final s in split(tokenize(text))) {
    map[s.id] = classify(s, parseExpression(s.tokens));
  }
  return map;
}

/// Parses a complete (or partial) program in one pass. It leaves out
/// statements that would add more than [maxNodes] components because they are
/// used again.
ParseResult parseProgram(
  String input,
  CompiledSchema schema, {
  String? rootName,
  Set<String> boundNames = const {},
  Map<String, JsonSchema> boundSchemas = const {},
  int? maxNodes,
}) {
  final trimmed = preprocess(input);
  if (trimmed.isEmpty) return ParseResult.empty();
  final closed = autoClose(trimmed);
  final stmts = _statements(closed.text);
  if (stmts.isEmpty) return ParseResult.empty(incomplete: closed.wasIncomplete);
  return _buildResult(
    stmts,
    closed.wasIncomplete,
    stmts.length,
    schema,
    rootName,
    boundNames: boundNames,
    boundSchemas: boundSchemas,
    maxNodes: maxNodes,
  );
}

/// lang-core's streaming parser: caches completed statements and re-parses
/// only the pending tail on each update.
final class StreamParser {
  StreamParser(this.schema, {this.rootName, this.boundNames = const {}});
  final CompiledSchema schema;
  final String? rootName;

  /// Host-bound `$names` (with the `$`): paths into them pass bound-only props.
  final Set<String> boundNames;

  String _buf = '';
  String _cleaned = '';
  int _completedEnd = 0;
  final Map<String, Statement> _completed = {};
  int _completedCount = 0;

  void reset() {
    _buf = '';
    _cleaned = '';
    _completedEnd = 0;
    _completed.clear();
    _completedCount = 0;
  }

  /// Adds [chunk]. Pass [complete] with the last one: a text that still
  /// streams gets a quarter of the nodes that repeated statements may add.
  ParseResult push(String chunk, {bool complete = false}) {
    _buf += chunk;
    return getResult(complete: complete);
  }

  /// Sets the full text so far; restarts when it is not an extension.
  ParseResult set(String fullText, {bool complete = false}) {
    if (fullText.length < _buf.length || !fullText.startsWith(_buf)) reset();
    _buf += fullText.substring(_buf.length);
    return getResult(complete: complete);
  }

  void _addStatement(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    for (final s in split(tokenize(t))) {
      _completed[s.id] = classify(s, parseExpression(s.tokens));
      _completedCount++;
    }
  }

  int _scanCompleted() {
    var depth = 0, ternaryDepth = 0;
    String? inStr;
    var esc = false;
    var stmtStart = _completedEnd;
    final s = _cleaned;
    for (var i = _completedEnd; i < s.length; i++) {
      final c = s[i];
      if (esc) {
        esc = false;
        continue;
      }
      if (c == r'\' && inStr != null) {
        esc = true;
        continue;
      }
      if (inStr != null) {
        if (c == inStr) inStr = null;
        continue;
      }
      if (c == '"' || c == "'") {
        inStr = c;
        continue;
      }
      if (c == '(' || c == '[' || c == '{') {
        depth++;
      } else if (c == ')' || c == ']' || c == '}') {
        depth = depth > 0 ? depth - 1 : 0;
      } else if (c == '?' && depth == 0) {
        ternaryDepth++;
      } else if (c == ':' && depth == 0 && ternaryDepth > 0) {
        ternaryDepth--;
      } else if (c == '\n' && depth <= 0 && ternaryDepth <= 0) {
        var peek = i + 1;
        while (peek < s.length && ' \t\r\n'.contains(s[peek])) {
          peek++;
        }
        if (peek < s.length &&
            (s[peek] == '?' || (s[peek] == ':' && ternaryDepth > 0))) {
          continue;
        }
        final t = s.substring(stmtStart, i).trim();
        if (t.isNotEmpty) _addStatement(t);
        stmtStart = i + 1;
        _completedEnd = i + 1;
      }
    }
    return stmtStart;
  }

  ParseResult getResult({bool complete = false}) {
    final next = preprocess(_buf);
    if (!next.startsWith(_cleaned.substring(0, _completedEnd))) {
      _completedEnd = 0;
      _completed.clear();
      _completedCount = 0;
    }
    _cleaned = next;
    final pendingStart = _scanCompleted();
    final pendingText = _cleaned.substring(pendingStart).trim();
    // A trimmed text never ends right after a completed statement.
    if (pendingText.isEmpty) return ParseResult.empty();
    final closed = autoClose(pendingText);
    final stmts = split(tokenize(closed.text));
    if (stmts.isEmpty) {
      if (_completedCount == 0) {
        return ParseResult.empty(incomplete: closed.wasIncomplete);
      }
      return _buildResult(
        {..._completed},
        closed.wasIncomplete,
        _completedCount,
        schema,
        rootName,
        boundNames: boundNames,
        complete: complete,
      );
    }
    final all = {..._completed};
    final pending = Set<Statement>.identity();
    for (final s in stmts) {
      if (_completed.containsKey(s.id) && closed.wasIncomplete) continue;
      final stmt = classify(s, parseExpression(s.tokens));
      all[s.id] = stmt;
      pending.add(stmt);
    }
    String? tailName;
    if (!complete) {
      // Only the last `$` can start a match, so match there, not from the start.
      final at = _buf.lastIndexOf(r'$');
      final tail = at < 0
          ? null
          : RegExp(r'\$\w+$').matchAsPrefix(_buf, at)?.group(0);
      if (tail != null &&
          pendingText.endsWith(tail) &&
          !RegExp('${RegExp.escape(tail)}(?!\\w)').hasMatch(
            pendingText.substring(0, pendingText.length - tail.length),
          )) {
        tailName = tail;
      }
    }
    return _buildResult(
      all,
      closed.wasIncomplete,
      _completedCount + stmts.length,
      schema,
      rootName,
      partialRef: tailName == null ? null : (name: tailName, stmts: pending),
      boundNames: boundNames,
      complete: complete,
    );
  }
}

/// lang-core `Parser`: parses whole programs against one library schema.
final class Parser {
  Parser._(this._schema, this._rootName);
  final CompiledSchema _schema;
  final String? _rootName;

  ParseResult parse(String input) =>
      parseProgram(input, _schema, rootName: _rootName);
}

/// lang-core `parse`: one complete (or partial) program against a compiled
/// schema (`CompiledSchema.fromJsonSchema(library.toJsonSchema())`).
ParseResult parse(String input, CompiledSchema schema, [String? rootName]) =>
    parseProgram(input, schema, rootName: rootName);

/// lang-core `createParser`; pass `library.toJsonSchema()`.
Parser createParser(JsonSchema schema, {String? rootName}) =>
    Parser._(CompiledSchema.fromJsonSchema(schema), rootName);

/// lang-core `createStreamingParser`; pass `library.toJsonSchema()`.
StreamParser createStreamingParser(JsonSchema schema, {String? rootName}) =>
    StreamParser(CompiledSchema.fromJsonSchema(schema), rootName: rootName);
