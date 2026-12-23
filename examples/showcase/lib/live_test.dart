import 'dart:convert';

import 'package:flutter/services.dart';

import 'demo.dart';

/// One question of the live test.
typedef TestQuestion = ({String id, String text});

/// The 50 free questions that each model got once on 23 December 2026, with the
/// package's default instructions. The files in `assets/live_test/raw/` are the
/// unchanged results: no answer was asked for again, left out or edited.
class LiveTest {
  LiveTest._(this._bundle, this.questions, this._failedChecks);

  static const _folder = 'assets/live_test';

  static Future<LiveTest> load(AssetBundle bundle) async {
    final questions = jsonDecode(
      await bundle.loadString('$_folder/questions.json'),
    );
    final failed = jsonDecode(
      await bundle.loadString('$_folder/failed_checks.json'),
    );
    return LiveTest._(bundle, [
      for (final question in questions as List)
        (id: question['id'] as String, text: question['text'] as String),
    ], (failed as Map).cast());
  }

  final AssetBundle _bundle;
  final List<TestQuestion> questions;
  final Map<String, List<dynamic>> _failedChecks;

  /// The checks of the test's script that an answer failed.
  List<String> failedChecks(TestQuestion question, TripModel model) =>
      (_failedChecks['${model.name}-${question.id}'] ?? const []).cast();

  int passed(TripModel model) =>
      questions.where((q) => failedChecks(q, model).isEmpty).length;

  Future<TestAnswer> answer(TestQuestion question, TripModel model) async =>
      TestAnswer.fromJson(
        await _bundle.loadString(
          '$_folder/raw/${model.name}-${question.id}.json',
        ),
      );
}

/// What a model wrote, and when the first and the last word came.
class TestAnswer {
  TestAnswer.fromJson(String source) : this._(jsonDecode(source) as Map);
  TestAnswer._(Map<dynamic, dynamic> json)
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
    return text.substring(0, (text.length * share).floor());
  }
}
