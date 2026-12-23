import 'dart:async';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:test/test.dart';

/// A value that a limit makes incomplete must not go out: not from an action,
/// a Query, a Mutation or a label. This is the whole rule as one table: each
/// limit, as the first and as the second one in a program, with everything
/// that sends.
///
/// Two limits are not here. A component that a `$variable` repeats without an
/// end is in no value that is sent: only the page resolves components. And a
/// page over `ValidationPolicy.maxNodes` has no control at all.

final class _Spec implements ComponentSpec {
  const _Spec(this.typeName, this.props);
  @override
  final String typeName;
  @override
  String get description => '';
  @override
  final Map<String, Schema> props;
}

/// What makes a value incomplete.
final class _Limit {
  const _Limit(
    this.statements,
    this.value, {
    required this.reason,
    this.small,
    this.before = '1',
    this.except = const {},
  });

  /// The statements that value [id] needs.
  final String Function(String id) statements;

  /// The same with a value that is complete.
  final String Function(String id)? small;

  /// The expression that is incomplete.
  final String Function(String id) value;

  /// What an error says about value [id].
  final String Function(String id) reason;

  /// What the page shows before everything else.
  final String before;

  /// The senders that have a budget of their own, so that it is complete there.
  final Set<String> except;
}

const _most = 'the answer builds too much text or too many items';

/// A list that doubles [count] times.
String _doubling(String id, int count) => [
  for (var i = 0; i < count; i++) '$id$i = [$id${i + 1}, $id${i + 1}]',
  '$id$count = 1',
].join('\n');

/// [count] statements inside each other.
String _nested(String id, int count) => [
  for (var i = 0; i < count; i++) '$id$i = [$id${i + 1}]',
  '$id$count = 1',
].join('\n');

/// A loop whose rounds each build [text] with a number after it. With the long
/// `$text`, the first 200 rounds use up the budget of a page. A loop inside a
/// loop does that too, but needs millions of rounds and a second for it.
String _rounds(String text) =>
    '@Count(@Each(\$rows, "i", @Count([$text + i])))';

