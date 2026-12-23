// Records the answers that the app plays when it has no server.
//
//   dart run tool/record.dart claude                       every answer
//   dart run tool/record.dart claude calendar/first ...    only these again
//   dart run tool/record.dart claude missing               what has no good
//                                                          answer yet
//   dart run tool/record.dart claude --out=/tmp/try.json plan cost/first
//                                                          a trial, elsewhere
//
// It starts the real server, walks through the demo conversation and stores the
// server's own event stream with the time of each event. Provider metadata is
// left out, and ids are replaced: they belong to the server and the provider.
// The app makes its own.
//
// `answer_checks.dart` decides whether an answer is good enough. If not, the
// recorder asks again, up to three times, and keeps the reasons beside the
// answer in the end. An answer that never passes is left out, and its reasons
// stay under `unanswered`, so that `missing` goes on counting. The file is
// written after every answer: `missing` also goes on after a crash.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:http/http.dart' as http;
import 'package:showcase_server/answer_checks.dart';
import 'package:showcase_server/server.dart';

/// US dollars for a million input and output tokens. Read on 2026-12-23 at
/// platform.claude.com/docs/en/about-claude/pricing and
/// aistudio.google.com/docs/pricing.
const _prices = {'claude': (0.10, 0.50), 'gemini': (0.30, 2.50)};

const _planPrompt = 'Plan a weekend in Porto';
const _costPrompt = 'What will it cost?';
const _calendarPrompt = 'Add it to my calendar';

/// How often it asks for one answer.
const _attempts = 3;

/// The events of each answer that passed.
final _answers = <String, List<Object?>>{};

/// Why earlier answers to a question were refused, one entry for each.
final _refused = <String, List<String>>{};

/// The day of each answer that passed.
final _days = <String, String>{};

/// Small mistakes in an answer that passed; see [pageSlips].
final _slips = <String, List<String>>{};
var _only = const <String>{};
var _isTrial = false;
var _isResumed = false;

final _allKeys = {
  'plan',
  for (final plan in const [
    'first',
    'relaxed-food',
    'relaxed-views',
    'full-food',
    'full-views',
  ]) ...[
    if (plan != 'first') 'update/$plan',
    'cost/$plan',
    'calendar/$plan',
    'calendar/$plan/approved',
    'calendar/$plan/denied',
  ],
};
var _inputTokens = 0;
var _outputTokens = 0;
var _model = '';

Future<void> main(List<String> args) async => exitCode = await record(
  args,
  modelsFrom(Platform.environment),
  Platform.script.resolve('../../assets/recordings/'),
);

/// Runs the command [args] and returns its exit code. Without `--out`, the
/// recording is a file in [folder].
Future<int> record(
  List<String> args,
  Map<String, LanguageModelV4> models,
  Uri folder,
) async {
  final name = args.firstOrNull;
  if (name == null || !models.containsKey(name)) {
    stderr.writeln('Name a model whose key is set: ${models.keys.join(', ')}');
    return 64;
  }
  final out = args
      .where((arg) => arg.startsWith('--out='))
      .map((arg) => arg.substring('--out='.length))
      .firstOrNull;
  _only = args.skip(1).where((arg) => !arg.startsWith('--out=')).toSet();
  _isTrial = out != null;
  if (_only.difference({..._allKeys, 'missing'}) case final unknown
      when unknown.isNotEmpty) {
    stderr.writeln('There are no answers called $unknown.');
    return 64;
  }
  final file = out != null
      ? File(out)
      : File.fromUri(folder.resolve('$name.json'));
  if (!file.existsSync()) _only.remove('missing');
  if (_only.isNotEmpty && file.existsSync()) {
    final old = jsonDecode(file.readAsStringSync()) as Map;
    _model = '${old['model']}';
    if (_only.contains('missing')) {
      _only = _allKeys.difference((old['answers'] as Map).keys.toSet());
      _isResumed = true;
      if (_only.isEmpty) {
        stderr.writeln('Nothing is missing.');
        return 0;
      }
    }
    // Both answers to an approval come from asking its question.
    _only = {for (final key in _only) key.split('/').take(2).join('/')};
    for (final MapEntry(:key, :value) in (old['unanswered'] as Map).entries) {
      if (_isResumed || !_wanted('$key')) {
        _refused['$key'] = [...(value as List).cast<String>()];
      }
    }
    for (final MapEntry(:key, :value) in (old['answers'] as Map).entries) {
      if (_isResumed || !_wanted('$key')) {
        _refused['$key'] = [...((value as Map)['refused'] as List).cast()];
      }
      if (!_isResumed && _wanted('$key')) continue;
      _answers['$key'] = ((value as Map)['events'] as List).cast();
      _slips['$key'] = (value['slips'] as List).cast();
      _days['$key'] = value['recordedOn'] as String;
    }
  }
  file.parent.createSync(recursive: true);
  final token = randomToken();
  final server = await startShowcaseServer(
    models: models,
    token: token,
    port: 0,
    log: stderr.writeln,
  );
  try {
    await _walk(
      (conversation) async {
        final client = _RecordingClient();
        final transport = RemoteConversationTransport(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/chat'),
          client: client,
          authHeaders: () => {
            'authorization': 'Bearer $token',
            modelHeader: name,
          },
        );
        try {
          return (await transport.send(conversation).last, client.frames);
        } finally {
          transport.dispose();
          client.close();
        }
      },
      () {
        _save(file);
        // Now and not at the end, so that a run can be stopped in time.
        stderr.writeln('So far ${_cost(name)}');
      },
    );
  } finally {
    await server.close(force: true);
    stderr.writeln('$_model: ${_cost(name)}');
  }
  stderr.writeln('Wrote ${file.path}');
  final missing = _missing();
  if (missing.isEmpty) return 0;
  stderr.writeln('NO GOOD ANSWER: ${missing.join(', ')}');
  return 1;
}

