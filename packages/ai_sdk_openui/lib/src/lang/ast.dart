import 'dart:convert';

import 'js.dart';

/// The OpenUI Lang 1.0 syntax tree, mirroring lang-core's `ASTNode`.
sealed class Ast implements JsFields {
  const Ast();

  /// lang-core's object for this node, such as `{k: "Num", v: 1}`.
  @override
  Map<String, Object?> get jsFields => switch (this) {
    StrNode(:final value) => {'k': 'Str', 'v': value},
    NumNode(:final value) => {'k': 'Num', 'v': value},
    BoolNode(:final value) => {'k': 'Bool', 'v': value},
    NullNode() => {'k': 'Null'},
    ArrNode(:final elements) => {'k': 'Arr', 'els': elements},
    ObjNode(:final entries) => {
      'k': 'Obj',
      'entries': [
        for (final (k, v) in entries) <Object?>[k, v],
      ],
    },
    CompNode(:final name, :final args, :final mappedProps, :final isAtCall) => {
      'k': 'Comp',
      'name': name,
      'args': args,
      'mappedProps': ?mappedProps,
      if (isAtCall) 'fn': true,
    },
    RefNode(:final name) => {'k': 'Ref', 'n': name},
    StateRefNode(:final name) => {'k': 'StateRef', 'n': name},
    RuntimeRefNode(:final name, :final refType) => {
      'k': 'RuntimeRef',
      'n': name,
      'refType': refType.name,
    },
    BinOpNode(:final op, :final left, :final right) => {
      'k': 'BinOp',
      'op': op,
      'left': left,
      'right': right,
    },
    UnaryOpNode(:final op, :final operand) => {
      'k': 'UnaryOp',
      'op': op,
      'operand': operand,
    },
    TernaryNode(:final condition, :final then, :final otherwise) => {
      'k': 'Ternary',
      'cond': condition,
      'then': then,
      'else': otherwise,
    },
    MemberNode(:final object, :final field) => {
      'k': 'Member',
      'obj': object,
      'field': field,
    },
    IndexNode(:final object, :final index) => {
      'k': 'Index',
      'obj': object,
      'index': index,
    },
    AssignNode(:final target, :final value) => {
      'k': 'Assign',
      'target': target,
      'value': value,
    },
    PlaceholderNode(:final name) => {'k': 'Ph', 'n': name},
    // Port-only: a runtime value spliced into an @Each template.
    ValueNode(:final value) => {'k': 'Value', 'v': value},
  };
}

final class StrNode extends Ast {
  const StrNode(this.value);
  final String value;
}

final class NumNode extends Ast {
  const NumNode(this.value);
  final num value;
}

final class BoolNode extends Ast {
  const BoolNode(this.value);
  final bool value;
}

final class NullNode extends Ast {
  const NullNode();
}

final class ArrNode extends Ast {
  const ArrNode(this.elements);
  final List<Ast> elements;
}

final class ObjNode extends Ast {
  const ObjNode(this.entries);
  final List<(String, Ast)> entries;
}

/// A call: a component, a built-in or library `@function`, an action step,
/// `Action([...])`, `Query` or `Mutation`.
final class CompNode extends Ast {
  CompNode(this.name, this.args, {this.mappedProps, this.isAtCall = false});
  final String name;
  final List<Ast> args;

  /// Positional args named by the schema; filled during materialization.
  Map<String, Ast>? mappedProps;

  /// Written with a leading `@` and not a built-in.
  final bool isAtCall;

  CompNode copyWith({List<Ast>? args, Map<String, Ast>? mappedProps}) =>
      CompNode(
        name,
        args ?? this.args,
        mappedProps: mappedProps ?? this.mappedProps,
        isAtCall: isAtCall,
      );

  /// [jsFields] with the place of the arg for each mapped prop that is one.
  /// It says the same, and it does not double with each call inside a call.
  Map<String, Object?> get fieldsOnce => {
    ...jsFields,
    'mappedProps': ?mappedProps?.map((name, prop) {
      final place = args.indexWhere((arg) => identical(arg, prop));
      return MapEntry(name, place < 0 ? prop : place);
    }),
  };
}

/// A reference to another statement, or an `@Each` loop variable.
final class RefNode extends Ast {
  const RefNode(this.name);
  final String name;
}

final class StateRefNode extends Ast {
  const StateRefNode(this.name);
  final String name;
}

enum RuntimeRefType { query, mutation }

final class RuntimeRefNode extends Ast {
  const RuntimeRefNode(this.name, this.refType);
  final String name;
  final RuntimeRefType refType;
}

