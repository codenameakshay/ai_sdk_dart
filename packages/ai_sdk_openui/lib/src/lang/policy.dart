import 'dart:convert';

import '../runtime/builtins.dart' show builtinStepSpecs;
import '../runtime/host_actions.dart' show actionStateKey;
import '../runtime/response_bundle.dart' show parseResponseBundle;
import 'ast.dart';
import 'message.dart';
import 'parser.dart';
import 'validation.dart';

/// What to do with a component the library does not define.
enum UnknownComponentPolicy { drop, fail }

/// Limits a server applies to a program before it runs it.
final class ValidationPolicy {
  const ValidationPolicy({
    this.maxNodes,
    this.maxDepth,
    this.maxStringLength,
    this.unknownComponents = UnknownComponentPolicy.drop,
    this.allowedActions,
  });

  final int? maxNodes;
  final int? maxDepth;
  final int? maxStringLength;
  final UnknownComponentPolicy unknownComponents;

  /// Built-in steps (`ToAssistant`, `OpenUrl`, `Set`, `Reset`, `Run`) and
  /// library actions a program may call; null allows all.
  final Set<String>? allowedActions;

  /// Reads [toJson]'s form. A missing key leaves that cap off; an unknown
  /// `unknownComponents` value throws an [ArgumentError].
  factory ValidationPolicy.fromJson(Map<String, Object?> json) {
    final unknown = json['unknownComponents'] as String?;
    return ValidationPolicy(
      maxNodes: json['maxNodes'] as int?,
      maxDepth: json['maxDepth'] as int?,
      maxStringLength: json['maxStringLength'] as int?,
      unknownComponents: unknown == null
          ? UnknownComponentPolicy.drop
          : UnknownComponentPolicy.values.byName(unknown),
      allowedActions: (json['allowedActions'] as List?)?.cast<String>().toSet(),
    );
  }

  /// The policy as JSON: the caps that are set, `unknownComponents` as
  /// `"drop"` or `"fail"`, and `allowedActions` sorted.
  Map<String, Object?> toJson() => {
    'maxNodes': ?maxNodes,
    'maxDepth': ?maxDepth,
    'maxStringLength': ?maxStringLength,
    'unknownComponents': unknownComponents.name,
    if (allowedActions != null)
      'allowedActions': allowedActions!.toList()..sort(),
  };
}

/// [value] as canonical JSON text: object keys sorted, arrays in their own
/// order, two-space indents and a final newline. The members of a JSON Schema
/// `properties` object keep their order, because that order is the positional
/// order of a component's or call's arguments. Equal values give equal bytes
/// whatever order their other maps were built in, so a regenerated
/// `spec.json` only diffs when the library changes.
String canonicalJson(Object? value) =>
    '${const JsonEncoder.withIndent('  ').convert(_canonical(value, false))}\n';

Object? _canonical(Object? value, bool keepOrder) {
  if (value is List) return [for (final v in value) _canonical(v, false)];
  if (value is! Map) return value;
  final keys = [for (final k in value.keys) '$k'];
  if (!keepOrder) keys.sort();
  return {
    for (final key in keys)
      key: _canonical(value[key], !keepOrder && key == 'properties'),
  };
}

final class ValidationIssue {
  const ValidationIssue({
    required this.code,
    required this.message,
    this.isWarning = false,
    this.statementId,
    this.component,
    this.path,
  });

  final String code;
  final String message;
  final bool isWarning;
  final String? statementId;
  final String? component;
  final String? path;

  Map<String, Object?> toJson() => {
    'code': code,
    'severity': isWarning ? 'warning' : 'error',
    'message': message,
    'statementId': ?statementId,
    'component': ?component,
    'path': ?path,
  };
}

final class ValidationReport {
  const ValidationReport({
    required this.issues,
    required this.hasRoot,
    required this.nodes,
    required this.depth,
    required this.statements,
  });

  final List<ValidationIssue> issues;
  final bool hasRoot;
  final int nodes;
  final int depth;
  final int statements;

