import 'dart:convert';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';

import 'chat_types.dart';
import 'part_signer.dart';

/// Refuses a history with a part that this server did not sign.
///
/// The user reads only that the chat has ended: no message that they send in it
/// can be accepted. [toString], for the server's log, says which part it is and
/// what the causes can be.
class UnverifiedChatException extends ChatException {
  const UnverifiedChatException(this.problem)
    : super(
        'This chat cannot go on. Please start a new one.',
        code: 'unverified-chat',
      );

  final String problem;

  @override
  String toString() =>
      'ChatException($statusCode): Invalid request: $problem. The server '
      'accepts only what it has signed with its secret, for the same user id '
      'and the same chat id. After a change of the secret, put the old one '
      'into previousSecrets.';
}

/// A tool call that the user has just approved or denied.
class AnsweredCall {
  AnsweredCall._({
    required this.call,
    required this.wireId,
    required this.visibleInput,
    required this.approvalId,
    required this.issuedAt,
    required this.instance,
    required this.approved,
    required this.reason,
    required this.step,
    required int index,
    required _Step owner,
  }) : _index = index,
       _owner = owner;

  final LanguageModelV4ToolCallPart call;

  /// The id under which the client knows the call. It can differ from the
  /// provider's own.
  final String wireId;

  /// The input as the client shows it, which the signatures cover.
  final Object? visibleInput;
  final String approvalId;
  final DateTime issuedAt;

  /// The handler that asked, or an empty string when any instance may answer.
  final String instance;
  final bool approved;
  final String? reason;
  final int step;
  final int _index;
  final _Step _owner;

  /// Puts the outcome where the history needs it.
  void resolve(String text, {required bool isError}) => _owner.results[_index] =
      toolResult(call, ToolResultOutputText(text), isError: isError);
}

/// A chat history from a client, checked and converted.
class DecodedChat {
  DecodedChat._(
    this._messages,
    this.answered,
    this.continuedMessageId,
    this.nextStep,
    this.callIds,
  );

  final List<Object> _messages;

  /// Calls to settle before [messages] is complete.
  final List<AnsweredCall> answered;

  /// The assistant message that the response continues, if any.
  final String? continuedMessageId;

  /// The number of the response's first step within its message.
  final int nextStep;

  /// Every tool call id that the client already uses.
  final Set<String> callIds;

  /// The history as model messages. A call that is not settled is left without
  /// a result.
  List<ModelMessage> get messages => [
    for (final message in _messages)
      if (message is ModelMessage)
        message
      else if (message is _Step) ...[
        ModelMessage.parts(
          role: ModelMessageRole.assistant,
          parts: message.content,
        ),
        if (message.results.any((result) => result != null))
          ModelMessage.parts(
            role: ModelMessageRole.tool,
            parts: [...message.results.nonNulls],
          ),
      ],
  ];
}

LanguageModelV4ToolResultPart toolResult(
  LanguageModelV4ToolCallPart call,
  LanguageModelV4ToolResultOutput output, {
  bool isError = false,
  Map<String, dynamic>? providerOptions,
}) => LanguageModelV4ToolResultPart(
  toolCallId: call.toolCallId,
  toolName: call.toolName,
  output: output,
  isError: isError,
  providerOptions: providerOptions,
);

/// What the model reads when the user turned a call down. It says who speaks,
/// because [reason] is client input inside a tool result.
String deniedText(String? reason) => reason == null || reason.isEmpty
    ? 'The user denied this tool call.'
    : 'The user denied this tool call. Reason: $reason';

const _interruptedText =
    'This tool call was interrupted. It is not known whether it ran.';
const _unansweredText = 'The user did not answer the approval request.';

/// One model response within an assistant message, and its tool results.
class _Step {
  int? number;
  final content = <LanguageModelV4ContentPart>[];

  /// In call order. Null until an answered call is settled.
  final results = <LanguageModelV4ToolResultPart?>[];
}

/// The fields that a tool call's signature covers.
List<Object?> toolCallFields(
  String callId,
  String name,
  Object? input,
  bool providerExecuted,
) => [callId, name, input, providerExecuted];

/// The fields that a tool result's signature covers.
List<Object?> toolResultFields(
  String callId,
  String name,
  Object? input, {
  required bool isError,
  required Object? output,
}) => [callId, name, input, isError, output];

/// The fields that an approval id covers, next to its own first two parts.
List<Object?> approvalFields(
  String issued,
  String instance,
  String callId,
  String name,
  Object? visibleInput,
  Object? exactInput,
) => [issued, instance, callId, name, visibleInput, exactInput];

/// Turns the `messages` of a chat request into model messages.
///
/// Every error is a [ChatException] that names the place in the request.
class UiMessageDecoder {
  UiMessageDecoder({
    required this.signer,
    required this.maxMessages,
    required this.allowFileUrl,
  });