final class BinOpNode extends Ast {
  const BinOpNode(this.op, this.left, this.right);
  final String op;
  final Ast left;
  final Ast right;
}

final class UnaryOpNode extends Ast {
  const UnaryOpNode(this.op, this.operand);
  final String op;
  final Ast operand;
}

final class TernaryNode extends Ast {
  const TernaryNode(this.condition, this.then, this.otherwise);
  final Ast condition;
  final Ast then;
  final Ast otherwise;
}

final class MemberNode extends Ast {
  const MemberNode(this.object, this.field);
  final Ast object;
  final String field;
}

final class IndexNode extends Ast {
  const IndexNode(this.object, this.index);
  final Ast object;
  final Ast index;
}

final class AssignNode extends Ast {
  const AssignNode(this.target, this.value);
  final String target;
  final Ast value;
}

/// A placeholder for a reference that did not resolve (yet).
final class PlaceholderNode extends Ast {
  const PlaceholderNode(this.name);
  final String name;
}

/// A runtime value spliced into an `@Each` template that has no literal form (a component, an action, a
/// binding); it evaluates to itself.
final class ValueNode extends Ast {
  const ValueNode(this.value);
  final Object? value;
}

const _astKinds = {
  'Comp', 'Ref', 'StateRef', 'RuntimeRef', 'BinOp', 'UnaryOp', 'Ternary', //
  'Member', 'Index', 'Assign', 'Str', 'Num', 'Bool', 'Null', 'Arr', 'Obj', 'Ph',
};

/// lang-core `isASTNode` for a JSON value: a map with a known `k`.
bool isAstJson(Object? value) => value is Map && _astKinds.contains(value['k']);

/// The node of lang-core's JSON form ([Ast.jsFields] as JSON).
Ast astFromJson(Map<Object?, Object?> json) {
  Ast child(Object? v) => astFromJson(v! as Map);
  List<Ast> children(Object? v) => [for (final e in v! as List) child(e)];
  CompNode call() {
    final args = children(json['args']);
    return CompNode(
      json['name']! as String,
      args,
      // A number is the place of the arg: see [CompNode.fieldsOnce].
      mappedProps: (json['mappedProps'] as Map?)?.map(
        (name, prop) =>
            MapEntry('$name', prop is int ? args[prop] : child(prop)),
      ),
      isAtCall: json['fn'] == true,
    );
  }

  return switch (json['k']) {
    'Str' => StrNode(json['v']! as String),
    'Num' => NumNode(json['v']! as num),
    'Bool' => BoolNode(json['v']! as bool),
    'Null' => const NullNode(),
    'Arr' => ArrNode(children(json['els'])),
    'Obj' => ObjNode([
      for (final e in json['entries']! as List)
        ((e as List)[0]! as String, child(e[1])),
    ]),
    'Comp' => call(),
    'Ref' => RefNode(json['n']! as String),
    'StateRef' => StateRefNode(json['n']! as String),
    'RuntimeRef' => RuntimeRefNode(
      json['n']! as String,
      RuntimeRefType.values.byName(json['refType']! as String),
    ),
    'BinOp' => BinOpNode(
      json['op']! as String,
      child(json['left']),
      child(json['right']),
    ),
    'UnaryOp' => UnaryOpNode(json['op']! as String, child(json['operand'])),
    'Ternary' => TernaryNode(
      child(json['cond']),
      child(json['then']),
      child(json['else']),
    ),
    'Member' => MemberNode(child(json['obj']), json['field']! as String),
    'Index' => IndexNode(child(json['obj']), child(json['index'])),
    'Assign' => AssignNode(json['target']! as String, child(json['value'])),
    'Ph' => PlaceholderNode(json['n']! as String),
    final k => throw ArgumentError.value(k, 'k', 'not an AST node kind'),
  };
}

/// lang-core `isElementNode` for a JSON value.
bool isElementNodeJson(Object? value) =>
    value is Map &&
    value['type'] == 'element' &&
    value['typeName'] is String &&
    value['props'] is Map &&
    value['partial'] is bool;

/// A prop value read back from JSON: elements and AST nodes become nodes.
Object? _fromJsonValue(Object? v) => switch (v) {
  Map() when isElementNodeJson(v) => ElementNode.fromJson(v),
  Map() when isAstJson(v) => astFromJson(v),
  Map() => Js.object([
    for (final MapEntry(:key, :value) in v.entries)
      MapEntry('$key', _fromJsonValue(value)),
  ]),
  List() => [for (final e in v) _fromJsonValue(e)],
  _ => v,
};

