import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart'
    show parseMessage;

import 'demo.dart';

/// There is no recorded answer to the question.
class NoRecordedAnswer implements Exception {
  const NoRecordedAnswer({this.failedAttempts = 0});

  /// How often the model was asked without a good answer. 0 if nobody asked.
  final int failedAttempts;

  @override
  String toString() => 'There is no recorded answer to this question.';
}

/// The answers of one model, as `server/tool/record.dart` stored them.
class Recording {
  Recording._(this.modelId, this._answers, this._unanswered);

  factory Recording.fromJson(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    return Recording._(
      json['model'] as String,
      (json['answers'] as Map).cast(),
      (json['unanswered'] as Map).cast(),
    );
  }

  final String modelId;
  final Map<String, Map<dynamic, dynamic>> _answers;
  final Map<String, List<dynamic>> _unanswered;

  Iterable<String> get keys => _answers.keys;

  /// The events of the answer to [key], or null.
  List<dynamic>? eventsOf(String? key) => _answers[key]?['events'] as List?;

  /// The day on which the model gave the answer to [key].
  String dateOf(String key) => _answers[key]!['recordedOn'] as String;

  /// How often the model was asked until an answer passed the checks.
  int attemptsOf(String key) => (_answers[key]!['refused'] as List).length + 1;

  /// How often the model was asked for [key] without any good answer.
  int failedAttemptsOf(String? key) => _unanswered[key]?.length ?? 0;

  static Future<Map<TripModel, Recording>> load(AssetBundle bundle) async => {
    for (final model in TripModel.values)
      model: Recording.fromJson(
        await bundle.loadString('assets/recordings/${model.name}.json'),
      ),
  };
}

/// Plays recorded answers in place of the server.
///
/// It answers the requests of `RemoteConversationTransport` with the event
/// stream that the real server sent, at the pace at which it came. The app
/// above it cannot tell the difference, so stopping, approving and errors work
/// as they do online.
class ReplayClient extends http.BaseClient {
  ReplayClient(this.recordings, {this.speed = 1});

  final Map<TripModel, Recording> recordings;

  /// 2 plays twice as fast. Infinity does not wait at all, for tests.
  final double speed;

  static var _answerCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = jsonDecode((request as http.Request).body) as Map;
    final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
    final model = TripModel.values.byName(request.headers[modelHeader]!);
    final key = recordingKey(messages);
    final frames = recordings[model]!.eventsOf(key);
    if (frames == null) {
      throw NoRecordedAnswer(
        failedAttempts: recordings[model]!.failedAttemptsOf(key),
      );
    }
    final facts = {
      'attempts': recordings[model]!.attemptsOf(key!),
      'recordedOn': recordings[model]!.dateOf(key),
    };
    final aborted = request is http.Abortable
        ? (request as http.Abortable).abortTrigger
        : null;
    return http.StreamedResponse(
      _play(frames, _idsFor(frames, messages.last), facts, aborted),
      200,
      headers: {
        'content-type': 'text/event-stream',
        'x-vercel-ai-ui-message-stream': 'v1',
      },
    );
  }

  Stream<List<int>> _play(
    List<dynamic> frames,
    Map<String, String> ids,
    Map<String, Object> facts,
    Future<void>? aborted,
  ) async* {
    var stopped = false;
    unawaited(aborted?.then((_) => stopped = true));
    String? textId;
    for (final entry in frames) {
      final [int wait, Object event] = entry as List;
      if (wait > 0 && speed.isFinite) {
        await Future.any([
          Future<void>.delayed(Duration(milliseconds: wait) * (1 / speed)),
          ?aborted,
        ]);
      }
      if (stopped) throw http.RequestAbortedException();
      final Map<String, dynamic> frame;
      if (event is String) {
        frame = {'type': 'text-delta', 'id': textId, 'delta': event};
      } else {
        frame = {
          for (final MapEntry(:key, :value) in (event as Map).entries)
            key as String: ids[value] ?? value,
        };
        if (frame['type'] == 'text-start') textId = frame['id'] as String;
        if (frame['messageMetadata'] case final Map metadata) {
          frame['messageMetadata'] = {...metadata, ...facts};
        }
      }
      yield utf8.encode('data: ${jsonEncode(frame)}\n\n');
    }
    yield utf8.encode('data: [DONE]\n\n');
  }

  /// The recorded ids and what they are called in this chat.
  ///
  /// The same answer can appear twice in a chat, and ids must not. An answer
  /// that goes on after an approval keeps the ids of the question.
  Map<String, String> _idsFor(
    List<dynamic> frames,
    Map<String, dynamic> lastMessage,
  ) {
    final goesOn = lastMessage['role'] == 'assistant';
    final suffix =
        '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        '-${_answerCount++}';
    final ids = <String, String>{};
    for (final entry in frames) {
      final event = (entry as List)[1];
      if (event is! Map) continue;
      if (event['messageId'] case final String id) {
        ids[id] = goesOn ? lastMessage['id'] as String : 'answer-$suffix';
      }
      if (event['toolCallId'] case final String id) {
        ids[id] = goesOn
            ? _answeredCall(lastMessage)!['toolCallId'] as String
            : 'call-$suffix';
      }
      if (event['approvalId'] case final String id) {
        ids[id] = 'approval-$suffix';
      }
    }
    return ids;
  }
}