final _limits = <String, _Limit>{
  'a text that is too long': _Limit(
    (id) => '${id}0 = \$text + \$text',
    small: (id) => '${id}0 = "abc"',
    (id) => '${id}0',
    reason: (_) => '1000000 characters',
  ),
  'the budget of the page': _Limit(
    (id) => '${id}0 = ${_rounds(r'$text')}',
    small: (id) => '${id}0 = ${_rounds('"abc"')}',
    (id) => '${id}0',
    reason: (_) => _most,
  ),
  'the budget of all actions': _Limit(
    (id) => '${id}0 = @Count(@Each(\$many, "i", i))',
    small: (id) => '${id}0 = @Count(\$some)',
    (id) => '${id}0',
    before:
        '[Out(${_rounds(r'$text')}), Out(@Each([1, 2, 3, 4], "x", '
        'Out(x, @Pay(${_rounds(r'$text')} + x))))]',
    reason: (_) => _most,
    except: {'a Mutation', 'a Query', 'a step that sets a variable'},
  ),
  'statements that repeat each other': _Limit(
    (id) => _doubling(id, 30),
    small: (id) => _doubling(id, 3),
    (id) => '@Count(${id}0)',
    reason: (id) => 'Statement "${id}0" is left out',
  ),
  'statements inside each other': _Limit(
    (id) => _nested(id, 700),
    small: (id) => _nested(id, 7),
    (id) => '@Count(${id}0)',
    reason: (id) => 'Statement "$id',
  ),
  'a statement with too many brackets': _Limit(
    (id) => '${id}0 = ${'[' * 700}1${']' * 700}',
    small: (id) => '${id}0 = [1]',
    (id) => '@Count(${id}0)',
    reason: (id) => 'Statement "${id}0" is left out',
  ),
  r'a $variable that starts with such a statement': _Limit(
    (id) => '\$$id = ${id}0\n${_doubling(id, 30)}',
    small: (id) => '\$$id = ${id}0\n${_doubling(id, 3)}',
    (id) => '@Count(\$$id)',
    reason: (id) => 'Statement "${id}0" is left out',
  ),
  r'a $variable that starts with a list of such': _Limit(
    (id) => '\$$id = [{n: ${id}0}]\n${_doubling(id, 30)}',
    small: (id) => '\$$id = [{n: ${id}0}]\n${_doubling(id, 3)}',
    (id) => '@Count(\$$id[0].n)',
    reason: (id) => 'Statement "${id}0" is left out',
  ),
  'a calculated default over its limit': _Limit(
    (id) => '\$$id = ${_rounds(r'$text')}',
    small: (id) => '\$$id = ${_rounds('"abc"')}',
    (id) => '\$$id',
    reason: (id) => 'The default of \$$id is too large',
  ),
  'defaults that repeat each other': _Limit(
    (id) => [
      for (var i = 0; i < 40; i++) '\$$id$i = [\$$id${i + 1}, \$$id${i + 1}]',
      '\$${id}40 = [1]',
    ].join('\n'),
    small: (id) => '\$${id}0 = [\$${id}1, \$${id}1]\n\$${id}1 = [1]',
    (id) => '@Count(\$${id}0)',
    reason: (id) => 'The default of \$$id',
  ),
  'a Query that still loads, with such a default': _Limit(
    (id) =>
        '$id = Query("wait", {n: 1}, {n: @Count(${id}0)})\n'
        '${_doubling(id, 30)}',
    small: (id) =>
        '$id = Query("wait", {n: 1}, {n: @Count(${id}0)})\n'
        '${_doubling(id, 3)}',
    (id) => '$id.n',
    reason: (id) => 'Statement "${id}0" is left out',
  ),
  'a Query that is not sent': _Limit(
    (id) => '$id = Query("find", {n: ${_rounds(r'$text')}}, {n: 7})',
    small: (id) => '$id = Query("find", {n: 1}, {n: 7})',
    (id) => '$id.n',
    reason: (_) => _most,
  ),
};

