import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';
import 'package:test/test.dart';

/// What the page shows for [expression].
Object? _shown(String expression, [String rest = '']) {
  final session = OpenUiSession(intelligentUi)
    ..update('root = Text($expression + "")\n$rest', streaming: false);
  addTearDown(session.dispose);
  expect(session.errors, isEmpty, reason: expression);
  return session.root!.props['text'];
}

void main() {
  test('list functions take their values as separate arguments', () {
    for (final (call, shown) in [
      (r'@Max($nights - 1, 1)', '3'),
      (r'@Min($nights, 2, 3)', '2'),
      ('@Sum(1, 2, 3.5)', '6.5'),
      ('@Avg(2, 4)', '3'),
      ('@Max(-3, -5)', '-3'),
      ('@Count("a", "b")', '2'),
      ('@First("a", "b")', 'a'),
      ('@Last("a", "b")', 'b'),
      // One number is a list of one, and a list among them adds its values.
      ('@Max(7)', '7'),
      ('@Sum(1, rows.n)', '6'),
      // A value that is not there yet counts as 0.
      (r'@Sum($nothing, 2)', '2'),
    ]) {
      expect(
        _shown(call, '\$nights = 4\nrows = [{n: 2}, {n: 3}]'),
        shown,
        reason: call,
      );
    }
  });

  test('a list as the first argument works as before', () {
    for (final (call, shown) in [
      ('@Max([4, 9, 1])', '9'),
      ('@Max([])', '0'),
      ('@Sum([1, 2], 5)', '3'),
      (r'@Sum($nothing)', '0'),
      ('@Sum("text")', '0'),
      ('@Count("text")', '0'),
      ('@Count([1, 2])', '2'),
    ]) {
      expect(_shown(call), shown, reason: call);
    }
  });

  test('a list that is not there yet has no items, whatever follows it', () {
    // The second argument is one too many: lang-core ignores it.
    for (final (call, shown) in [
      ('@Count(rows, "done")', '0'),
      ('@First(rows, "done")', ''),
      ('@Last(rows, "done")', ''),
    ]) {
      expect(_shown(call, 'rows = Query("rows", {})'), shown, reason: call);
    }
  });

  test('works in a loop and in an action', () async {
    final session = OpenUiSession(intelligentUi)
      ..update(
        'root = Col([Text(@Join(@Each([1, 5], "n", @Max(n, 3)), ",")), '
        r'Button("Less", @Set($n, @Max($n - 1, 1)))])'
        '\n'
        r'$n = 1',
        streaming: false,
      );
    addTearDown(session.dispose);
    final parts = session.root!.props.elements('children').toList();
    expect(parts.first.props['text'], '3,5');
    await session.run(
      parts.last.props.action('action'),
      label: 'Less',
      emit: (_) {},
    );
    expect(session.state[r'$n'], 1);
  });
}
