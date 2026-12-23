import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import '../tool/record.dart';
import 'good_pages.dart';

const _calendar = {
  'events': [
    {'day': 'Sunday', 'time': '11:00', 'title': 'Wall'},
  ],
};

/// Gives a good answer to every question about the first plan, and a bad one to
/// the form.
class _FakeModel extends LanguageModelV4 {
  _FakeModel(this.file, {this.refusesCalendar = false});
  final File file;
  final bool refusesCalendar;

  /// The keys of the answers in [file] at the time of each question.
  final saved = <String, Set<String>>{};

  @override
  String get modelId => 'fake';
  @override
  String get provider => 'fake';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnsupportedError('stream only');

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final last = options.prompt.messages.last.content.last;
    // The result of the calendar is not text.
    final prompt = last is LanguageModelV4TextPart ? last.text : '';
    saved[parseMessage(prompt).content] = file.existsSync()
        ? _read(file, 'answers').keys.toSet()
        : const {};
    return LanguageModelV4StreamResult(
      stream: Stream.fromIterable(_answer(prompt)),
    );
  }

  List<LanguageModelV4StreamPart> _answer(String prompt) {
    if (prompt.contains('calendar') && !refusesCalendar) {
      return const [
        StreamPartToolCall(
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: 'toolu_1',
            toolName: 'add_to_calendar',
            input: _calendar,
          ),
        ),
        StreamPartFinish(finishReason: LanguageModelV4FinishReason.toolCalls),
      ];
    }
    final page = switch (parseMessage(prompt).content) {
      'What will it cost?' => costPage,
      'Update my plan' => 'No.',
      _ => planPage,
    };
    return [
      const StreamPartTextStart(id: 't'),
      StreamPartTextDelta(id: 't', delta: page),
      const StreamPartTextEnd(id: 't'),
      const StreamPartFinish(finishReason: LanguageModelV4FinishReason.stop),
    ];
  }
}

Map<String, dynamic> _read(File file, String part) =>
    (jsonDecode(file.readAsStringSync()) as Map)[part] as Map<String, dynamic>;

const _plans = ['relaxed-food', 'relaxed-views', 'full-food', 'full-views'];

void main() {
  late Directory folder;
  late File file;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('record');
    file = File('${folder.path}/claude.json');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Runs the recorder as a new process would, and returns what it asked.
  Future<(int, Map<String, Set<String>>)> run(
    List<String> args, {
    bool refusesCalendar = false,
  }) {
    final (path, uri) = (file.path, folder.uri);
    return Isolate.run(() async {
      final model = _FakeModel(File(path), refusesCalendar: refusesCalendar);
      final code = await record(['claude', ...args], {'claude': model}, uri);
      return (code, model.saved);
    });
  }

  void write({
    required Set<String> answers,
    Map<String, List<String>> unanswered = const {},
  }) => file.writeAsStringSync(
    jsonEncode({
      'model': 'fake',
      'answers': {
        for (final key in answers)
          key: {
            'recordedOn': '2026-01-01',
            'refused': ['old'],
            'slips': <String>[],
            'events': [
              if (key.startsWith('calendar') && key.split('/').length == 2)
                [
                  0,
                  {'type': 'tool-input-available', 'input': _calendar},
                ]
              else
                [0, planPage],
            ],
          },
      },
      'unanswered': unanswered,
    }),
  );

  Set<String> about(String plan) => {
    'cost/$plan',
    'calendar/$plan',
    'calendar/$plan/approved',
    'calendar/$plan/denied',
  };
  final all = {
    'plan',
    ...about('first'),
    for (final plan in _plans) ...{'update/$plan', ...about(plan)},
  };

  test(
    'records every answer about a good plan, and why others failed',
    () async {
      final (code, saved) = await run([]);
      expect(code, 1);
      expect(
        _read(file, 'answers').keys,
        unorderedEquals({'plan', ...about('first')}),
      );
      final unanswered = _read(file, 'unanswered');
      expect(
        unanswered.keys,
        unorderedEquals([for (final plan in _plans) 'update/$plan']),
      );
      expect(unanswered.values, everyElement(hasLength(3)));
      // A crash from here on would keep the plan.
      expect(saved['What will it cost?'], contains('plan'));
      expect(file.readAsStringSync(), isNot(contains('toolu_')));
    },
  );

  test('"missing" asks nothing when every answer is there', () async {
    write(answers: all);
    final before = file.readAsStringSync();
    final (code, saved) = await run(['missing']);
    expect(code, 0);
    expect(saved, isEmpty);
    expect(file.readAsStringSync(), before);
  });

  test('"missing" asks for the calendar again when the answer to a No is '
      'missing, and goes on counting', () async {
    write(
      answers: all.difference({'calendar/first/denied'}),
      unanswered: {
        'calendar/first/denied': ['1', '2', '3'],
      },
    );
    final (code, _) = await run(['missing']);
    expect(code, 0);
    expect(_read(file, 'answers')['calendar/first/denied']['refused'], [
      '1',
      '2',
      '3',
    ]);
    expect(_read(file, 'unanswered'), isEmpty);
    // The good answer to a Yes was not asked for again.
    expect(
      _read(file, 'answers')['calendar/first/approved']['recordedOn'],
      '2026-01-01',
    );
  });

  test('asks for both answers again when the events are others', () async {
    write(answers: all.difference({'calendar/first/denied'}));
    file.writeAsStringSync(
      file.readAsStringSync().replaceAll('Wall', 'Bridge'),
    );
    final (code, _) = await run(['missing']);
    expect(code, 0);
    expect(
      _read(file, 'answers')['calendar/first/approved']['recordedOn'],
      isNot('2026-01-01'),
    );
  });

  test('keeps the calendar question and its good answer when the model does '
      'not ask it again', () async {
    write(answers: all.difference({'calendar/first/denied'}));
    final (code, _) = await run(['missing'], refusesCalendar: true);
    expect(code, 1);
    expect(
      _read(file, 'answers').keys,
      unorderedEquals(all.difference({'calendar/first/denied'})),
    );
  });

  test('a named answer leaves the others and their counts alone', () async {
    write(
      answers: all.difference({'update/full-food', ...about('full-food')}),
      unanswered: {
        'update/full-food': ['1', '2', '3'],
      },
    );
    await run(['cost/first']);
    expect(_read(file, 'unanswered'), {
      'update/full-food': ['1', '2', '3'],
    });
    final answers = _read(file, 'answers');
    expect(answers['cost/first']['refused'], isEmpty);
    expect(answers['cost/full-views']['refused'], ['old']);
  });

  test('asks for the calendar question before its two answers', () async {
    write(answers: all);
    await run(['calendar/first/denied']);
    final answers = _read(file, 'answers');
    expect(answers.keys, unorderedEquals(all));
    for (final key in about('first').skip(1)) {
      expect(answers[key]['refused'], isEmpty, reason: key);
    }
  });

  test('asks for the plan when the answer has none to build on', () async {
    final (code, saved) = await run(['--out=${file.path}', 'cost/first']);
    expect(code, 0);
    expect(saved.keys, ['Plan a weekend in Porto', 'What will it cost?']);
    expect(_read(file, 'answers').keys, ['cost/first', 'plan']);
  });

  test('refuses an option that it does not know', () async {
    final (code, saved) = await run(['--missing']);
    expect(code, 64);
    expect(saved, isEmpty);
  });
}