  /// Has a root and no error-severity issue.
  bool get ok => hasRoot && issues.every((i) => i.isWarning);

  Map<String, Object?> toJson() => {
    'ok': ok,
    'issues': [for (final i in issues) i.toJson()],
    'stats': {'nodes': nodes, 'depth': depth, 'statements': statements},
  };

  /// [toJson] as text: two-space JSON and a final newline.
  String toJsonString() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';
}

/// Checks [program] against [schema] and [policy] without running it. Works
/// from a spec's JSON Schema alone, so a server needs no library object.
///
/// With [ValidationPolicy.allowedActions], a text with `]]>openui:` marker
/// lines is also checked as the stored message that a client reads it as: the
/// program of its last content section, and the saved state of its context.
ValidationReport validateProgram(
  String program,
  CompiledSchema schema, {
  String? rootName,
  ValidationPolicy policy = const ValidationPolicy(),
  Set<String> boundNames = const {},
  Map<String, JsonSchema> boundSchemas = const {},
}) {
  ValidationReport check(String text) => _validate(
    text,
    schema,
    rootName: rootName,
    policy: policy,
    boundNames: boundNames,
    boundSchemas: boundSchemas,
  );
  final report = check(program);
  if (!program.contains(']]>')) return report;
  final stored = parseResponseBundle(program, streaming: false).program;
  final seen = {for (final issue in report.issues) jsonEncode(issue.toJson())};
  final issues = [
    ...report.issues,
    if (stored != program)
      for (final issue in check(stored).issues)
        if (!issue.isWarning && seen.add(jsonEncode(issue.toJson()))) issue,
  ];
  if (policy.allowedActions != null) {
    _Walk(policy, schema, issues).saved(parseMessage(program).context, '');
  }
  return ValidationReport(
    issues: issues,
    hasRoot: report.hasRoot,
    nodes: report.nodes,
    depth: report.depth,
    statements: report.statements,
  );
}

ValidationReport _validate(
  String program,
  CompiledSchema schema, {
  required String? rootName,
  required ValidationPolicy policy,
  required Set<String> boundNames,
  required Map<String, JsonSchema> boundSchemas,
}) {
  final result = parseProgram(
    program,
    schema,
    rootName: rootName,
    boundNames: boundNames,
    boundSchemas: boundSchemas,
    maxNodes: policy.maxNodes,
  );
  final issues = <ValidationIssue>[
    for (final (:code, :message, :statementId) in result.meta.leftOut)
      ValidationIssue(code: code, message: message, statementId: statementId),
    for (final e in result.meta.errors)
      ValidationIssue(
        code: e.code.wire,
        message: e.message,
        isWarning:
            e.isWarning ||
            (e.code == ValidationCode.unknownComponent &&
                policy.unknownComponents == UnknownComponentPolicy.drop),
        statementId: e.statementId,
        component: e.component.isEmpty ? null : e.component,
        path: e.path.isEmpty ? null : e.path,
      ),
    for (final w in result.meta.warnings)
      ValidationIssue(
        code: w.code,
        message: w.message,
        isWarning: true,
        statementId: w.statementId,
      ),
    if (result.meta.incomplete)
      const ValidationIssue(
        code: 'incomplete',
        message: 'The program ends inside an unfinished statement',
      ),
    for (final name in result.meta.unresolved.toSet())
      ValidationIssue(
        code: 'unresolved',
        message: 'Reference "$name" is never defined',
        isWarning: true,
      ),
    for (final name in result.meta.orphaned)
      ValidationIssue(
        code: 'orphaned',
        message: 'Statement "$name" is not reachable from root',
        isWarning: true,
        statementId: name,
      ),
  ];
  final walk = _Walk(
    policy,
    schema,
    issues,
    readsProps: policy.allowedActions != null && _readsProps(result, schema),
  );
  final root = result.root;
  final entry = root?.statementId ?? 'root';
  if (root != null) {
    walk.element(root, entry, '', 1);
  } else if (result.rootExpression != null) {
    walk.ast(result.rootExpression!, entry, '', 0, null);
  }
  for (final query in result.queryStatements) {
    walk.query(query);
  }
  for (final mutation in result.mutationStatements) {
    walk.mutation(mutation);
  }
  for (final MapEntry(:key, :value) in result.stateDeclarations.entries) {
    walk.value(value, key, '', 0, null);
  }
  final max = policy.maxNodes;
  if (max != null &&
      walk.nodes > max &&
      // The parser has reported this limit when it left out a statement for it.
      !issues.any(
        (issue) =>
            issue.code == 'too-many-nodes' &&
            issue.message.endsWith(tooManyComponents(max)),
      )) {
    issues.add(
      ValidationIssue(
        code: 'too-many-nodes',
        message: 'The program has ${walk.nodes} components; the limit is $max',
        statementId: entry,
      ),
    );
  }
  return ValidationReport(
    issues: issues,
    hasRoot: root != null || result.rootExpression != null,
    nodes: walk.nodes,
    depth: walk.depth,
    statements: result.meta.statementCount,
  );
}

