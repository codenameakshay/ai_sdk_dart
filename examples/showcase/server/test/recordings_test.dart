import 'dart:convert';
import 'dart:io';

import 'package:showcase_server/answer_checks.dart';
import 'package:showcase_server/prompt.dart';
import 'package:test/test.dart';

const _plans = [
  'first',
  'relaxed-food',
  'relaxed-views',
  'full-food',
  'full-views',
];

/// Pages of Gemini that point to a plan that they don't show. The README names
/// them. Asking again on 25 December 2026 gave no better page.
const _knownFaults = {
  'calendar/first/denied',
  'calendar/full-food/denied',
  'calendar/relaxed-food/denied',
};

void main() {
  // Tests also run from the root of the repository.
  final folder = Directory('../assets/recordings').existsSync()
      ? '../assets/recordings'
      : 'examples/showcase/assets/recordings';
  for (final model in ['claude', 'gemini']) {
    group(model, () {
      final source = File('$folder/$model.json').readAsStringSync();
      final recording = jsonDecode(source) as Map;
      final answers = (recording['answers'] as Map).cast<String, Map>();

      test('answers every question about every plan', () {
        expect(
          answers.keys,
          unorderedEquals([
            'plan',
            for (final plan in _plans) ...[
              if (plan != 'first') 'update/$plan',
              'cost/$plan',
              'calendar/$plan',
              'calendar/$plan/approved',
              'calendar/$plan/denied',
            ],
          ]),
        );
        expect(recording['unanswered'], isEmpty);
      });

      for (final MapEntry(:key, :value) in answers.entries) {
        final text = [
          for (final event in value['events'] as List)
            if ((event as List)[1] case final String text) text,
        ].join();
        // The calendar question is a call without a page.
        if (text.isEmpty) continue;

        test('$key passes the checks and repeats no instruction', () {
          expect(
            pageProblems(key, text),
            model == 'gemini' && _knownFaults.contains(key)
                ? [startsWith('points to a plan that is not on the page')]
                : isEmpty,
          );
          expect(copiedShare(tripInstructions, text), lessThan(0.05));
        });
      }

      test('holds no key, signature or request id', () {
        expect(
          source,
          isNot(
            matches(
              RegExp(
                'sk-ant|AIza|Bearer|req_|toolu_|msg[-_]|"signature"|'
                'providerMetadata|aiSdkServer',
              ),
            ),
          ),
        );
      });
    });
  }
}