  final PartSigner signer;
  final int maxMessages;
  final bool Function(Uri url) allowFileUrl;

  final _answered = <AnsweredCall>[];
  final _callIds = <String>{};
  String _where = 'messages';

  DecodedChat decode(Object? messages) {
    if (messages is! List || messages.isEmpty) {
      _fail('must be a non-empty array');
    }
    if (messages.length > maxMessages) {
      throw ChatException(
        'The conversation has more than $maxMessages messages.',
        statusCode: 413,
        code: 'too-many-messages',
      );
    }
    final decoded = <Object>[];
    String? continuedId;
    var nextStep = 0;
    for (var i = 0; i < messages.length; i++) {
      _where = 'messages[$i]';
      final message = _object(messages[i]);
      final id = _string(message, 'id');
      final parts = message['parts'];
      if (parts is! List) _fail('needs an array "parts"');
      final isLast = i == messages.length - 1;
      switch (message['role']) {
        case 'user':
          final content = [
            for (var j = 0; j < parts.length; j++)
              ?_at('messages[$i].parts[$j]', () => _userPart(parts[j])),
          ];
          _where = 'messages[$i]';
          if (content.isEmpty) _fail('has no text or file');
          decoded.add(
            ModelMessage.parts(role: ModelMessageRole.user, parts: content),
          );
        case 'assistant':
          final steps = _assistantSteps(parts, i, isLast: isLast);
          decoded.addAll(steps);
          if (isLast) {
            continuedId = id;
            for (final step in steps) {
              if ((step.number ?? -1) >= nextStep) nextStep = step.number! + 1;
            }
          }
        case 'system':
          _fail('has the role "system", which a client may not send');
        default:
          _fail('must have the role "user" or "assistant"');
      }
    }
    final last = decoded.lastOrNull;
    if (last == null || last is _Step && last.results.isEmpty) {
      _where = 'messages';
      _fail('must end with a user message or an answered tool approval');
    }
    return DecodedChat._(decoded, _answered, continuedId, nextStep, _callIds);
  }

  LanguageModelV4ContentPart? _userPart(Object? value) {
    final part = _object(value);
    final type = _string(part, 'type');
    // Provider options on a user part are ignored on purpose: they could change
    // how the provider bills or reads the request.
    switch (type) {
      case 'text':
        return LanguageModelV4TextPart(text: _text(part, 'text'));
      case 'file':
        final mediaType = _string(part, 'mediaType');
        final data = _userFile(_string(part, 'url'));
        final filename = part['filename'];
        return mediaType.startsWith('image/')
            ? LanguageModelV4ImagePart(image: data, mediaType: mediaType)
            : LanguageModelV4FilePart(
                data: data,
                mediaType: mediaType,
                filename: filename is String ? filename : null,
              );
      case _ when type.startsWith('data-'):
        return null;
      default:
        _fail('has a type that a user message cannot have');
    }
  }

  LanguageModelV4DataContent _userFile(String url) {
    if (url.startsWith('data:')) return _dataUrl(url);
    final uri = Uri.tryParse(url);
    if (uri == null) _fail('has an invalid URL');
    if (!allowFileUrl(uri)) _fail('has a file URL that is not allowed');
    return DataContentUrl(uri);
  }

  DataContentBytes _dataUrl(String url) {
    try {
      return DataContentBytes(UriData.parse(url).contentAsBytes());
    } on FormatException {
      _fail('has an invalid data URL');
    }
  }

  List<_Step> _assistantSteps(
    List<Object?> parts,
    int messageIndex, {
    required bool isLast,
  }) {
    final steps = <_Step>[];
    var step = _Step();
    void flush() {
      if (step.content.isNotEmpty) steps.add(step);
      step = _Step();
    }

    // A run stops at an approval, so only the last step can wait for one.
    final lastTool = parts.lastIndexWhere(
      (part) =>
          part is Map &&
          part['state'] != 'input-streaming' &&
          _toolName(part) != null,
    );
    final lastAnswer = isLast ? _toolStep(parts, lastTool) : null;

    for (var j = 0; j < parts.length; j++) {
      _where = 'messages[$messageIndex].parts[$j]';
      final part = _object(parts[j]);
      final type = _string(part, 'type');
      if (type == 'step-start') {
        flush();
        continue;
      }
      if (type.startsWith('source-') || type.startsWith('data-')) continue;

      final toolName = _toolName(part);
      final decoded = _checked(
        () => toolName == null
            ? _contentPart(type, part)
            : _toolCall(toolName, part),
      );
      if (decoded == null) continue;
      final (content, envelope) = decoded;
      final number = envelope['step'];
      // Not every client keeps `step-start`, so signed parts carry their step.
      // An unsigned part after a tool call can only be a later answer.
      final startsStep = number is num
          ? step.number != null && step.number != number
          : step.results.isNotEmpty;
      if (startsStep) flush();
      if (number is num) step.number = number.toInt();
      step.content.add(content);
      if (content is LanguageModelV4ToolCallPart) {
        _checked(
          () => _addOutcome(
            part,
            content,
            envelope,
            step,
            canAnswer: isLast && step.number == lastAnswer,
          ),
        );
      }
    }
    flush();
    return steps;
  }

