import 'package:ai_sdk_openui/ai_sdk_openui.dart';

/// The library behind `conformance/validator-spec.json`: a bound-only prop at
/// the top level and nested, an action slot, a typed bound-only money prop,
/// a bound-only action param, a restricted action slot (Chip), a component
/// with a `type` param (Field) and a function with a `setField` param (Put).
final class _Out implements ComponentSpec {
  const _Out();
  @override
  String get typeName => 'Out';
  @override
  String get description => 'Shows a value, an amount and an action.';
  @override
  Map<String, Schema> get props => {
    'value': S.any(),
    'amount': S.any().boundOnly().optional(),
    'action': actionSchema.optional(),
    'payment': S.object({'amount': S.any().boundOnly()}).optional(),
    'money': S
        .object({'minor': S.number(), 'currency': S.string()})
        .boundOnly()
        .optional(),
    'choice': S.union([S.string().boundOnly(), S.number()]).optional(),
  };
}

/// A component whose action slot takes only `@ToAssistant` and `@Set`.
final class _Chip implements ComponentSpec {
  const _Chip();
  @override
  String get typeName => 'Chip';
  @override
  String get description => 'A chip with a restricted action.';
  @override
  Map<String, Schema> get props => {
    'label': S.string(),
    'action': S.union([Steps.toAssistant, Steps.set]).optional(),
  };
}

/// A component with a param named `type`.
final class _Field implements ComponentSpec {
  const _Field();
  @override
  String get typeName => 'Field';
  @override
  String get description => 'A field of one type.';
  @override
  Map<String, Schema> get props => {
    'type': S.string(),
    'label': S.string().optional(),
  };
}

final validatorLibrary = OpenUiLibrary(
  root: const _Out(),
  components: const [_Out(), _Chip(), _Field()],
  functions: [
    FunctionSpec(
      'Put',
      description: 'Copy of the rows with setField set to setValue.',
      params: {
        'rows': S.list(S.any()),
        'setField': S.string(),
        'setValue': S.any(),
      },
      returns: S.list(S.any()),
      fn: (a) => [
        for (final row in a['rows']! as List)
          {...row as Map, a['setField']: a['setValue']},
      ],
    ),
  ],
  actions: [
    ActionSpec(
      'Pay',
      description: 'Pays an order.',
      params: {'orderId': S.string().boundOnly()},
    ),
  ],
  id: 'validator-conformance',
);
