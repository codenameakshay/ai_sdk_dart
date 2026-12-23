import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/live_test.dart';
import 'package:showcase/theme.dart';
import 'package:showcase/trips.dart';

import 'support.dart';

/// The app's files, read without waiting.
class _Files extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => SynchronousFuture(
    ByteData.sublistView(File('$appFolder/$key').readAsBytesSync()),
  );

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      SynchronousFuture(File('$appFolder/$key').readAsStringSync());
}

void main() {
  late LiveTest liveTest;
  setUpAll(() async => liveTest = await LiveTest.load(_Files()));

  test('has 50 questions with two answers each', () async {
    expect(liveTest.questions, hasLength(50));
    for (final question in liveTest.questions) {
      for (final model in TripModel.values) {
        final answer = await liveTest.answer(question, model);
        expect(answer.text, isNotEmpty);
        expect(answer.modelId, startsWith(model.name));
      }
    }
    expect(liveTest.passed(TripModel.claude), 50);
    expect(liveTest.passed(TripModel.gemini), 31);
  });

  test('spreads the text between the two measured times', () {
    final answer = TestAnswer.fromJson(
      jsonEncode({
        'model': 'm',
        'text': '0123456789',
        'firstTextMs': 1000,
        'totalMs': 2000,
      }),
    );
    expect(answer.at(const Duration(milliseconds: 999)), '');
    expect(answer.at(const Duration(milliseconds: 1500)), '01234');
    expect(answer.at(const Duration(milliseconds: 2000)), '0123456789');
  });

  testWidgets('opens from the empty page, and plays a bad answer', (
    tester,
  ) async {
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, assets: _Files());
    await tester.tapText('More questions');
    expect(
      find.text('Claude passed every check of the test in 50 of 50.'),
      findsOneWidget,
    );
    await tester.tapText('Gemini');
    expect(
      find.text('Gemini passed every check of the test in 31 of 50.'),
      findsOneWidget,
    );

    final bad = liveTest.questions.firstWhere(
      (question) =>
          liveTest.failedChecks(question, TripModel.gemini).isNotEmpty,
    );
    await tester.scrollUntilVisible(
      find.text(bad.text),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.settle();
    await tester.tapText(bad.text);
    await tester.tapText('Show it now');
    expect(find.textContaining('the only try'), findsOneWidget);
    expect(find.textContaining('It failed: '), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  for (final (window, size) in [
    ('phone', const Size(390, 844)),
    ('desktop', const Size(1280, 800)),
  ]) {
    testWidgets('every answer draws on a $window', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final broken = <String>[];
      for (final question in liveTest.questions) {
        for (final model in TripModel.values) {
          final answer = await liveTest.answer(question, model);
          final answers = OpenUiAnswers(library: intelligentUi)
            ..update('a', answer.text, streaming: false);
          await tester.pumpWidget(
            MaterialApp(
              theme: lightTheme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: OpenUiAnswerView(
                    answers: answers,
                    id: 'a',
                    builders: pageBuilders,
                    fallbackServices: pageServices,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          final error = tester.takeException();
          // The live test drew the answers too, and says which ones broke.
          final isKnown = liveTest
              .failedChecks(question, model)
              .contains('Draws on a $window');
          if (error != null && !isKnown) {
            broken.add('${model.name}-${question.id}: $error');
          }
          await tester.pumpWidget(const SizedBox());
          answers.dispose();
        }
      }
      expect(broken, isEmpty);
    });
  }
}