  /// The step number that the tool part at [index] claims. Its signature is
  /// checked when the part is decoded.
  Object? _toolStep(List<Object?> parts, int index) {
    if (index < 0) return null;
    final metadata = (parts[index]! as Map)['callProviderMetadata'];
    final envelope = metadata is Map ? metadata[envelopeKey] : null;
    return envelope is Map ? envelope['step'] : null;
  }

  (LanguageModelV4ContentPart, Map<String, Object?>)? _contentPart(
    String type,
    Map<String, dynamic> part,
  ) {
    final metadata = part['providerMetadata'];
    switch (type) {
      case 'text':
        final text = _text(part, 'text');
        final sealed = signer.open('text', [text], metadata);
        // A stopped answer has no signature. Its text counts as client input.
        if (text.isEmpty && sealed?.metadata == null) return null;
        return (
          LanguageModelV4TextPart(
            text: text,
            providerOptions: sealed?.metadata,
          ),
          sealed?.envelope ?? const {},
        );
      case 'reasoning':
        final text = _text(part, 'text');
        final sealed = signer.open('reasoning', [text], metadata);
        if (sealed == null) return null;
        return (
          LanguageModelV4ReasoningPart(
            text: text,
            signature: _reasoningSignature(sealed.metadata),
            providerOptions: sealed.metadata,
          ),
          sealed.envelope,
        );
      case 'file' || 'reasoning-file':
        final url = _string(part, 'url');
        final mediaType = _string(part, 'mediaType');
        final sealed =
            signer.open(type, [url, mediaType], metadata) ?? _unsigned();
        final data = url.startsWith('data:')
            ? _dataUrl(url)
            : DataContentUrl(Uri.parse(url));
        return (
          type == 'file'
              ? LanguageModelV4FilePart(
                  data: data,
                  mediaType: mediaType,
                  providerOptions: sealed.metadata,
                )
              : LanguageModelV4ReasoningFilePart(
                  data: data,
                  mediaType: mediaType,
                  providerOptions: sealed.metadata,
                ),
          sealed.envelope,
        );
      case 'custom':
        final sealed =
            signer.open('custom', [_string(part, 'kind')], metadata) ??
            _unsigned();
        return (
          LanguageModelV4OpaquePart(
            provider: sealed.envelope['provider']! as String,
            raw: sealed.envelope['raw']!,
          ),
          sealed.envelope,
        );
      default:
        _fail('has an unknown type');
    }
  }

  (LanguageModelV4ToolCallPart, Map<String, Object?>)? _toolCall(
    String name,
    Map<String, dynamic> part,
  ) {
    final callId = _string(part, 'toolCallId');
    _callIds.add(callId);
    if (part['state'] == 'input-streaming') return null;
    final providerExecuted = part['providerExecuted'] == true;
    final sealed =
        signer.open(
          'tool-call',
          toolCallFields(callId, name, part['input'], providerExecuted),
          part['callProviderMetadata'],
        ) ??
        _unsigned();
    final exact = sealed.envelope['input'];
    return (
      LanguageModelV4ToolCallPart(
        toolCallId: sealed.envelope['id'] as String? ?? callId,
        toolName: name,
        input: (exact is String ? jsonDecode(exact) : part['input']) as Object,
        providerOptions: sealed.metadata,
        providerExecuted: providerExecuted,
      ),
      sealed.envelope,
    );
  }