final _steps = {for (final s in builtinStepSpecs) s.name};

/// The `type` of an action that is written as data, and the step it runs. A
/// control runs no other step from data: an object with another type goes to
/// the host as an event of that type.
const _stepTypes = {
  'open_url': 'OpenUrl',
  'continue_conversation': 'ToAssistant',
};

/// Whether [result] can read the props of an element, which have the `type`
/// that a component got. It reads them with the member `props`, with a string
/// that has that word, or with a computed key: an index that is not a literal,
/// or an argument that is not a literal for a param that takes the name of a
/// field.
bool _readsProps(ParseResult result, CompiledSchema schema) {
  var reads = false;
  void visit(Ast node) {
    switch (node) {
      case StrNode(:final value):
        reads |= value.contains('props');
      case MemberNode(:final field):
        reads |= field == 'props';
      case IndexNode(:final index):
        reads |= !literalValue(index).found;
      case CompNode(:final name, :final args):
        final params = schema.calls[name]?.params ?? const <ParamDef>[];
        for (final (i, param) in params.take(args.length).indexed) {
          reads |=
              _fieldParam.hasMatch(param.name) && !literalValue(args[i]).found;
        }
      default:
    }
  }

  void walk(Object? value) {
    switch (value) {
      case Ast():
        walkAst(value, visit);
      case String():
        reads |= value.contains('props');
      case ElementNode(:final props):
        props.values.forEach(walk);
      case List():
        value.forEach(walk);
      case Map():
        value.values.forEach(walk);
    }
  }

  walk(result.root);
  walk(result.rootExpression);
  walk(result.stateDeclarations);
  for (final query in result.queryStatements) {
    walk([query.toolAst, query.argsAst, query.defaultsAst, query.refreshAst]);
  }
  for (final mutation in result.mutationStatements) {
    walk([mutation.toolAst, mutation.argsAst]);
  }
  return reads;
}

/// The params that take the name of a field: `field`, `rowKey`, `setField`.
final _fieldParam = RegExp('(field|key)\$', caseSensitive: false);

final class _Walk {
  _Walk(this.policy, this.schema, this.issues, {this.readsProps = true});

  final ValidationPolicy policy;
  final CompiledSchema schema;
  final List<ValidationIssue> issues;

  /// Whether the program can read the props of an element.
  final bool readsProps;

  /// False in what a Query or Mutation sends: the host's tool gets it, and what
  /// comes back is data that only the session sees.
  var _checksObjects = true;
  int nodes = 0;
  int depth = 0;
  var _deep = false;

  void element(ElementNode el, String id, String path, int level) {
    final sid = el.statementId ?? id;
    final base = el.statementId != null ? '' : path; // paths are per statement
    _component(el.typeName, sid, base, level);
    for (final MapEntry(:key, :value) in el.props.entries) {
      if (key == 'type') {
        _type(value, sid, '$base/$key', el.typeName, prop: true);
      }
      this.value(value, sid, '$base/$key', level, el.typeName);
    }
  }

