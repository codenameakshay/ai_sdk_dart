import 'dart:convert';

import 'package:flutter/services.dart';

import 'demo.dart';

/// One question of the live test.
typedef TestQuestion = ({String id, String text});

/// The 50 free questions that each model got in two runs, with the package's
/// default instructions. Between them, faults of the package were fixed that the
/// first run had shown. The files in `assets/live_test/raw/` are the unchanged
/// results of the second run: within it, no answer was asked for again, left out
/// or edited.
class LiveTest {
  LiveTest._(this._bundle, this.questions, this._failedChecks, this._firstRun);

  static const _folder = 'assets/live_test';

  static Future<LiveTest> load(AssetBundle bundle) async {
    final questions = await _read(bundle, 'questions.json');
    final failed = await _read(bundle, 'failed_checks.json');
    final firstRun = await _read(bundle, 'first_run.json');
    return LiveTest._(
      bundle,
      [
        for (final question in questions as List)
          (id: question['id'] as String, text: question['text'] as String),
      ],
      (failed as Map).cast(),
      (firstRun as Map).cast(),
    );
  }

  /// Without the cache of [bundle], which would also keep a failed download.
  static Future<Object?> _read(AssetBundle bundle, String file) async =>
      jsonDecode(await bundle.loadString('$_folder/$file', cache: false));

  final AssetBundle _bundle;
  final List<TestQuestion> questions;
  final Map<String, List<dynamic>> _failedChecks;
  final Map<String, int> _firstRun;

  /// The checks of the test's script that an answer failed.
  List<String> failedChecks(TestQuestion question, TripModel model) =>
      (_failedChecks['${model.name}-${question.id}'] ?? const []).cast();

  int passed(TripModel model) =>
      questions.where((q) => failedChecks(q, model).isEmpty).length;

  /// How many answers passed in the first run, which the app does not show. The
  /// two numbers must not be added up: the questions are the same.
  int passedInFirstRun(TripModel model) => _firstRun[model.name]!;

  Future<TestAnswer> answer(TestQuestion question, TripModel model) async =>
      TestAnswer.fromJson(
        await _read(_bundle, 'raw/${model.name}-${question.id}.json') as Map,
      );
}

/// What a model wrote, and when the first and the last word came.
class TestAnswer {
  TestAnswer.fromJson(Map<dynamic, dynamic> json)
    : modelId = json['model'] as String,
      text = json['text'] as String,
      firstText = Duration(milliseconds: json['firstTextMs'] as int),
      total = Duration(milliseconds: json['totalMs'] as int);

  final String modelId;
  final String text;
  final Duration firstText;
  final Duration total;

  /// The part that had arrived after [elapsed].
  ///
  /// The test measured only the two times, so the text between them is spread
  /// evenly.
  String at(Duration elapsed) {
    if (elapsed >= total) return text;
    if (elapsed < firstText) return '';
    final share =
        (elapsed - firstText).inMilliseconds /
        (total - firstText).inMilliseconds;
    final end = (text.length * share).floor();
    // Flutter can't draw the first half of an emoji.
    final isHalf = end > 0 && text.codeUnitAt(end - 1) & 0xfc00 == 0xd800;
    return text.substring(0, isHalf ? end - 1 : end);
  }
}