/// Everything that sends, with value `v` or VALUE in it. `sends` is how much
/// goes out when that is complete.
final _senders =
    <String, ({String Function(String v) control, String more, int sends})>{
      'a host action': (control: (v) => 'Out(1, @Pay($v))', more: '', sends: 1),
      'a calculated param': (
        control: (v) => 'Out(1, @Pay("sum " + ($v)))',
        more: '',
        sends: 1,
      ),
      'a message': (
        control: (v) => 'Out(1, @ToAssistant("Pay " + ($v)))',
        more: '',
        sends: 1,
      ),
      'the context of a message': (
        control: (v) => 'Out(1, @ToAssistant("Pay", {sum: $v}))',
        more: '',
        sends: 1,
      ),
      'a link': (
        control: (v) => 'Out(1, @OpenUrl("https://example.com/" + ($v)))',
        more: '',
        sends: 1,
      ),
      'a Mutation': (
        control: (_) => 'Out(1, @Run(change))',
        more: 'change = Mutation("save", {amount: VALUE})',
        sends: 1,
      ),
      'a Query': (
        control: (_) => 'Out(load)',
        more: 'load = Query("save", {amount: VALUE}, {})',
        // And the label of the control.
        sends: 2,
      ),
      'the label of a button': (control: (v) => 'Out($v)', more: '', sends: 1),
      'a part of a label': (
        control: (v) => 'Out("Buy " + ($v))',
        more: '',
        sends: 1,
      ),
      'an action as data': (
        control: (v) =>
            'Out(1, {type: "open_url", url: "https://e.com/" + ($v)})',
        more: '',
        sends: 1,
      ),
      'the params of an action as data': (
        control: (v) => 'Out(1, {type: "other", params: {list: [1, $v]}})',
        more: '',
        sends: 1,
      ),
      'a condition': (
        control: (v) => 'Out(1, ($v) == "no" ? @Pay(1) : @Pay(2))',
        more: '',
        sends: 1,
      ),
      'a condition without another action': (
        control: (v) => 'Out(1, ($v) == "no" ? null : @Pay(2))',
        more: '',
        sends: 1,
      ),
      'a condition that picks a control': (
        control: (v) => '($v) == "no" ? Out(1, @Pay(1)) : Out(2, @Pay(2))',
        more: '',
        sends: 1,
      ),
      'a condition that hides a control': (
        control: (v) => '(($v) != "no") && Out(1, @Pay(1))',
        more: '',
        sends: 1,
      ),
      'an index that picks a control': (
        control: (v) => '[Out(1, @Pay(1)), Out(2)][($v) == "no" ? 1 : 0]',
        more: '',
        sends: 1,
      ),
      'a plan after a complete step': (
        control: (v) => 'Out(1, Action([@Ship(1), @Pay($v)]))',
        more: '',
        sends: 2,
      ),
      'a plan before a complete step': (
        control: (v) => 'Out(1, Action([@Pay($v), @Ship(1)]))',
        more: '',
        sends: 2,
      ),
      'a step that sets a variable': (
        control: (v) => 'Out(1, Action([@Set(\$n, $v), @Ship(1)]))',
        more: '',
        sends: 1,
      ),
      'a loop': (
        control: (v) => '@Each([$v], "i", Out(1, @Pay(i)))',
        more: '',
        sends: 1,
      ),
      'a calculated param in a loop': (
        control: (v) =>
            '@Each([{id: 1, n: $v}], "r", Out(1, @Pay("sum " + r.n)))',
        more: '',
        sends: 1,
      ),
      'a label in a loop': (
        control: (v) => '@Each([{id: 1, n: $v}], "r", Out("Buy " + r.n))',
        more: '',
        sends: 1,
      ),
      'a message in a loop': (
        control: (v) =>
            '@Each([{n: {m: $v}}], "r", Out(1, @ToAssistant("Pay " + r.n.m)))',
        more: '',
        sends: 1,
      ),
      'a step that sets a variable in a loop': (
        control: (v) =>
            '@Each([{n: $v}], "r", Out(1, Action([@Set(\$n, r.n), @Run(keep)])))',
        more: 'keep = Mutation("save", {amount: \$n})',
        sends: 1,
      ),
      'a loop inside a loop': (
        control: (v) =>
            '@Each([{l: [1, $v]}], "r", @Each(r.l, "i", Out(1, @Pay(i))))',
        more: '',
        sends: 1,
      ),
      'a loop over what a function gives': (
        control: (v) =>
            '@Each(@Filter([{k: 1, n: $v}], "k", "==", 1), "r", '
            'Out(1, @Pay(r.n)))',
        more: '',
        sends: 1,
      ),
      'a loop over what a function picks': (
        control: (v) =>
            '@Each([@First(@Sort([{n: $v, id: "a"}, {n: "m", id: "b"}], '
            '"n"))], "r", Out(1, @Pay(r.id)))',
        more: '',
        sends: 1,
      ),
      'a condition in a loop': (
        control: (v) =>
            '@Each([$v], "i", Out(1, i == "no" ? @Pay(1) : @Pay(2)))',
        more: '',
        sends: 1,
      ),
      'the action of an item': (
        control: (v) => 'Out(1, null, [{label: "a", action: @Pay($v)}])',
        more: '',
        sends: 1,
      ),
    };

final _state = {
  r'$many': [for (var i = 0; i < 3000; i++) i],
  r'$rows': [for (var i = 0; i < 300; i++) i],
  r'$some': [1, 2],
  r'$text': 'x' * 600000,
};

/// Lets everything arrive that is on its way. In JavaScript each of the usual 20
/// rounds takes a millisecond. If these were too few, the values that are
/// complete would not go out either.
Future<void> _settle() => pumpEventQueue(times: 3);