  void query(QueryStatementInfo query) {
    for (final (name, ast) in [
      ('tool', query.toolAst),
      ('args', query.argsAst),
      ('defaults', query.defaultsAst),
      ('refresh', query.refreshAst),
    ]) {
      if (ast != null) {
        _checksObjects = name == 'defaults';
        this.ast(ast, query.statementId, '/$name', 0, null);
        _checksObjects = true;
      }
    }
  }

  void mutation(MutationStatementInfo mutation) {
    for (final (name, ast) in [
      ('tool', mutation.toolAst),
      ('args', mutation.argsAst),
    ]) {
      if (ast != null) {
        _checksObjects = false;
        this.ast(ast, mutation.statementId, '/$name', 0, null);
        _checksObjects = true;
      }
    }
  }

  /// The `type` fields and cut-off saved actions of saved state, which is JSON.
  void saved(Object? v, String path) {
    switch (v) {
      case List():
        for (var i = 0; i < v.length; i++) {
          saved(v[i], '$path/$i');
        }
      case Map():
        if (v.containsKey('type')) _type(v['type'], 'context', path, null);
        if (v[actionStateKey] case final Map actions) {
          _savedActions(actions, '$path/$actionStateKey');
        }
        for (final e in v.entries) {
          saved(e.value, '$path/${e.key}');
        }
    }
  }

  void _savedActions(Map<Object?, Object?> actions, String path) {
    final allowed = policy.allowedActions;
    if (allowed == null) return;
    for (final MapEntry(:key, :value) in actions.entries) {
      if (value is! Map) continue;
      final phase = value['phase'];
      if (phase != 'pending' && phase != 'unknown') continue;
      final attempt = value['attempt'];
      if (attempt is! num || !attempt.isFinite || attempt < 0) continue;
      final name = value['name'] is String ? value['name'] as String : '';
      if (!allowed.contains(name)) {
        issues.add(
          ValidationIssue(
            code: 'action-not-allowed',
            message: 'Action @$name is not allowed',
            statementId: 'context',
            path: '$path/$key',
          ),
        );
      }
    }
  }

  void _component(String name, String sid, String path, int level) {
    nodes++;
    if (level > depth) depth = level;
    final max = policy.maxDepth;
    if (max == null || level <= max || _deep) return;
    _deep = true;
    issues.add(
      ValidationIssue(
        code: 'too-deep',
        message: 'Component $name is nested $level deep; the limit is $max',
        statementId: sid,
        component: name,
        path: path.isEmpty ? null : path,
      ),
    );
  }

  void value(Object? v, String sid, String path, int level, String? component) {
    switch (v) {
      case ElementNode():
        element(v, sid, path, level + 1);
      case String():
        _string(v, sid, path, component);
      case List():
        for (var i = 0; i < v.length; i++) {
          value(v[i], sid, '$path/$i', level, component);
        }
      case Map():
        if (v.containsKey('type')) _type(v['type'], sid, path, component);
        for (final e in v.entries) {
          value(e.value, sid, '$path/${e.key}', level, component);
        }
      case Ast():
        ast(v, sid, path, level, component);
    }
  }

  void ast(Ast node, String sid, String path, int level, String? component) {
    void walk(Ast a) => ast(a, sid, path, level, component);
    switch (node) {
      case StrNode(:final value):
        _string(value, sid, path, component);
      case CompNode(:final name, :final args):
        final allowed = policy.allowedActions;
        final def = schema.calls[name];
        final isAction =
            _steps.contains(name) ||
            (def != null && def.kind == CallKind.action && !def.builtin);
        if (isAction && allowed != null && !allowed.contains(name)) {
          issues.add(
            ValidationIssue(
              code: 'action-not-allowed',
              message: 'Action @$name is not allowed',
              statementId: sid,
              component: component,
              path: path.isEmpty ? null : path,
            ),
          );
        }
        if (!node.isAtCall && schema.components.containsKey(name)) {
          _component(name, sid, path, level + 1);
          _typeArgs(node, sid, path, name);
          for (final a in args) {
            ast(a, sid, path, level + 1, name);
          }
        } else {
          _typeArgs(node, sid, path, component);
          args.forEach(walk);
        }
      case ArrNode(:final elements):
        elements.forEach(walk);
      case ObjNode(:final entries):
        final type = entries.where((entry) => entry.$1 == 'type').lastOrNull;
        if (type != null) _type(type.$2, sid, path, component);
        for (final (_, v) in entries) {
          walk(v);
        }
      case BinOpNode(:final left, :final right):
        walk(left);
        walk(right);
      case UnaryOpNode(:final operand):
        walk(operand);
      case TernaryNode(:final condition, :final then, :final otherwise):
        walk(condition);
        walk(then);
        walk(otherwise);
      case MemberNode(:final object):
        walk(object);
      case IndexNode(:final object, :final index):
        walk(object);
        walk(index);
      case AssignNode(:final value):
        walk(value);
      default:
    }
  }