  void _addOutcome(
    Map<String, dynamic> part,
    LanguageModelV4ToolCallPart call,
    Map<String, Object?> callEnvelope,
    _Step step, {
    required bool canAnswer,
  }) {
    void add(LanguageModelV4ToolResultPart result) => call.providerExecuted
        ? step.content.add(result)
        : step.results.add(result);
    // A provider does not accept a made-up result for a call that it runs
    // itself, so that call is left out.
    void addFailed(String text) => call.providerExecuted
        ? step.content.removeLast()
        : add(toolResult(call, ToolResultOutputText(text), isError: true));

    switch (part['state']) {
      case 'input-available':
        addFailed(_interruptedText);
      case 'output-available' when part['preliminary'] == true:
        addFailed(_interruptedText);
      case 'approval-requested':
        if (canAnswer) _fail('waits for an answer to its approval request');
        addFailed(_unansweredText);
      case 'approval-responded':
        final answered = _answer(part, call, callEnvelope, step);
        if (canAnswer) {
          step.results.add(null);
          _answered.add(answered);
        } else {
          addFailed(
            answered.approved ? _interruptedText : deniedText(answered.reason),
          );
        }
      case 'output-denied':
        final answered = _answer(part, call, callEnvelope, step);
        if (answered.approved) _fail('was approved, so it cannot be denied');
        addFailed(deniedText(answered.reason));
      case 'output-available':
        add(_signedResult(part, call, part['output'], isError: false));
      case 'output-error':
        add(_signedResult(part, call, _text(part, 'errorText'), isError: true));
      default:
        _fail('has an unknown tool state');
    }
  }

  LanguageModelV4ToolResultPart _signedResult(
    Map<String, dynamic> part,
    LanguageModelV4ToolCallPart call,
    Object? output, {
    required bool isError,
  }) {
    final sealed =
        signer.open(
          'tool-result',
          toolResultFields(
            _string(part, 'toolCallId'),
            call.toolName,
            part['input'],
            isError: isError,
            output: output,
          ),
          part['resultProviderMetadata'],
        ) ??
        _unsigned();
    final exact = sealed.envelope['text'];
    final text = exact is String
        ? exact
        : output is String
        ? output
        : jsonEncode(output);
    return toolResult(
      call,
      switch (sealed.envelope['kind']) {
        // A failed result travels as text, whatever its kind.
        'json' => ToolResultOutputJson(
          exact is String || isError ? jsonDecode(text) : output,
        ),
        'error-json' => ToolResultOutputErrorJson(jsonDecode(text)),
        'error-text' => ToolResultOutputErrorText(text),
        _ => ToolResultOutputText(text),
      },
      isError: isError,
      providerOptions: sealed.metadata,
    );
  }

  AnsweredCall _answer(
    Map<String, dynamic> part,
    LanguageModelV4ToolCallPart call,
    Map<String, Object?> callEnvelope,
    _Step step,
  ) {
    final approval = _object(part['approval']);
    final approved = approval['approved'];
    if (approved is! bool) _fail('needs a boolean "approved"');
    final id = _string(approval, 'id');
    final reason = approval['reason'];
    final wireId = _string(part, 'toolCallId');
    // <issue time>.<instance>.<signature>
    final segments = id.split('.');
    if (segments.length != 3) _unsigned();
    final [issued, instance, signature] = segments;
    final seconds = int.tryParse(issued);
    final genuine = signer.verify(
      'approval',
      approvalFields(
        issued,
        instance,
        wireId,
        call.toolName,
        part['input'],
        callEnvelope['input'],
      ),
      signature,
    );
    if (!genuine || seconds == null) throw const BadSignature();
    return AnsweredCall._(
      call: call,
      wireId: wireId,
      visibleInput: part['input'],
      approvalId: id,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
      instance: instance,
      approved: approved,
      reason: reason is String ? reason : null,
      step: step.number!,
      index: step.results.length,
      owner: step,
    );
  }

  String? _toolName(Map<Object?, Object?> part) => switch (part['type']) {
    'dynamic-tool' =>
      part['toolName'] is String
          ? part['toolName']! as String
          : _fail('needs a string "toolName"'),
    final String type when type.startsWith('tool-') => type.substring(5),
    _ => null,
  };

  T _at<T>(String where, T Function() read) {
    _where = where;
    return read();
  }

  T _checked<T>(T Function() read) {
    try {
      return read();
    } on BadSignature {
      throw UnverifiedChatException(
        '$_where has a signature that does not match its content',
      );
    } on FormatException catch (error) {
      _fail(error.message);
    }
  }

  Map<String, dynamic> _object(Object? value) =>
      value is Map<String, dynamic> ? value : _fail('must be an object');

  String _string(Map<String, dynamic> object, String key) {
    final value = object[key];
    return value is String && value.isNotEmpty
        ? value
        : _fail('needs a string "$key"');
  }

  String _text(Map<String, dynamic> object, String key) {
    final value = object[key];
    return value is String ? value : _fail('needs a string "$key"');
  }

  Never _unsigned() =>
      throw UnverifiedChatException('$_where did not come from this server');

  Never _fail(String problem) => throw ChatException(
    'Invalid request: $_where $problem.',
    code: 'invalid-request',
  );
}

String? _reasoningSignature(Map<String, dynamic>? metadata) {
  for (final value in metadata?.values ?? const <Object?>[]) {
    if (value case {'signature': final String signature}) return signature;
  }
  return null;
}
