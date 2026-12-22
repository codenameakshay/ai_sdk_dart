import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'part_signer.dart';
import 'ui_message_decoder.dart';

/// The text that the core gives the model for a tool's return value.
String toolText(Object? output) {
  if (output is String) return output;
  try {
    return jsonEncode(output);
  } catch (_) {
    return output.toString();
  }
}

/// Turns one run into UI message stream frames, version 1.
///
/// The protocol is the one of the `ai` package: `ui-message-chunks.ts`.
class UiMessageEncoder {
  UiMessageEncoder({
    required this.emit,
    required this.signer,
    required this.tools,
    required this.firstStep,
    required Iterable<String> usedCallIds,
    required this.describe,
    required this.approvalId,
    required this.messageMetadata,
  }) : _usedWireIds = {...usedCallIds};

  final void Function(Map<String, Object?> frame) emit;
  final PartSigner signer;
  final ToolSet tools;
  final int firstStep;

  /// Reports an error and returns the text that the client may see.
  final String Function(Object error, StackTrace stackTrace) describe;

  /// Issues the id of an approval request.
  final String Function(
    LanguageModelV4ToolCallPart call,
    String wireId,
    Object? visibleInput,
    Object? exactInput,
  )
  approvalId;
  final Map<String, Object?>? Function(StreamTextEvent event)? messageMetadata;

  int _step = 0;
  int _partCount = 0;

  /// The text or reasoning parts that are still open, by the provider's id.
  final _open = <(bool, String), _OpenPart>{};

  /// The part that the model wrote to last. Null after a tool call.
  _OpenPart? _latest;

  // The event stream does not carry finished tool calls with their provider
  // data. They come from the provider stream and wait here until an event shows
  // that their turn has come.
  final _waitingCalls = <LanguageModelV4ToolCallPart>[];
  final _calls = <String, _SentCall>{};
  final _settled = <String>{};

  // Clients key a call by its id in the whole chat, and some providers count
  // from zero in every step. A repeated id therefore gets a new name for the
  // client. The provider's own id travels in the signed envelope.
  final _wireIds = <String, String>{};
  final Set<String> _usedWireIds;
  final _streamingInputs = <String>{};
  final _early = <StreamTextEvent>[];

  // An approval request belongs before `finish-step`, but the core reports it
  // after the step.
  bool _stepIsOpen = false;

  /// Sends the frames for [result] until it ends. Throws the run's error.
  Future<void> encode(StreamTextResult<Object?> result) async {
    final calls = result.providerStream.listen((part) {
      if (part case StreamPartToolCall(:final toolCall)) {
        _waitingCalls.add(toolCall);
      }
    }, onError: (Object _) {});
    var started = false;
    try {
      await for (final event in result.stream) {
        if (!started && event is! StreamTextStartEvent) {
          if (event is StreamTextErrorEvent) continue; // Thrown right after.
          break;
        }
        started = true;
        _handle(event);
      }
    } finally {
      await calls.cancel();
    }
    if (!started) {
      throw StateError(
        'The run started before the handler could read it. Return the '
        'StreamTextResult from "run" right away.',
      );
    }
  }

