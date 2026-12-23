// Records the answers that the app plays when it has no server.
//
//   dart run tool/record.dart claude                       every answer
//   dart run tool/record.dart claude calendar/first ...    only these again
//
// It starts the real server, walks through the demo conversation and stores the
// server's own event stream with the time of each event. Provider metadata is
// left out, and ids are replaced: they belong to the server and the provider.
// The app makes its own.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:http/http.dart' as http;
import 'package:showcase_server/prompt.dart';
import 'package:showcase_server/server.dart';

/// US dollars for a million input and output tokens. Read on 2026-12-23 at
/// platform.claude.com/docs/en/about-claude/pricing and
/// aistudio.google.com/docs/pricing.
const _prices = {'claude': (0.10, 0.50), 'gemini': (0.30, 2.50)};

const _planPrompt = 'Plan a weekend in Porto';
const _costPrompt = 'What will it cost?';
const _calendarPrompt = 'Add it to my calendar';

final _answers = <String, List<Object?>>{};
var _only = const <String>{};
final _problems = <String, List<String>>{};
var _inputTokens = 0;
var _outputTokens = 0;
var _model = '';

Future<void> main(List<String> args) async {
  final name = args.firstOrNull;
  final models = modelsFrom(Platform.environment);
  if (name == null || !models.containsKey(name)) {
    stderr.writeln('Name a model whose key is set: ${models.keys.join(', ')}');
    exitCode = 64;
    return;
  }
  _only = args.skip(1).toSet();
  final file = File.fromUri(
    Platform.script.resolve('../../assets/recordings/$name.json'),
  );
  if (_only.isNotEmpty) {
    final old = jsonDecode(file.readAsStringSync()) as Map;
    _answers.addAll((old['answers'] as Map).cast());
  }
  final token = randomToken();
  final server = await startShowcaseServer(
    models: models,
    token: token,
    port: 0,
    log: stderr.writeln,
  );
  try {
    await _walk((conversation) async {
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
    });
  } finally {
    await server.close(force: true);
    final (input, output) = _prices[name]!;
    final cost = (_inputTokens * input + _outputTokens * output) / 1000000;
    stderr.writeln(
      '$_model: $_inputTokens input and $_outputTokens output tokens, '
      'about US\$${cost.toStringAsFixed(4)}',
    );
  }
  _problems.forEach((key, problems) {
    if (problems.isEmpty) return;
    stderr.writeln('PROBLEM $key: $problems');
    exitCode = 1;
  });
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${jsonEncode({
      'model': _model,
      'recordedOn': DateTime.now().toIso8601String().substring(0, 10),
      'answers': {for (final key in _answers.keys.toList()..sort()) key: _answers[key]},
    })}\n',
  );
  stderr.writeln('Wrote ${file.path}');
}