/// Runs [program], taps its last control, and gives what was sent since.
Future<({List<Object?> sent, List<String> issues})> _tapLast(
  String program,
) async {
  final sent = <Object?>[];
  final props = {
    'value': S.any(),
    'action': actionSchema.optional(),
    'items': S
        .list(S.object({'label': S.any(), 'action': actionSchema.optional()}))
        .optional(),
  };
  final session = OpenUiSession(
    OpenUiLibrary(
      root: _Spec('Out', props),
      components: [_Spec('Out', props)],
      actions: [
        for (final name in ['Pay', 'Ship'])
          ActionSpec(
            name,
            description: '',
            params: {'amount': S.any()},
            handler: (call) async {
              sent.add((name, call.params));
              return const ActionSuccess();
            },
          ),
      ],
    ),
    // A session reads all of its state, so it gets only what the program uses.
    initialState: {
      for (final MapEntry(:key, :value) in _state.entries)
        if (program.contains(key)) key: value,
    },
    tools: [
      OpenUiTool(
        name: 'save',
        call: (args) async {
          sent.add(('save', args));
          return {'ok': true};
        },
      ),
      OpenUiTool(name: 'find', call: (_) async => {'n': 7}),
      OpenUiTool(name: 'wait', call: (_) => Completer<Object?>().future),
    ],
  )..update(program, streaming: false);
  await _settle();
  final control = session.root!.props.elements('value').last;
  // The one that has what the page shows before everything else.
  if (control.props['value'] == 'first') {
    final issues = session.issues;
    session.dispose();
    return (sent: sent, issues: issues);
  }
  final item = control.props.list('items').firstOrNull as Map?;
  await session.run(
    item == null
        ? control.props.action('action')
        : item['action'] as OpenUiAction?,
    label: 'the label',
    emit: (event) => sent.add((event.type, event.params)),
  );
  await _settle();
  final issues = session.issues;
  session.dispose();
  return (sent: sent, issues: issues);
}

void main() {
  for (final MapEntry(key: name, value: limit) in _limits.entries) {
    group(name, testOn: name.startsWith('the budget') ? 'vm' : null, () {
      for (final MapEntry(key: sender, value: (:control, :more, :sends))
          in _senders.entries) {
        if (limit.except.contains(sender)) continue;
        String program(
          List<String> ids,
          String Function(String id) statements,
        ) {
          final value = limit.value(ids.last);
          return [
            'root = Out([Out(${limit.before}), Out("first"), '
                '${[for (final id in ids.take(ids.length - 1)) 'Out(${limit.value(id)}), '].join()}'
                '${control(value)}])',
            more.replaceFirst('VALUE', value),
            r'$n = 1',
            for (final id in ids) statements(id),
          ].join('\n');
        }

        test('in $sender', () async {
          for (final ids in [
            ['a'],
            ['a', 'b'],
            ['a', 'b', 'c'],
          ]) {
            final (:sent, :issues) = await _tapLast(
              program(ids, limit.statements),
            );
            // Compared as text: two maps are never equal.
            expect('$sent', '[]', reason: 'as number ${ids.length}');
            // Without a control there is no tap, and the page has one error for
            // each limit.
            final id = sender.contains(' a control') ? ids.first : ids.last;
            expect(
              issues,
              contains(contains(limit.reason(id))),
              reason: 'as number ${ids.length}',
            );
            // A model reads them.
            expect(issues.length, lessThan(ids.length + 5));
          }
        });

        // On a page over its own limit, a loop is empty.
        if (sender == 'a loop' && !name.startsWith('the budget')) {
          test('and the other rows of a loop still send', () async {
            final value = limit.value('a');
            final (:sent, issues: _) = await _tapLast(
              [
                'root = Out([Out(${limit.before}), Out("first"), '
                    '@Each([{n: $value}, {n: 2}], "r", '
                    'Out(r.n, @Pay(r.n)))])',
                limit.statements('a'),
              ].join('\n'),
            );
            expect('$sent', '[(Pay, {amount: 2})]');
          });
        }

        test('but a complete one goes out in $sender', () async {
          final (:sent, issues: _) = await _tapLast(
            program(['a', 'b'], limit.small!),
          );
          expect(sent, hasLength(sends));
        });
      }
    });
  }
}