bool isRuntimeExpr(Ast node) => switch (node) {
  StateRefNode() ||
  RuntimeRefNode() ||
  BinOpNode() ||
  UnaryOpNode() ||
  TernaryNode() ||
  MemberNode() ||
  IndexNode() ||
  AssignNode() => true,
  _ => false,
};

/// The nodes right below [node], each once: most args of a call are in its
/// `mappedProps` too.
List<Ast> childAsts(Ast node) => switch (node) {
  CompNode(:final args, :final mappedProps?) => [
    ...args,
    for (final prop in mappedProps.values)
      if (!args.any((arg) => identical(arg, prop))) prop,
  ],
  CompNode(:final args) => args,
  ArrNode(:final elements) => elements,
  ObjNode(:final entries) => [for (final (_, value) in entries) value],
  BinOpNode(:final left, :final right) => [left, right],
  UnaryOpNode(:final operand) => [operand],
  TernaryNode(:final condition, :final then, :final otherwise) => [
    condition,
    then,
    otherwise,
  ],
  MemberNode(:final object) => [object],
  IndexNode(:final object, :final index) => [object, index],
  AssignNode(:final value) => [value],
  _ => const [],
};

void walkAst(Ast node, void Function(Ast node) visit) {
  visit(node);
  for (final child in childAsts(node)) {
    walkAst(child, visit);
  }
}

Ast literalAst(Object? value) => switch (value) {
  null => const NullNode(),
  String() => StrNode(value),
  num() => NumNode(value),
  bool() => BoolNode(value),
  List() => ArrNode([for (final v in value) literalAst(v)]),
  Map() => ObjNode([
    for (final MapEntry(:key, value: v) in value.entries)
      ('$key', literalAst(v)),
  ]),
  _ => ValueNode(value),
};

/// The literal value of a node, or `(found: false)` when it is not a literal.
({bool found, Object? value}) literalValue(Ast node) {
  switch (node) {
    case StrNode(:final value):
      return (found: true, value: value);
    case NumNode(:final value):
      return (found: true, value: value);
    case BoolNode(:final value):
      return (found: true, value: value);
    case NullNode():
      return (found: true, value: null);
    case ArrNode(:final elements):
      final out = <Object?>[];
      for (final e in elements) {
        final lit = literalValue(e);
        if (!lit.found) return (found: false, value: null);
        out.add(lit.value);
      }
      return (found: true, value: out);
    case ObjNode(:final entries):
      final out = <MapEntry<String, Object?>>[];
      for (final (k, e) in entries) {
        final lit = literalValue(e);
        if (!lit.found) return (found: false, value: null);
        out.add(MapEntry(k, lit.value));
      }
      return (found: true, value: Js.object(out));
    default:
      return (found: false, value: null);
  }
}

/// The props of an element in which a value is missing because of a limit, and
/// which limit: a control without its action would send its label.
final Expando<Map<String, String>> missingOf = Expando();

/// A component instance after materialization or evaluation.
final class ElementNode implements JsFields {
  ElementNode({
    required this.typeName,
    required this.props,
    required this.partial,
    required this.hasDynamicProps,
    this.statementId,
  });

  /// An element from lang-core's JSON form ([isElementNodeJson]); props that
  /// are element or AST objects become nodes. A missing `hasDynamicProps` is
  /// true, as in lang-core.
  factory ElementNode.fromJson(Map<Object?, Object?> json) {
    if (!isElementNodeJson(json)) {
      throw ArgumentError.value(json, 'json', 'not an ElementNode');
    }
    return ElementNode(
      typeName: json['typeName']! as String,
      props: _fromJsonValue(json['props'])! as Map<String, Object?>,
      partial: json['partial']! as bool,
      hasDynamicProps: json['hasDynamicProps'] != false,
      statementId: json['statementId'] as String?,
    );
  }

  final String typeName;
  final Map<String, Object?> props;
  final bool partial;
  final bool hasDynamicProps;
  String? statementId;

  /// lang-core's `ElementNode` object.
  @override
  Map<String, Object?> get jsFields => {
    'type': 'element',
    'typeName': typeName,
    'props': props,
    'partial': partial,
    'hasDynamicProps': hasDynamicProps,
    'statementId': ?statementId,
  };

  /// lang-core's JSON of this element, as `JSON.stringify` writes it. Its size
  /// doubles with each call inside a call, and no limit of a `ValidationPolicy`
  /// stops that: don't call it for a program that you don't trust.
  Map<String, Object?> toJson() =>
      jsonDecode(Js.stringify(this)) as Map<String, Object?>;

  ElementNode withProps(Map<String, Object?> props) => ElementNode(
    typeName: typeName,
    props: props,
    partial: partial,
    hasDynamicProps: hasDynamicProps,
    statementId: statementId,
  );
}