/// What the answers of this run have cost so far.
String _cost(String model) {
  final (input, output) = _prices[model]!;
  final dollars = (_inputTokens * input + _outputTokens * output) / 1000000;
  return '$_inputTokens input and $_outputTokens output tokens, '
      'about US\$${dollars.toStringAsFixed(4)}';
}

/// The questions that were asked and have no good answer.
List<String> _missing() =>
    _refused.keys.where((key) => !_answers.containsKey(key)).toList()..sort();

void _save(File file) => file.writeAsStringSync(
  '${jsonEncode({
    'model': _model,
    'answers': {
      for (final key in _answers.keys.toList()..sort()) key: {'recordedOn': _days[key], 'refused': _refused[key], 'slips': _slips[key], 'events': _answers[key]},
    },
    'unanswered': {for (final key in _missing()) key: _refused[key]},
  })}\n',
);

/// Whether to ask for [key]. A new plan needs new answers about it, except in a
/// trial, which asks only for what it names.
bool _wanted(String key) {
  final parts = key.split('/');
  if (_only.isEmpty || _only.contains(parts.take(2).join('/'))) return true;
  if (_isTrial || _isResumed) return false;
  final about = parts.elementAtOrNull(1);
  return _only.contains('plan') ||
      (about != null && _only.contains('update/$about'));
}

/// Asks every question of the demo in every state that the plan can have.
///
/// The states run side by side, because all they do is wait for the network.
/// It calls [save] after every answer.
Future<void> _walk(
  Future<(Conversation, List<Object?>)> Function(Conversation) send,
  void Function() save,
) async {
  /// Asks once. A refused answer is not stored.
  Future<(Conversation, bool)> once(String key, Conversation question) async {
    final (answered, frames) = await send(question);
    final answer = answered.messages.last;
    _inputTokens += (answer.metadata['inputTokens'] as int?) ?? 0;
    _outputTokens += (answer.metadata['outputTokens'] as int?) ?? 0;
    _model = '${answer.metadata['model'] ?? _model}';
    final problems = _problems(key, answer);
    final refused = _refused.putIfAbsent(key, () => []);
    if (problems.isEmpty) {
      final slips = _slips[key] = pageSlips(_textOf(answer));
      _answers[key] = frames;
      _days[key] = DateTime.now().toIso8601String().substring(0, 10);
      save();
      stderr.writeln(
        '$key: good, attempt ${refused.length + 1}, ${slips.length} slips',
      );
      return (answered, true);
    }
    stderr.writeln('$key: REFUSED, ${problems.join('; ')}');
    refused.add(problems.join('; '));
    if (_isTrial) stdout.writeln('--- $key\n${_textOf(answer)}');
    _answers.remove(key);
    save();
    return (answered, false);
  }

  Future<Conversation?> ask(String key, Conversation question) async {
    for (var attempt = 1; attempt <= _attempts; attempt++) {
      if (await once(key, question) case (final answered, true)) {
        return answered;
      }
    }
    return null;
  }

  Future<void> calendar(String state, Conversation plan) async {
    final key = 'calendar/$state';
    final parts = {'$key/approved': true, '$key/denied': false};
    // An approval counts once, so a bad answer to it needs a new question.
    for (var attempt = 1; attempt <= _attempts; attempt++) {
      final before = _answers[key];
      final asked = await ask(key, _say(plan, _calendarPrompt));
      if (asked == null) {
        // The earlier question and its answers are still good.
        if (before != null) {
          _answers[key] = before;
          // So that the end of the run names the answer that is missing.
          for (final part in parts.keys) {
            _refused.putIfAbsent(part, () => []);
          }
          save();
        }
        return;
      }
      // A good answer stays while the question is about the same events.
      if (_eventsIn(_answers[key]) != _eventsIn(before)) {
        parts.keys.forEach(_answers.remove);
        save();
      }
      for (final MapEntry(key: part, value: approved) in parts.entries) {
        if (_answers.containsKey(part)) continue;
        await once(part, _answerApproval(asked, approved: approved));
      }
      if (parts.keys.every(_answers.containsKey)) return;
    }
  }

  Future<void> followUps(String state, Conversation plan) => Future.wait([
    if (_wanted('cost/$state')) ask('cost/$state', _say(plan, _costPrompt)),
    if (_wanted('calendar/$state')) calendar(state, plan),
  ]);

  /// Takes the recorded plan, or asks for one. Its text is all that the later
  /// answers build on, and the server accepts text without a signature.
  Future<Conversation?> plan(String key, Conversation question) async =>
      switch (_answers[key]) {
        null => await ask(key, question),
        final events => _reply(
          question,
          events.map((f) => (f! as List)[1]).whereType<String>().join(),
        ),
      };

  final first = await plan(
    'plan',
    _say(Conversation(id: 'trip', messages: const []), _planPrompt),
  );
  if (first == null) return;
  Future<void> update(String pace, String focus) async {
    final state = '${pace.toLowerCase()}-${focus.toLowerCase()}';
    if (!['update', 'cost', 'calendar'].any((k) => _wanted('$k/$state'))) {
      return;
    }
    // What the app sends when the form on the plan page is submitted.
    final submit = buildActionUserMessage(
      ActionEvent(
        type: ActionEvent.continueConversation,
        humanFriendlyMessage: 'Update my plan',
        formState: {r'$pace': pace, r'$focus': focus},
      ),
    );
    final updated = await plan('update/$state', _say(first, submit));
    if (updated != null) await followUps(state, updated);
  }

  await Future.wait([
    followUps('first', first),
    for (final pace in ['Relaxed', 'Full'])
      for (final focus in ['Food', 'Views']) update(pace, focus),
  ]);
}