  void _handle(StreamTextEvent event) {
    switch (event) {
      case StreamTextStartEvent() ||
          StreamTextErrorEvent() ||
          StreamTextRawEvent() ||
          StreamTextToolInputEndEvent():
        break;
      case StreamTextStartStepEvent(:final stepNumber):
        _finishStep();
        _step = firstStep + stepNumber;
        _calls.clear();
        _settled.clear();
        _wireIds.clear();
        _stepIsOpen = true;
        emit({'type': 'start-step'});
      case StreamTextTextStartEvent(:final id, :final providerMetadata):
        _sendCalls();
        _openPart(id, reasoning: false).merge(providerMetadata);
      case StreamTextTextDeltaEvent(
        :final id,
        :final delta,
        :final providerMetadata,
      ):
        _sendCalls();
        var part = _open[(false, id)];
        // Text that goes on after a tool call or a thought is a new part. It
        // has to keep its place, because the provider signs the order.
        if (part != null && part != _latest) {
          _closePart(part);
          part = null;
        }
        part ??= _openPart(id, reasoning: false);
        _write(part, delta, providerMetadata);
      case StreamTextTextEndEvent(:final id, :final providerMetadata):
        if (_open[(false, id)] case final part?) {
          _closePart(part..merge(providerMetadata));
        }
      case StreamTextReasoningStartEvent(:final id, :final providerMetadata):
        _sendCalls();
        _openPart(id, reasoning: true).merge(providerMetadata);
      case StreamTextReasoningDeltaEvent(
        :final id,
        :final delta,
        :final providerMetadata,
      ):
        _write(
          _open[(true, id)] ?? _openPart(id, reasoning: true),
          delta,
          providerMetadata,
        );
      case StreamTextReasoningEndEvent(
        :final id,
        :final providerMetadata,
        :final signature,
      ):
        final part = _open[(true, id)] ?? _openPart(id, reasoning: true);
        part.merge(providerMetadata);
        if (signature != null &&
            !(part.metadata?.values ?? const []).any(
              (value) => value is Map && value['signature'] == signature,
            )) {
          part.merge({
            'reasoning': {'signature': signature},
          });
        }
        _closePart(part);
      case StreamTextSourceEvent(:final source):
        _sendCalls();
        emit({
          'type': 'source-url',
          'sourceId': source.id,
          'url': source.url,
          'title': ?source.title,
          if (source.providerMetadata case final metadata?)
            'providerMetadata': wireMetadata(metadata),
        });
      case StreamTextDocumentSourceEvent(:final source):
        _sendCalls();
        emit({
          'type': 'source-document',
          'sourceId': source.id,
          'mediaType': source.mediaType,
          'title': source.title,
          'filename': ?source.filename,
          if (source.providerMetadata case final metadata?)
            'providerMetadata': wireMetadata(metadata),
        });
      case StreamTextFileEvent(:final file):
        _file('file', file.data, file.mediaType, file.providerOptions);
      case StreamTextReasoningFileEvent(:final file):
        _file(
          'reasoning-file',
          file.data,
          file.mediaType,
          file.providerOptions,
        );
      case StreamTextOpaqueEvent(:final opaque):
        _sendCalls();
        _latest = null;
        final raw = opaque.raw;
        final type = raw is Map ? raw['type'] : null;
        final kind = '${opaque.provider}.${type is String ? type : 'item'}';
        emit({
          'type': 'custom',
          'kind': kind,
          'providerMetadata': signer.seal(
            'custom',
            [kind],
            envelope: {
              'step': _step,
              'provider': opaque.provider,
              'raw': plainJson(raw),
            },
          ),
        });
      case StreamTextToolInputStartEvent(:final toolCallId, :final toolName):
        _sendCalls();
        _latest = null;
        _streamingInputs.add(toolCallId);
        emit({
          'type': 'tool-input-start',
          'toolCallId': _wireId(toolCallId),
          'toolName': toolName,
          ..._dynamic(toolName),
        });
      case StreamTextToolInputDeltaEvent(:final toolCallId, :final delta):
        // The `ai` client refuses a delta without a start.
        if (!_streamingInputs.contains(toolCallId)) break;
        emit({
          'type': 'tool-input-delta',
          'toolCallId': _wireId(toolCallId),
          'inputTextDelta': delta,
        });
      case StreamTextToolResultEvent(:final toolResult, :final preliminary):
        _sendCalls();
        final sent = _calls[toolResult.toolCallId];
        if (sent == null) {
          _early.add(event);
          return;
        } else if (preliminary) {
          _preliminary(sent, toolResult.output);
        } else if (!toolResult.isError || sent.call.providerExecuted) {
          sendResult(toolResult);
        }
      // Otherwise the error event that follows says whether the text is safe.
      case StreamTextToolErrorEvent(:final toolCallId, :final error):
        _sendCalls();
        if (_calls[toolCallId] case final sent?) {
          // Tools from `ChatTurn.tools` are already safe. This masks the errors
          // of a tool that the app passed to the run directly.
          final own = error.toString();
          sendResult(
            toolResult(
              sent.call,
              ToolResultOutputText(
                _coreErrors.contains(own)
                    ? own
                    : describe(error, StackTrace.current),
              ),
              isError: true,
            ),
          );
        } else {
          _early.add(event);
          return;
        }
      case StreamTextUsageEvent():
        _sendCalls();
      case StreamTextFinishStepEvent(:final step):
        _sendCalls();
        step.toolCalls
            .where((c) => !_calls.containsKey(c.toolCallId))
            .forEach(sendCall);
        final early = [..._early];
        _early.clear();
        early.forEach(_handle);
        _open.values.toList().forEach(_closePart);
      case StreamTextFinishEvent():
        for (final request in event.steps.last.toolApprovalRequests) {
          _approvalRequest(request.toolCall);
        }
        _finishStep();
        emit({
          'type': 'finish',
          'finishReason': switch (event.finishReason) {
            LanguageModelV4FinishReason.stop => 'stop',
            LanguageModelV4FinishReason.length => 'length',
            LanguageModelV4FinishReason.contentFilter => 'content-filter',
            LanguageModelV4FinishReason.toolCalls => 'tool-calls',
            LanguageModelV4FinishReason.error => 'error',
            LanguageModelV4FinishReason.other ||
            LanguageModelV4FinishReason.unknown => 'other',
          },
          'messageMetadata': ?_metadata(event),
        });
        return;
    }
    if (_metadata(event) case final metadata?) {
      emit({'type': 'message-metadata', 'messageMetadata': metadata});
    }
  }