/// Names the recorded answer to a chat, or null when there cannot be one.
///
/// The answer depends on the last question and on the plan it is about: the
/// first one, or one of the four that the form can ask for.
String? recordingKey(List<Map<String, dynamic>> messages) {
  String? plan;
  String? key;
  for (final (index, message) in messages.indexed) {
    if (message['role'] != 'user') continue;
    final answer = messages.elementAtOrNull(index + 1);
    if (answer != null && answer['role'] != 'assistant') continue;
    // An answer without a plan leaves the one before it.
    final gavePlan = answer != null && showsPlan(_textOf(answer));
    final question = parseMessage(_textOf(message));
    final words = plainQuestion(question.content);
    if (words == plainQuestion(planPrompt)) {
      if (gavePlan) plan = 'first';
      key = 'plan';
    } else if (words == plainQuestion(updatePrompt)) {
      final choice = _formChoice(question.context);
      if (gavePlan) plan = choice ?? plan;
      key = choice == null ? null : 'update/$choice';
    } else if (words == plainQuestion(costPrompt)) {
      key = plan == null ? null : 'cost/$plan';
    } else if (words == plainQuestion(calendarPrompt)) {
      key = plan == null ? null : 'calendar/$plan';
    } else {
      key = null;
    }
  }
  if (key == null || messages.last['role'] == 'user') return key;
  return switch (_answeredCall(messages.last)) {
    {'approval': {'approved': true}} => '$key/approved',
    {'approval': {'approved': false}} => '$key/denied',
    _ => null,
  };
}

String _textOf(Map<String, dynamic> message) => [
  for (final part in message['parts'] as List)
    if (part case {'type': 'text', 'text': final String text}) text,
].join();

Map<String, dynamic>? _answeredCall(Map<String, dynamic> message) {
  for (final part in message['parts'] as List) {
    if (part case final Map<String, dynamic> call
        when call['state'] == 'approval-responded') {
      return call;
    }
  }
  return null;
}

/// `relaxed-food` and so on, from the form values that a submit carries.
String? _formChoice(Object? context) {
  final values = <String>{};
  void collect(Object? value) {
    switch (value) {
      case String():
        values.add(value);
      case Map():
        value.values.forEach(collect);
      case List():
        value.forEach(collect);
    }
  }

  collect(context);
  final pace = ['Relaxed', 'Full'].where(values.contains).firstOrNull;
  final focus = ['Food', 'Views'].where(values.contains).firstOrNull;
  return pace == null || focus == null
      ? null
      : '${pace.toLowerCase()}-${focus.toLowerCase()}';
}
