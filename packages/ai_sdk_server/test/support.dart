import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:ai_sdk_server/ai_sdk_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const secret = 'test-secret-with-more-than-32-characters';

/// A model that answers each call with the next list of [steps].
class ScriptedModel extends LanguageModelV4 {
  ScriptedModel(this.steps);

  final List<List<LanguageModelV4StreamPart>> steps;
  final calls = <LanguageModelV4CallOptions>[];

  @override
  String get provider => 'scripted';
  @override
  String get modelId => 'scripted';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    calls.add(options);
    return LanguageModelV4StreamResult(
      stream: Stream.fromIterable(steps[calls.length - 1]),
    );
  }
}

const finishStop = StreamPartFinish(
  finishReason: LanguageModelV4FinishReason.stop,
  rawFinishReason: 'stop',
);
const finishTools = StreamPartFinish(
  finishReason: LanguageModelV4FinishReason.toolCalls,
  rawFinishReason: 'tool_use',
);

List<LanguageModelV4StreamPart> textParts(String text, {String id = '0'}) => [
  StreamPartTextStart(id: id),
  StreamPartTextDelta(id: id, delta: text),
  StreamPartTextEnd(id: id),
];

List<LanguageModelV4StreamPart> callParts(
  String id,
  String name,
  Object input, {
  Map<String, dynamic>? providerOptions,
}) => [
  StreamPartToolInputStart(id: id, toolName: name),
  StreamPartToolInputDelta(id: id, delta: jsonEncode(input)),
  StreamPartToolInputEnd(id: id),
  StreamPartToolCall(
    toolCall: LanguageModelV4ToolCallPart(
      toolCallId: id,
      toolName: name,
      input: input,
      providerOptions: providerOptions,
    ),
  ),
];

Tool<Map<String, dynamic>, Object?> simpleTool(
  FutureOr<Object?> Function(Map<String, dynamic> input) execute, {
  bool approval = false,
}) => tool<Map<String, dynamic>, Object?>(
  inputSchema: jsonSchema({'type': 'object'}),
  approvalPolicy: approval ? ToolApprovalPolicy.always : null,
  execute: (input, _) async => execute(input),
);

/// A handler over [model] with the checks a test does not care about.
ChatHandler handlerFor(
  LanguageModelV4 model, {
  ToolSet tools = const {},
  String? Function(ChatRequest request)? user,
  void Function(Object error, StackTrace stackTrace)? onError,
  String? Function(Object error)? errorText,
  FutureOr<bool> Function(String id)? claimApproval,
  Map<String, Object?>? Function(StreamTextEvent event)? messageMetadata,
  Duration approvalLifetime = const Duration(hours: 24),
  List<String> previousSecrets = const [],
  String secret = secret,
  void Function(ChatTurn turn)? onTurn,
  void Function(StreamTextFinishEvent<Object?> event)? onEnd,
  int maxToolConcurrency = 1,
  Duration keepAlive = const Duration(seconds: 15),
}) => ChatHandler(
  secret: secret,
  previousSecrets: previousSecrets,
  authenticate: user ?? (_) => 'user-1',
  tools: (_) => tools,
  onError: onError,
  errorText: errorText,
  claimApproval: claimApproval,
  approvalLifetime: approvalLifetime,
  keepAlive: keepAlive,
  messageMetadata: messageMetadata,
  run: (turn) {
    onTurn?.call(turn);
    return streamText<Object?>(
      model: model,
      messages: turn.messages,
      tools: turn.tools,
      maxSteps: 8,
      maxToolConcurrency: maxToolConcurrency,
      abortSignal: turn.abortSignal,
      onEnd: onEnd,
    );
  },
);

ChatRequest jsonRequest(
  Object? body, {
  String method = 'POST',
  Map<String, String> headers = const {},
}) => ChatRequest(
  method: method,
  headers: {'content-type': 'application/json', ...headers},
  body: Stream.value(utf8.encode(jsonEncode(body))),
);

Map<String, dynamic> userMessage(String text, {String id = 'u1'}) => {
  'id': id,
  'role': 'user',
  'parts': [
    {'type': 'text', 'text': text},
  ],
};

/// Every frame of a response, without `[DONE]`, which has to be there.
Future<List<Map<String, dynamic>>> framesOf(ChatResponse response) async {
  final events = (await utf8.decodeStream(response.body)).split('\n\n');
  if (events.removeLast() != '' || events.removeLast() != 'data: [DONE]') {
    throw StateError('The stream does not end with [DONE]');
  }
  return [
    for (final event in events)
      if (event.startsWith('data: '))
        jsonDecode(event.substring(6)) as Map<String, dynamic>,
  ];
}

Future<Map<String, dynamic>> errorOf(ChatResponse response) async =>
    jsonDecode(await utf8.decodeStream(response.body)) as Map<String, dynamic>;