  /// Ends the step that a failed run left open.
  void finishAfterError() {
    _finishStep();
    emit({'type': 'finish', 'finishReason': 'error'});
  }

  Map<String, Object?>? _metadata(StreamTextEvent event) {
    final metadata = messageMetadata?.call(event);
    return metadata == null
        ? null
        : plainJson(metadata)! as Map<String, Object?>;
  }

  void _finishStep() {
    if (!_stepIsOpen) return;
    _stepIsOpen = false;
    emit({'type': 'finish-step'});
  }

  _OpenPart _openPart(String id, {required bool reasoning}) {
    if (_open[(reasoning, id)] case final part?) _closePart(part);
    final name = reasoning ? 'reasoning' : 'text';
    final part = _OpenPart(
      key: (reasoning, id),
      name: name,
      // Providers reuse their ids in every step, and clients key parts by id.
      wireId: '$name-$_step-${_partCount++}',
    );
    emit({'type': '$name-start', 'id': part.wireId});
    return _latest = _open[part.key] = part;
  }

  void _write(_OpenPart part, String delta, ProviderMetadata? metadata) {
    part.merge(metadata);
    if (delta.isEmpty) return;
    part.text.write(delta);
    emit({'type': '${part.name}-delta', 'id': part.wireId, 'delta': delta});
  }

  void _closePart(_OpenPart part) {
    _open.remove(part.key);
    emit({
      'type': '${part.name}-end',
      'id': part.wireId,
      'providerMetadata': signer.seal(
        part.name,
        [part.text.toString()],
        metadata: part.metadata,
        envelope: {'step': _step},
      ),
    });
  }

  void _file(
    String type,
    LanguageModelV4DataContent data,
    String mediaType,
    Map<String, dynamic>? metadata,
  ) {
    _sendCalls();
    _latest = null;
    final url = data is DataContentUrl
        ? data.url.toString()
        : 'data:$mediaType;base64,${dataContentToBase64(data)}';
    emit({
      'type': type,
      'url': url,
      'mediaType': mediaType,
      'providerMetadata': signer.seal(
        type,
        [url, mediaType],
        metadata: metadata,
        envelope: {'step': _step},
      ),
    });
  }

