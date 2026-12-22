import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:test/test.dart';

final class _Spec implements ComponentSpec {
  const _Spec(this.typeName, this.props);
  @override
  final String typeName;
  @override
  String get description => '';
  @override
  final Map<String, Schema> props;
}

final _library = OpenUiLibrary(
  root: _Spec('Out', {'value': S.any()}),
  components: [
    _Spec('Out', {'value': S.any()}),
  ],
);

/// About 20 KB: a few `$state` declarations and rows of text and numbers.
String _answer() {
  final out = StringBuffer()
    ..writeln(r'$filter = "all"')
    ..writeln(r'$page = 1');
  final rows = <String>[];
  for (var i = 0; out.length < 20000; i++) {
    rows.add('row$i');
    out.writeln(
      'row$i = Out(["Payment $i", "Paid to a merchant for order $i, '
      'settled to the account ending 0$i after review", ${i * 125}, '
      r'$filter, $page, {status: "settled", note: "row '
      '$i'
      r'"}])',
    );
  }
  out.write('root = Out([${rows.join(', ')}])');
  return out.toString();
}

/// How long this machine takes for fixed string work that does not touch the
/// engine: splitting [text] into words 150 times.
Duration _machineCost(String text) {
  final word = RegExp(r'\w+|\S');
  final watch = Stopwatch()..start();
  var words = 0;
  for (var i = 0; i < 150; i++) {
    words += [for (final m in word.allMatches(text)) m[0]!].length;
  }
  expect(words, isPositive);
  return watch.elapsed;
}

void main() {
  test(
    'a 20 KB answer streamed one character at a time is not re-read per delta',
    () {
      final text = _answer();
      expect(text.length, greaterThan(20000));
      final answers = OpenUiAnswers(library: _library);
      addTearDown(answers.dispose);

      final before = _machineCost(text);
      final watch = Stopwatch()..start();
      for (var i = 0; i < text.length; i++) {
        answers.append('m1', text[i]);
      }
      answers.finish('m1');
      watch.stop();
      final machine = before + _machineCost(text);

      // The stream costs about 10 times the fixed work. Re-parsing and
      // re-stringifying the whole text on every delta cost over 40 times.
      expect(watch.elapsedMicroseconds / machine.inMicroseconds, lessThan(20));

      expect(answers.sessionOf('m1')!.errors, isEmpty);
      expect(answers.sessionOf('m1')!.state, {r'$filter': 'all', r'$page': 1});
    },
    testOn: 'vm',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