  /// Reports a `type` field that names a step outside
  /// [ValidationPolicy.allowedActions], or that is computed: any object can end
  /// up where a control takes its action, so it does not matter where this one
  /// is, and a program has too many ways to build a name. The [prop] of a
  /// component is in no object until the program reads the props of an element.
  void _type(
    Object? type,
    String sid,
    String path,
    String? component, {
    bool prop = false,
  }) {
    final allowed = policy.allowedActions;
    if (allowed == null || !_checksObjects) return;
    final refused = {
      for (final MapEntry(:key, :value) in _stepTypes.entries)
        if (!allowed.contains(value)) key: value,
    };
    if (refused.isEmpty) return;
    final message = _refusal(type, refused, computed: !prop || readsProps);
    if (message == null) return;
    issues.add(
      ValidationIssue(
        code: 'action-not-allowed',
        message: message,
        statementId: sid,
        component: component,
        path: path.isEmpty ? null : path,
      ),
    );
  }

  /// Why [type] is not a fine `type` field, or null when it is one: a string
  /// that is no step of [refused], a number, a boolean, null, or a ternary
  /// whose two results are fine. Anything else is refused when [computed].
  String? _refusal(
    Object? type,
    Map<String, String> refused, {
    required bool computed,
  }) {
    if (type is TernaryNode) {
      return _refusal(type.then, refused, computed: computed) ??
          _refusal(type.otherwise, refused, computed: computed);
    }
    final literal = type is Ast
        ? literalValue(type)
        : (found: true, value: type);
    switch (literal.value) {
      case final String word when literal.found:
        final action = refused[word];
        return action == null ? null : 'Action @$action is not allowed';
      case num() || bool() || null when literal.found:
        return null;
      default:
        return computed
            ? 'A computed "type" can be an action that is not allowed: '
                  '${refused.values.map((name) => '@$name').join(', ')}'
            : null;
    }
  }

  /// The `type` fields that a call sets: the argument of a param with that
  /// name, which can be read back from the props of an element or the params of
  /// an action, and the value of `@Update(list, field, value, "type", ...)`,
  /// also when the name of that field is computed.
  void _typeArgs(CompNode call, String sid, String path, String? component) {
    final args = call.args;
    final props = call.isAtCall ? null : schema.components[call.name];
    final params =
        props ?? schema.calls[call.name]?.params ?? const <ParamDef>[];
    for (final (i, param) in params.take(args.length).indexed) {
      if (param.name == 'type') {
        _type(args[i], sid, path, component, prop: props != null);
      }
      if (param.name == 'setField' && i + 1 < args.length) {
        final field = literalValue(args[i]);
        if (!field.found || field.value == 'type') {
          _type(args[i + 1], sid, path, component);
        }
      }
    }
  }

  void _string(String s, String sid, String path, String? component) {
    final max = policy.maxStringLength;
    if (max == null || s.length <= max) return;
    issues.add(
      ValidationIssue(
        code: 'string-too-long',
        message: 'A string of ${s.length} characters is over the limit of $max',
        statementId: sid,
        component: component,
        path: path.isEmpty ? null : path,
      ),
    );
  }
}