  void _sendCalls() {
    if (_waitingCalls.isEmpty) return;
    final calls = [..._waitingCalls];
    _waitingCalls.clear();
    calls.forEach(sendCall);
  }

  /// The id under which clients know the current step's call [callId].
  String _wireId(String callId) => _wireIds.putIfAbsent(callId, () {
    var id = callId;
    for (var n = 2; !_usedWireIds.add(id); n++) {
      id = '$callId#$n';
    }
    return id;
  });

  /// Sends a finished tool call.
  void sendCall(LanguageModelV4ToolCallPart call) {
    if (_calls.containsKey(call.toolCallId)) return;
    _latest = null;
    // A client expects an object. The model can send broken JSON, which arrives
    // here as text.
    final input = call.input is Map ? plainJson(call.input) : const {};
    final exact = call.input is Map && keepsItsText(input)
        ? null
        : jsonEncode(call.input);
    final wireId = _wireId(call.toolCallId);
    final sent = _calls[call.toolCallId] = _SentCall(
      call: call,
      wireId: wireId,
      visibleInput: input,
      exactInput: exact,
      step: _step,
      flags: {
        if (call.providerExecuted) 'providerExecuted': true,
        ..._dynamic(call.toolName),
      },
    );
    emit({
      'type': 'tool-input-available',
      'toolCallId': wireId,
      'toolName': call.toolName,
      'input': input,
      'providerMetadata': signer.seal(
        'tool-call',
        toolCallFields(wireId, call.toolName, input, call.providerExecuted),
        metadata: call.providerOptions,
        envelope: {
          'step': _step,
          'input': ?exact,
          if (wireId != call.toolCallId) 'id': call.toolCallId,
        },
      ),
      ...sent.flags,
    });
  }

  /// Makes a call from an earlier response known, so that its result can be
  /// sent.
  void resumeCall(AnsweredCall answered) =>
      _calls[answered.call.toolCallId] = _SentCall(
        call: answered.call,
        wireId: answered.wireId,
        visibleInput: answered.visibleInput,
        exactInput: null,
        step: answered.step,
        flags: _dynamic(answered.call.toolName),
      );

  /// Sends the final result of a call that was already sent.
  void sendResult(LanguageModelV4ToolResultPart result) {
    final sent = _calls[result.toolCallId]!;
    if (!_settled.add(result.toolCallId)) return;
    final (:output, :text, :kind) = _visible(result.output);
    final isError = result.isError;
    final visible = isError ? text : output;
    // The text matters to the letter: a provider can refuse a history whose
    // tool results changed.
    final isExact =
        isError ||
        visible is String ||
        visible != null && keepsItsText(visible);
    emit({
      'type': isError ? 'tool-output-error' : 'tool-output-available',
      'toolCallId': sent.wireId,
      isError ? 'errorText' : 'output': visible,
      'providerMetadata': signer.seal(
        'tool-result',
        toolResultFields(
          sent.wireId,
          sent.call.toolName,
          sent.visibleInput,
          isError: isError,
          output: visible,
        ),
        metadata: result.providerOptions,
        envelope: {
          'step': sent.step,
          'kind': ?kind,
          if (!isExact) 'text': text,
        },
      ),
      ...sent.flags,
    });
  }

  /// Sends a value that a tool reported before its final one. It carries no
  /// signature, so it never becomes history.
  void sendPreliminary(String callId, Object? value) =>
      _preliminary(_calls[callId]!, ToolResultOutputText(toolText(value)));

  void _preliminary(_SentCall sent, LanguageModelV4ToolResultOutput output) =>
      emit({
        'type': 'tool-output-available',
        'toolCallId': sent.wireId,
        'output': _visible(output).output,
        'preliminary': true,
        ...sent.flags,
      });