/// The Flutter client, connected to [handler] without a socket.
///
/// [tamper] can change a request body on its way.
RemoteConversationTransport remoteClient(
  ChatHandler handler, {
  void Function(Map<String, dynamic> body)? tamper,
}) => RemoteConversationTransport(
  endpoint: Uri.parse('https://chat.test'),
  client: MockClient.streaming((request, bodyStream) async {
    final body =
        jsonDecode(await utf8.decodeStream(bodyStream)) as Map<String, dynamic>;
    tamper?.call(body);
    final response = await handler.handle(
      ChatRequest(
        method: request.method,
        headers: request.headers,
        body: Stream.value(
          utf8.encode(jsonEncode(body).replaceAll('"OUT_OF_RANGE"', '1e999')),
        ),
      ),
    );
    return http.StreamedResponse(
      response.body,
      response.statusCode,
      headers: response.headers,
    );
  }),
);

Conversation conversation([List<ConversationMessage> messages = const []]) =>
    Conversation(id: 'chat-1', messages: messages);

extension Turns on Conversation {
  Conversation ask(String text) => conversation([
    ...messages,
    ConversationMessage(
      id: 'user-${messages.length}',
      role: ConversationRole.user,
      parts: [TextPart(id: 'user-part-${messages.length}', text: text)],
    ),
  ]);

  /// The conversation with every open approval answered.
  Conversation answer({required bool approved, String? reason}) =>
      conversation([
        ...messages.take(messages.length - 1),
        ConversationMessage(
          id: messages.last.id,
          role: messages.last.role,
          metadata: messages.last.metadata,
          parts: [
            for (final part in messages.last.parts)
              if (part is ApprovalPart && part.status == ApprovalStatus.pending)
                ApprovalPart(
                  id: part.id,
                  callId: part.callId,
                  approvalId: part.approvalId,
                  status: approved
                      ? ApprovalStatus.approved
                      : ApprovalStatus.rejected,
                  extra: {'reason': ?reason},
                )
              else
                part,
          ],
        ),
      ]);
}

/// A message list as plain data, to compare two histories.
Object describeMessages(Iterable<Object> messages) => [
  for (final message in messages)
    switch (message) {
      ModelMessage(:final role, :final content, :final parts) => {
        'role': role.name,
        'parts': parts == null
            ? [
                {'text': content},
              ]
            : _parts(parts),
      },
      LanguageModelV4Message(:final role, :final content) => {
        'role': role.name,
        'parts': _parts(content),
      },
      _ => throw ArgumentError.value(message),
    },
];

List<Object> _parts(List<LanguageModelV4ContentPart> parts) => [
  for (final part in parts)
    if (part is! LanguageModelV4SourcePart &&
        part is! LanguageModelV4DocumentSourcePart &&
        part is! LanguageModelV4ToolApprovalRequestPart)
      switch (part) {
        LanguageModelV4TextPart(:final text, :final providerOptions) => {
          'text': text,
          'options': providerOptions,
        },
        LanguageModelV4ReasoningPart(
          :final text,
          :final signature,
          :final providerOptions,
        ) =>
          {
            'reasoning': text,
            'signature': signature,
            'options': providerOptions,
          },
        LanguageModelV4ToolCallPart() => {
          'call': part.toolCallId,
          'name': part.toolName,
          'input': part.input,
          'options': part.providerOptions,
          'providerExecuted': part.providerExecuted,
        },
        LanguageModelV4ToolResultPart(:final output) => {
          'result': part.toolCallId,
          'name': part.toolName,
          'isError': part.isError,
          'output': switch (output) {
            ToolResultOutputText(:final text) => ['text', text],
            ToolResultOutputErrorText(:final text) => ['error-text', text],
            ToolResultOutputJson(:final value) => ['json', value],
            ToolResultOutputErrorJson(:final value) => ['error-json', value],
            ToolResultOutputExecutionDenied(:final reason) => [
              'denied',
              reason,
            ],
            ToolResultOutputContent() => ['content'],
          },
          'options': part.providerOptions,
        },
        LanguageModelV4OpaquePart(:final provider, :final raw) => {
          'opaque': provider,
          'raw': raw,
        },
        LanguageModelV4FilePart(:final data, :final mediaType) => {
          'file': dataContentToBase64(data) ?? (data as DataContentUrl).url,
          'mediaType': mediaType,
          'options': part.providerOptions,
        },
        LanguageModelV4ReasoningFilePart(:final data, :final mediaType) => {
          'reasoningFile': dataContentToBase64(data),
          'mediaType': mediaType,
          'options': part.providerOptions,
        },
        LanguageModelV4ImagePart(:final image, :final mediaType) => {
          'image': dataContentToBase64(image) ?? (image as DataContentUrl).url,
          'mediaType': mediaType,
        },
        _ => throw ArgumentError.value(part),
      },
];

/// A hosted call that asks for approval, as OpenAI's MCP tool does.
const providerApprovalParts = <LanguageModelV4StreamPart>[
  StreamPartToolCall(toolCall: _hostedCall),
  StreamPartToolApprovalRequest(
    approvalRequest: LanguageModelV4ToolApprovalRequestPart(
      approvalId: 'mcpr_1',
      toolCall: _hostedCall,
    ),
  ),
  finishTools,
];

const _hostedCall = LanguageModelV4ToolCallPart(
  toolCallId: 'mcp_1',
  toolName: 'mcp',
  input: <String, dynamic>{},
  providerExecuted: true,
);