Conversation _say(Conversation chat, String text) => Conversation(
  id: chat.id,
  messages: [
    ...chat.messages,
    ConversationMessage(
      id: 'user-${chat.messages.length}',
      role: ConversationRole.user,
      parts: [TextPart(id: 'text-${chat.messages.length}', text: text)],
    ),
  ],
);

Conversation _reply(Conversation chat, String text) => Conversation(
  id: chat.id,
  messages: [
    ...chat.messages,
    ConversationMessage(
      id: 'answer-${chat.messages.length}',
      role: ConversationRole.assistant,
      parts: [TextPart(id: 'text-${chat.messages.length}', text: text)],
    ),
  ],
);

Conversation _answerApproval(Conversation chat, {required bool approved}) {
  final last = chat.messages.last;
  return Conversation(
    id: chat.id,
    messages: [
      ...chat.messages.take(chat.messages.length - 1),
      ConversationMessage(
        id: last.id,
        role: last.role,
        metadata: last.metadata,
        parts: [
          for (final part in last.parts)
            if (part is ApprovalPart)
              ApprovalPart(
                id: part.id,
                callId: part.callId,
                approvalId: part.approvalId,
                toolName: part.toolName,
                metadata: part.metadata,
                extra: part.extra,
                status: approved
                    ? ApprovalStatus.approved
                    : ApprovalStatus.rejected,
              )
            else
              part,
        ],
      ),
    ],
  );
}

/// The events that a recorded calendar question asks to add.
String? _eventsIn(List<Object?>? frames) => [
  for (final frame in frames ?? const [])
    if ((frame! as List)[1] case {
      'type': 'tool-input-available',
      'input': final input,
    })
      jsonEncode(input),
].firstOrNull;

String _textOf(ConversationMessage message) =>
    message.parts.whereType<TextPart>().map((part) => part.text).join();

/// What is wrong with an answer, so that a bad one is asked for again.
List<String> _problems(String key, ConversationMessage answer) {
  final text = _textOf(answer);
  if (key.startsWith('calendar') && key.split('/').length == 2) {
    return [
      if (answer.status != ConversationMessageStatus.pendingApproval ||
          answer.parts.whereType<ToolCallPart>().length != 1)
        'no approval question',
      if (text.trim().isNotEmpty) 'text beside the approval question',
    ];
  }
  return [
    if (answer.status != ConversationMessageStatus.complete)
      'ended as ${answer.status.name}',
    ...pageProblems(key, text),
  ];
}

/// Passes requests on, and keeps the events of the last answer.
class _RecordingClient extends http.BaseClient {
  final _inner = http.Client();

  /// `[milliseconds since the last event, event]`. The text of an answer is
  /// stored as a plain string.
  final frames = <Object?>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final clock = Stopwatch()..start();
    final response = await _inner.send(request);
    final body = StreamController<List<int>>();
    var rest = '';
    response.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .listen(
          (chunk) {
            final events = (rest + chunk).split('\n\n');
            rest = events.removeLast();
            for (final event in events) {
              if (!event.startsWith('data: {')) continue;
              final frame = jsonDecode(event.substring(6)) as Map;
              frame.remove('providerMetadata');
              for (final name in ['messageId', 'toolCallId', 'approvalId']) {
                if (frame.containsKey(name)) frame[name] = name;
              }
              frames.add([
                clock.elapsedMilliseconds,
                frame['type'] == 'text-delta' ? frame['delta'] : frame,
              ]);
              clock.reset();
            }
            body.add(utf8.encode(chunk));
          },
          onError: body.addError,
          onDone: body.close,
        );
    return http.StreamedResponse(
      body.stream,
      response.statusCode,
      headers: response.headers,
    );
  }

  @override
  void close() => _inner.close();
}