  void sendDenied(String callId) => emit({
    'type': 'tool-output-denied',
    'toolCallId': _calls[callId]!.wireId,
  });

  void _approvalRequest(LanguageModelV4ToolCallPart call) {
    if (call.providerExecuted) {
      throw UnsupportedError(
        'Approval of a tool that the provider runs is not supported.',
      );
    }
    final sent = _calls[call.toolCallId]!;
    emit({
      'type': 'tool-approval-request',
      'approvalId': approvalId(
        call,
        sent.wireId,
        sent.visibleInput,
        sent.exactInput,
      ),
      'toolCallId': sent.wireId,
    });
  }

  Map<String, Object?> _dynamic(String toolName) => {
    if (tools[toolName]?.dynamic ?? false) 'dynamic': true,
  };

  /// What a client sees of [output], and the exact text behind it.
  ({Object? output, String text, String? kind}) _visible(
    LanguageModelV4ToolResultOutput output,
  ) {
    ({Object? output, String text, String? kind}) json(
      Object? value,
      String kind,
    ) {
      final text = jsonEncode(value);
      final plain = jsonDecode(text);
      return (
        output: isTransportable(plain) ? plain : null,
        text: text,
        kind: kind,
      );
    }

    return switch (output) {
      ToolResultOutputText(:final text) => (
        output: _structured(text),
        text: text,
        kind: null,
      ),
      ToolResultOutputErrorText(:final text) => (
        output: text,
        text: text,
        kind: 'error-text',
      ),
      ToolResultOutputJson(:final value) => json(value, 'json'),
      ToolResultOutputErrorJson(:final value) => json(value, 'error-json'),
      ToolResultOutputExecutionDenied(:final reason) => (
        output: reason,
        text: reason,
        kind: 'error-text',
      ),
      // ponytail: no provider streams mixed content today, so only its text
      // travels. Add a signed form when one does.
      ToolResultOutputContent(:final parts) => () {
        final text = parts
            .whereType<LanguageModelV4TextPart>()
            .map((part) => part.text)
            .join('\n');
        return (output: text, text: text, kind: null);
      }(),
    };
  }

  // The core turns every tool output into text. A client wants the object that
  // the tool returned, so text that is exactly one JSON object or array goes
  // out as that.
  static Object _structured(String text) {
    if (!text.startsWith('{') && !text.startsWith('[')) return text;
    try {
      final value = jsonDecode(text) as Object;
      return jsonEncode(value) == text && isTransportable(value) ? value : text;
    } on FormatException {
      return text;
    } on JsonUnsupportedObjectError {
      return text;
    }
  }
}

/// Tool errors that the core raises itself. The model has read these texts, and
/// they hold no private data.
const _coreErrors = {
  'AiInvalidToolInputError: Tool input is not a JSON object.',
  'AiInvalidToolInputError: Strict dynamic tools require JSON object input.',
  'Tool has no executor.',
};

class _OpenPart {
  _OpenPart({required this.key, required this.name, required this.wireId});

  final (bool, String) key;
  final String name;
  final String wireId;
  final text = StringBuffer();
  Map<String, dynamic>? metadata;

  void merge(Map<String, dynamic>? next) {
    if (next == null) return;
    final merged = metadata ??= {};
    for (final MapEntry(:key, :value) in next.entries) {
      final previous = merged[key];
      merged[key] = previous is Map && value is Map
          ? <String, dynamic>{...previous, ...value}
          : value;
    }
  }
}

class _SentCall {
  const _SentCall({
    required this.call,
    required this.wireId,
    required this.visibleInput,
    required this.exactInput,
    required this.step,
    required this.flags,
  });

  final LanguageModelV4ToolCallPart call;
  final String wireId;
  final Object? visibleInput;
  final String? exactInput;
  final int step;
  final Map<String, Object?> flags;
}