/// Asks every question of the demo in every state that the plan can have.
///
/// The states run side by side, because all they do is wait for the network.
Future<void> _walk(
  Future<(Conversation, List<Object?>)> Function(Conversation) send,
) async {
  Future<Conversation> ask(
    String key,
    Conversation conversation, {
    int attempts = 3,
  }) async {
    for (var attempt = 1; ; attempt++) {
      final (answered, frames) = await send(conversation);
      final answer = answered.messages.last;
      final problems = _check(key, answer);
      _inputTokens += (answer.metadata['inputTokens'] as int?) ?? 0;
      _outputTokens += (answer.metadata['outputTokens'] as int?) ?? 0;
      _model = '${answer.metadata['model'] ?? _model}';
      _answers[key] = frames;
      stderr.writeln('$key${problems.isEmpty ? '' : ': $problems'}');
      _problems[key] = problems;
      if (problems.isEmpty || attempt >= attempts) {
        return answered;
      }
    }
  }

  bool wanted(String key) => _only.isEmpty || _only.contains(key);

  Future<void> calendar(String state, Conversation plan) async {
    // An approval counts once, so a bad answer to it needs a new question.
    for (var attempt = 1; attempt <= 3; attempt++) {
      final asked = await ask('calendar/$state', _say(plan, _calendarPrompt));
      if (asked.messages.last.status !=
          ConversationMessageStatus.pendingApproval) {
        return;
      }
      var isGood = true;
      for (final approved in [true, false]) {
        final key = 'calendar/$state/${approved ? 'approved' : 'denied'}';
        await ask(key, _answerApproval(asked, approved: approved), attempts: 1);
        if (_problems[key]!.isNotEmpty) isGood = false;
      }
      if (isGood) return;
    }
  }

  Future<void> followUps(String state, Conversation plan) => Future.wait([
    if (wanted('cost/$state')) ask('cost/$state', _say(plan, _costPrompt)),
    if (wanted('calendar/$state')) calendar(state, plan),
  ]);

  /// Asks for a plan, or takes the recorded one. Its text is all that the later
  /// answers build on, and the server accepts text without a signature.
  Future<Conversation> plan(String key, Conversation question) async =>
      wanted(key)
      ? await ask(key, question)
      : _reply(
          question,
          _answers[key]!.map((f) => (f! as List)[1]).whereType<String>().join(),
        );

  final first = await plan(
    'plan',
    _say(Conversation(id: 'trip', messages: const []), _planPrompt),
  );
  Future<void> update(String pace, String focus) async {
    final state = '${pace.toLowerCase()}-${focus.toLowerCase()}';
    // What the app sends when the form on the plan page is submitted.
    final submit = buildActionUserMessage(
      ActionEvent(
        type: ActionEvent.continueConversation,
        humanFriendlyMessage: 'Update my plan',
        formState: {r'$pace': pace, r'$focus': focus},
      ),
    );
    await followUps(state, await plan('update/$state', _say(first, submit)));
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

/// What is wrong with an answer, so that a bad one is asked for again.
List<String> _check(String key, ConversationMessage answer) {
  final problems = <String>[];
  if (key.startsWith('calendar') && key.split('/').length == 2) {
    final calls = answer.parts.whereType<ToolCallPart>();
    if (answer.status != ConversationMessageStatus.pendingApproval ||
        calls.length != 1) {
      problems.add('no approval question');
    }
    if (answer.parts.any((p) => p is TextPart && p.text.trim().isNotEmpty)) {
      problems.add('text beside the approval question');
    }
    return problems;
  }
  if (answer.status != ConversationMessageStatus.complete) {
    problems.add('ended as ${answer.status.name}');
  }
  final text = answer.parts.whereType<TextPart>().map((p) => p.text).join();
  if (!text.trimLeft().startsWith('root = ')) {
    problems.add('text before the program');
  }
  final report = tripLibrary.parse(text);
  if (!report.isClean) problems.add('not a clean program: ${report.errors}');
  final needed = switch (key.split('/').first) {
    'plan' || 'update' => ['Map(', 'Table(', 'Form(', 'SegmentedControl('],
    'cost' => ['Chart(', 'Table(', 'Slider('],
    _ => key.endsWith('denied') ? ['Form('] : ['Checkbox('],
  };
  for (final call in needed) {
    if (!text.contains(call)) problems.add('no $call)');
  }
  if (needed.contains('Map(')) {
    final wanted = key.contains('full') ? 10 : 6;
    final stops = RegExp(
      r'place: "([^"]+)".*?lat: ([\d.]+), lng: (-[\d.]+)',
    ).allMatches(text).toList();
    if (stops.length != wanted) problems.add('${stops.length} stops');
    if ({for (final stop in stops) stop[1]}.length != stops.length) {
      problems.add('a place twice');
    }
    for (final stop in stops) {
      final line = '${stop[1]}, ${stop[2]}, ${stop[3]},';
      if (!tripInstructions.contains('\n$line')) problems.add('place: $line');
    }
  }
  if (needed.contains('Map(') &&
      (!text.contains('@Slice(s.day, 0, 3)') || !text.contains('in Porto"'))) {
    problems.add('long day names or an unclear title');
  }
  if (RegExp('Bergen|Bryggen|Fløyen|[Hh]arbour|wharf').hasMatch(text)) {
    problems.add('words of the example, which is about another city');
  }
  if (RegExp(r'\p{Extended_Pictographic}', unicode: true).hasMatch(text)) {
    problems.add('emoji');
  }
  return problems;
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
