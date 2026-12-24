import 'dart:async';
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
import 'package:showcase/live_test_page.dart';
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

/// The app's files, with [program] as the answer to every question.
class _OneAnswer extends _Files {
  _OneAnswer(this.program, {this.failedChecks = const {}});
  final String program;
  final Map<String, List<String>> failedChecks;

  @override
  Future<String> loadString(String key, {bool cache = true}) {
    if (key.endsWith('failed_checks.json')) {
      return SynchronousFuture(jsonEncode(failedChecks));
    }
    if (!key.contains('/raw/')) return super.loadString(key, cache: cache);
    return SynchronousFuture(
      jsonEncode({
        'model': 'm',
        'text': program,
        'firstTextMs': 1,
        'totalMs': 1000,
      }),
    );
  }
}

/// The app's files over a network that is slow, or that is down at first.
class _Network extends _Files {
  /// Lets every waiting file arrive.
  Completer<void>? delay;
  var isDown = false;

  @override
  Future<ByteData> load(String key) async {
    await delay?.future;
    if (isDown) throw FlutterError('$key did not load');
    return super.load(key);
  }

  // The cache of the app's own bundle, which also keeps failures.
  @override
  Future<String> loadString(String key, {bool cache = true}) => cache
      ? _cache.putIfAbsent(key, () => loadString(key, cache: false))
      : load(key).then((data) => utf8.decode(Uint8List.sublistView(data)));
  final _cache = <String, Future<String>>{};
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
  });

  test('spreads the text between the two measured times', () {
    final answer = TestAnswer.fromJson(const {
      'model': 'm',
      'text': '0123456789',
      'firstTextMs': 1000,
      'totalMs': 2000,
    });
    expect(answer.at(const Duration(milliseconds: 999)), '');
    expect(answer.at(const Duration(milliseconds: 1500)), '01234');
    expect(answer.at(const Duration(milliseconds: 2000)), '0123456789');
  });

  test('never shows half an emoji', () {
    final answer = TestAnswer.fromJson(const {
      'model': 'm',
      'text': 'a🎉b',
      'firstTextMs': 0,
      'totalMs': 4,
    });
    expect(
      [for (var ms = 0; ms <= 4; ms++) answer.at(Duration(milliseconds: ms))],
      ['', 'a', 'a', 'a🎉', 'a🎉b'],
    );
  });

  testWidgets('a model that is chosen again while it loads plays once', (
    tester,
  ) async {
    final network = _Network();
    final test = (await tester.runAsync(() => LiveTest.load(network)))!;
    network.delay = Completer();
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: TestAnswerPage(
          test: test,
          question: test.questions.first,
          model: TripModel.claude,
        ),
      ),
    );
    await tester.tap(find.text('Gemini'));
    await tester.pump();
    await tester.tap(find.text('Claude').last);
    await tester.pump();
    network.delay!.complete();
    await tester.settle();
    await tester.tapText('Show it now');
    final answer = await liveTest.answer(
      test.questions.first,
      TripModel.claude,
    );
    expect(find.textContaining('${answer.modelId}, the only try'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a screen reader hears that a page is complete while its end is '
      'below the screen', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view
      ..physicalSize = const Size(390, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final question = liveTest.questions.first;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: TestAnswerPage(
          test: liveTest,
          question: question,
          model: TripModel.claude,
        ),
      ),
    );
    await tester.settle();
    final heard = tester.countAnnouncements('The page is complete.');
    final answer = await liveTest.answer(question, TripModel.claude);
    await tester.pump(answer.total);
    await tester.settle();
    expect(find.textContaining('the only try').hitTestable(), findsNothing);
    expect(heard(), 1);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testWidgets('files that do not load can be loaded again', (tester) async {
    final network = _Network()..isDown = true;
    final trips = recordedTrips();
    await tester.pumpShowcase(trips, assets: network);
    await tester.tapText('More questions');
    expect(find.textContaining('did not load'), findsOneWidget);
    network.isDown = false;
    await tester.tapText('Try again');
    expect(find.textContaining('did not load'), findsNothing);

    network.isDown = true;
    await tester.tapText(liveTest.questions.first.text);
    expect(find.textContaining('did not load'), findsOneWidget);
    network.isDown = false;
    await tester.tapText('Try again');
    expect(find.textContaining('did not load'), findsNothing);
    await tester.tapText('Show it now');
    expect(find.textContaining('the only try'), findsOneWidget);
    await tester.closeShowcase(trips);
  });

  testWidgets('says what a page lacks here, and that it uses the date', (
    tester,
  ) async {
    for (final (part, note) in [
      ('Text("Plain")', null),
      ('SearchImage("a cat")', 'It also has photos'),
      ('Image("https://example.com/a.png", "A cat")', 'It also has photos'),
      ('Math("a^2")', 'It also has formulas'),
      ('YouTube("dQw4w9WgXcQ")', 'It also has videos'),
      ('HtmlView("<p>Hi</p>")', 'It also has web pages'),
      ('Text(@Today())', "It uses today's date"),
      ('Text(@Now())', "It uses today's date"),
    ]) {
      final test = await LiveTest.load(_OneAnswer('root = Col([$part])'));
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          home: TestAnswerPage(
            key: ValueKey(part),
            test: test,
            question: test.questions.first,
            model: TripModel.claude,
          ),
        ),
      );
      await tester.pump();
      await tester.tapText('Show it now');
      final notes = find.textContaining(RegExp('It also has|It uses'));
      expect(notes, note == null ? findsNothing : findsOneWidget, reason: part);
      if (note != null) expect(find.textContaining(note), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opens from the empty page, and plays a bad answer', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final trips = recordedTrips();
    final question = liveTest.questions.first;
    await tester.pumpShowcase(
      trips,
      assets: _OneAnswer(
        'root = Col([Text("Plain")])',
        failedChecks: {
          'gemini-${question.id}': ['References', 'Values exist'],
        },
      ),
    );
    int level(String title) => tester
        .getSemantics(
          find.descendant(of: find.byType(AppBar), matching: find.text(title)),
        )
        .headingLevel;
    // There were two runs, so not "once each".
    expect(
      find.text('50 other questions to both models. Nothing was picked.'),
      findsOneWidget,
    );
    await tester.tapText('More questions');
    expect(level('More questions'), 1);
    expect(
      find.text(
        'Claude: 50 of 50 passed the automatic checks. In the first run, 50 did.',
      ),
      findsOneWidget,
    );
    await tester.tapText('Gemini');
    expect(
      find.text(
        'Gemini: 49 of 50 passed the automatic checks. In the first run, 29 did.',
      ),
      findsOneWidget,
    );

    await tester.tapText(question.text);
    expect(level('Gemini'), 1);
    final heard = tester.countAnnouncements('The page is complete.');
    await tester.tapText('Show it now');
    expect(
      find.textContaining(
        'It failed these automatic checks: “References”, “Values exist”.',
      ),
      findsOneWidget,
    );
    expect(heard(), 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.peekAtProgram();
    expect(heard(), 1);
    await tester.closeShowcase(trips);
    semantics.dispose();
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
