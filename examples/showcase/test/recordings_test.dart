import 'package:flutter_test/flutter_test.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:showcase/demo.dart';

import 'support.dart';

const _plans = [
  'first',
  'relaxed-food',
  'relaxed-views',
  'full-food',
  'full-views',
];

void main() {
  for (final model in TripModel.values) {
    group(model.label, () {
      final texts = recordedTexts(model);

      test('answers every question about every plan', () {
        expect(texts.keys, {
          'plan',
          for (final plan in _plans) ...[
            if (plan != 'first') 'update/$plan',
            'cost/$plan',
            'calendar/$plan',
            'calendar/$plan/approved',
            'calendar/$plan/denied',
          ],
        });
      });

      test('every page is a program without errors', () {
        for (final MapEntry(:key, value: text) in texts.entries) {
          if (_isQuestion(key)) continue;
          final report = intelligentUi.parse(text);
          expect(report.isClean, isTrue, reason: '$key: ${report.errors}');
        }
      });

      test('a plan has a map, a table and a form', () {
        for (final MapEntry(:key, value: text) in texts.entries) {
          if (key != 'plan' && !key.startsWith('update/')) continue;
          expect(
            text,
            allOf(contains('Map('), contains('Table('), contains('Form(')),
            reason: key,
          );
        }
      });

      test('the costs add up at every position of the sliders', () {
        for (final MapEntry(:key, value: text) in texts.entries) {
          if (!key.startsWith('cost/')) continue;
          final totals = <(int, int), num>{};
          for (var people = 1; people <= 6; people++) {
            for (var nights = 1; nights <= 5; nights++) {
              final reason = '$key, $people travellers, $nights nights';
              final page = _costs(text, people: people, nights: nights);
              expect(page.total, page.chart.reduce(_add), reason: reason);
              expect(page.table, page.chart, reason: reason);
              // "€42 a day each" has to go into its amount a whole number of
              // times.
              for (final (index, unit) in page.units.indexed) {
                expect(page.chart[index] % unit, 0, reason: reason);
              }
              totals[(people, nights)] = page.total;
              for (final less in [
                totals[(people - 1, nights)],
                totals[(people, nights - 1)],
              ]) {
                expect(page.total, greaterThan(less ?? 0), reason: reason);
              }
            }
          }
        }
      });

      test('holds no key, signature or request id', () {
        expect(
          recordingText(model),
          isNot(
            matches(
              RegExp(
                'sk-ant|AIza|Bearer|req_|toolu_|msg-|signature|providerMetadata|'
                'aiSdkServer',
              ),
            ),
          ),
        );
      });
    });
  }
}

/// Whether the answer is the calendar question, which has no page.
bool _isQuestion(String key) =>
    key.startsWith('calendar/') && key.split('/').length == 2;

num _add(num a, num b) => a + b;

/// The numbers that a cost page shows with the sliders at [people] and
/// [nights].
({int total, List<num> chart, List<num> table, List<num> units}) _costs(
  String program, {
  required int people,
  required int nights,
}) {
  final session = OpenUiSession(
    intelligentUi,
    initialState: {r'$people': people, r'$nights': nights},
  )..update(program, streaming: false);
  addTearDown(session.dispose);
  final elements = <OpenUiElement>[];
  void collect(OpenUiElement element) {
    elements.add(element);
    element.props.elements('children').forEach(collect);
  }

  collect(session.root!);
  OpenUiElement only(String type) =>
      elements.singleWhere((element) => element.typeName == type);
  final rows = only('Table').props.list('rows').cast<List<Object?>>();
  return (
    total: elements
        .where((element) => element.typeName == 'Title')
        .map((element) => element.props.string('text')!)
        .where((text) => text.startsWith('€'))
        .map(_euros)
        .single
        .toInt(),
    chart: [
      for (final row in only('Chart').props.list('data'))
        (row! as Map)['amount'] as num,
    ],
    table: [for (final row in rows) _euros('${row.last}')],
    units: [for (final row in rows) _euros('${row[1]}')],
  );
}

/// The amount in "€1,234" or "€42 a day each".
num _euros(String text) =>
    num.parse(RegExp(r'€([\d,]+)').firstMatch(text)![1]!.replaceAll(',', ''));
