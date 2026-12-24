import 'dart:async';

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';

import 'announcement.dart';
import 'demo.dart';
import 'home_page.dart' show answerWidth;
import 'live_test.dart';
import 'named_icon.dart';
import 'program_panel.dart';
import 'trips.dart' show pageBuilders, pageServices;

/// The questions of the live test, and how each model did.
class LiveTestPage extends StatefulWidget {
  const LiveTestPage({super.key});

  @override
  State<LiveTestPage> createState() => _LiveTestPageState();
}

class _LiveTestPageState extends State<LiveTestPage> {
  late Future<LiveTest> _test = _load();
  var _model = TripModel.claude;

  Future<LiveTest> _load() => LiveTest.load(DefaultAssetBundle.of(context));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.5,
    );
    return Scaffold(
      appBar: AppBar(
        title: Semantics(headingLevel: 1, child: const Text('More questions')),
      ),
      body: SafeArea(
        child: FutureBuilder(
          future: _test,
          builder: (context, snapshot) {
            if (snapshot.error case final error?) {
              return _NotLoaded(
                error: error,
                onRetry: () => setState(() {
                  _test = _load();
                }),
              );
            }
            final test = snapshot.data;
            if (test == null) return const SizedBox.shrink();
            final passed = test.passed(_model);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: answerWidth),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text(
                      'A separate test asked both models '
                      '${test.questions.length} questions in two runs, with '
                      'the default instructions of the package. After the '
                      'first run, we fixed the faults of the package that it '
                      'had shown. These are the answers of the second run as '
                      'they came, also the bad ones. An answer can use '
                      "today's date, so it can look different on another day.",
                      style: muted,
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _ModelSwitch(
                        model: _model,
                        onChanged: (model) => setState(() => _model = model),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${_model.label}: $passed of ${test.questions.length} '
                      'passed the automatic checks. In the first run, '
                      '${test.passedInFirstRun(_model)} did.',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'The checks look for mistakes in the program that the '
                      "model wrote. They can't tell whether an answer is right.",
                      style: muted,
                    ),
                    const SizedBox(height: 8),
                    for (final question in test.questions) ...[
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(question.text),
                        subtitle: test.failedChecks(question, _model).isEmpty
                            ? null
                            : const Text('Failed a check'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TestAnswerPage(
                              test: test,
                              question: question,
                              model: _model,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// On the web, the files of the test come over the network.
class _NotLoaded extends StatelessWidget {
  const _NotLoaded({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ChatErrorView(
    error: error,
    message: 'This part of the app did not load. Check your connection.',
    onRetry: onRetry,
  );
}

class _ModelSwitch extends StatelessWidget {
  const _ModelSwitch({required this.model, required this.onChanged});
  final TripModel model;
  final ValueChanged<TripModel> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<TripModel>(
    showSelectedIcon: false,
    segments: [
      for (final model in TripModel.values)
        ButtonSegment(value: model, label: Text(model.label)),
    ],
    selected: {model},
    onSelectionChanged: (models) => onChanged(models.single),
  );
}

/// Plays one answer of the live test at the speed at which it came.
class TestAnswerPage extends StatefulWidget {
  const TestAnswerPage({
    super.key,
    required this.test,
    required this.question,
    required this.model,
  });

  final LiveTest test;
  final TestQuestion question;
  final TripModel model;

  @override
  State<TestAnswerPage> createState() => _TestAnswerPageState();
}

class _TestAnswerPageState extends State<TestAnswerPage>
    with SingleTickerProviderStateMixin {
  late TripModel _model = widget.model;
  late final _ticker = createTicker(_onTick);
  final _shown = ValueNotifier('');
  OpenUiAnswers? _answers;
  TestAnswer? _answer;
  Object? _error;
  var _isDone = false;

  /// Counts the runs, so that an answer that loads too late is not played.
  var _run = 0;

  @override
  void initState() {
    super.initState();
    _play();
  }

  Future<void> _play() async {
    _ticker.stop();
    _answer = _error = null;
    final run = ++_run;
    TestAnswer? answer;
    Object? failure;
    try {
      answer = await widget.test.answer(widget.question, _model);
    } catch (error) {
      failure = error;
    }
    if (!mounted || run != _run) return;
    _answers?.dispose();
    setState(() {
      _answer = answer;
      _error = failure;
      _answers = OpenUiAnswers(library: intelligentUi);
      _isDone = false;
      _shown.value = '';
    });
    if (answer != null) unawaited(_ticker.start());
  }

  void _onTick(Duration elapsed) {
    final answer = _answer!;
    if (elapsed >= answer.total) return _finish();
    final text = answer.at(elapsed);
    if (text == _shown.value) return;
    _answers!.update('answer', text, streaming: true);
    final isFirst = _shown.value.isEmpty;
    _shown.value = text;
    if (isFirst) setState(() {});
  }

  void _finish() {
    _ticker.stop();
    _answers!.update('answer', _answer!.text, streaming: false);
    setState(() {
      _shown.value = _answer!.text;
      _isDone = true;
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _answers?.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Semantics(headingLevel: 1, child: Text(_model.label)),
      actions: [
        IconButton(
          tooltip: 'What the model wrote',
          icon: namedIcon(Icons.code_rounded, 'What the model wrote'),
          onPressed: () => showProgramSheet(
            context,
            (_) => ValueListenableBuilder(
              valueListenable: _shown,
              builder: (_, program, _) =>
                  ProgramView(program: program, isStreaming: !_isDone),
            ),
          ),
        ),
        const SizedBox(width: 4),
      ],
    ),
    body: PageComplete(
      page: _isDone ? _run : null,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: answerWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OpenUiUserMessage(text: widget.question.text),
                  const SizedBox(height: 12),
                  if (_shown.value.isNotEmpty)
                    OpenUiAnswerView(
                      // A new run has new answers under the same id.
                      key: ObjectKey(_answers),
                      answers: _answers!,
                      id: 'answer',
                      builders: pageBuilders,
                      fallbackServices: pageServices,
                      onToAssistant: (_) => _say(
                        'This test asked only first questions, so there is no '
                        'answer to that.',
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (_error case final error?)
                    _NotLoaded(error: error, onRetry: _play),
                  if (_answer != null)
                    _isDone
                        ? _Facts(page: widget, model: _model, answer: _answer!)
                        : _waiting(),
                  const SizedBox(height: 20),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _ModelSwitch(
                      model: _model,
                      onChanged: (model) => setState(() {
                        _model = model;
                        unawaited(_play());
                      }),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _waiting() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      const TypingIndicator(label: 'Writing the page'),
      TextButton(onPressed: _finish, child: const Text('Show it now')),
    ],
  );

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Where an answer comes from, how fast it came, and what the test says.
class _Facts extends StatelessWidget {
  const _Facts({required this.page, required this.model, required this.answer});
  final TestAnswerPage page;
  final TripModel model;
  final TestAnswer answer;

  /// What the default instructions offer and [pageBuilders] or [pageServices]
  /// lack.
  static final _notShown = {
    'photos': RegExp(r'\b(Search)?Image\('),
    'formulas': RegExp(r'\bMath\('),
    'videos': RegExp(r'\bYouTube\('),
    'web pages': RegExp(r'\bHtmlView\('),
  };

  @override
  Widget build(BuildContext context) {
    String seconds(Duration time) =>
        (time.inMilliseconds / 1000).toStringAsFixed(1);
    final failed = page.test.failedChecks(page.question, model);
    final has = answer.text.contains;
    return Semantics(
      container: true,
      child: Text(
        [
          '${answer.modelId}, the only try in this run. First text after '
              '${seconds(answer.firstText)} s, all of it after '
              '${seconds(answer.total)} s.',
          failed.isEmpty
              ? 'The automatic checks found no mistake in the program. They '
                    "can't tell whether the answer is right."
              : 'It failed these automatic checks: '
                    '${failed.map((name) => '“$name”').join(', ')}.',
          for (final MapEntry(key: name, value: part) in _notShown.entries)
            if (has(part)) 'It also has $name, which this demo does not show.',
          if (has(RegExp(r'@(Today|Now)\(')))
            "It uses today's date, so it can look different on another day.",
        ].join(' '),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),
    );
  }
}
