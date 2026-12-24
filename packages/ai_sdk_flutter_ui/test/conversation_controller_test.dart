import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class _ApprovalSequenceModel extends LanguageModelV4 {
  _ApprovalSequenceModel(this.responses);

  final List<List<LanguageModelV4ContentPart>> responses;
  final seenMessages = <List<LanguageModelV4Message>>[];
  int streamCalls = 0;

  @override
  String get provider => 'test';

  @override
  String get modelId => 'approval-sequence';

  @override
  String get specificationVersion => 'v4';

  List<LanguageModelV4ContentPart> _nextResponse() {
    final index = streamCalls < responses.length
        ? streamCalls
        : responses.length - 1;
    streamCalls++;
    return responses[index];
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    seenMessages.add(List.unmodifiable(options.prompt.messages));
    final parts = <LanguageModelV4StreamPart>[];
    var index = 0;
    for (final part in _nextResponse()) {
      final id = 'part-$streamCalls-$index';
      switch (part) {
        case LanguageModelV4TextPart(:final text):
          parts
            ..add(StreamPartTextStart(id: id))
            ..add(StreamPartTextDelta(id: id, delta: text))
            ..add(StreamPartTextEnd(id: id));
        case LanguageModelV4ToolCallPart(
          :final toolCallId,
          :final toolName,
          :final input,
        ):
          parts
            ..add(StreamPartToolInputStart(id: toolCallId, toolName: toolName))
            ..add(
              StreamPartToolInputDelta(
                id: toolCallId,
                delta: jsonEncode(input),
              ),
            )
            ..add(StreamPartToolInputEnd(id: toolCallId))
            ..add(StreamPartToolCall(toolCall: part));
        default:
          throw StateError('Unsupported test response part $part');
      }
      index++;
    }
    parts.add(
      const StreamPartFinish(
        finishReason: LanguageModelV4FinishReason.stop,
        rawFinishReason: 'stop',
      ),
    );
    return LanguageModelV4StreamResult(stream: Stream.fromIterable(parts));
  }
}

class _FailAfterFirstStreamModel extends _ApprovalSequenceModel {
  _FailAfterFirstStreamModel()
    : super([
        [
          const LanguageModelV4ToolCallPart(
            toolCallId: 'approval-call',
            toolName: 'delete',
            input: {'path': '/tmp/a'},
          ),
        ],
      ]);

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) {
    if (streamCalls > 0) throw StateError('resume provider failed');
    return super.doStream(options);
  }
}

Tool<Map<String, dynamic>, String> _countedApprovalTool(
  void Function() onExecute,
) => Tool<Map<String, dynamic>, String>(
  inputSchema: Schema<Map<String, dynamic>>(
    jsonSchema: const {'type': 'object'},
    fromJson: (json) => json,
  ),
  approvalPolicy: ToolApprovalPolicy.always,
  executeDynamic: (input, options) async {
    onExecute();
    return 'done';
  },
);

Tool<Map<String, dynamic>, String> _countedTool(void Function() onExecute) =>
    Tool<Map<String, dynamic>, String>(
      inputSchema: Schema<Map<String, dynamic>>(
        jsonSchema: const {'type': 'object'},
        fromJson: (json) => json,
      ),
      executeDynamic: (input, options) async {
        onExecute();
        return 'automatic result';
      },
    );

class _ControllableModel extends LanguageModelV4 {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  String get provider => 'test';
  @override
  String get modelId => 'controllable';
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
    final stream = StreamController<LanguageModelV4StreamPart>();
    scheduleMicrotask(() {
      stream
        ..add(const StreamPartTextStart(id: 'live-text'))
        ..add(const StreamPartTextDelta(id: 'live-text', delta: 'partial'));
      if (!started.isCompleted) started.complete();
      release.future.then((_) {
        stream
          ..add(const StreamPartTextEnd(id: 'live-text'))
          ..add(
            const StreamPartFinish(
              finishReason: LanguageModelV4FinishReason.stop,
            ),
          )
          ..close();
      });
    });
    return LanguageModelV4StreamResult(stream: stream.stream);
  }
}

class _MetadataReasoningModel extends LanguageModelV4 {
  @override
  String get provider => 'test';

  @override
  String get modelId => 'metadata-reasoning';

  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(
    stream: Stream.fromIterable([
      const StreamPartReasoningStart(
        id: 'reasoning-1',
        providerMetadata: {
          'vendor': {'start': true, 'shared': 'start'},
        },
      ),
      const StreamPartReasoningDelta(
        id: 'reasoning-1',
        delta: 'trace',
        providerMetadata: {
          'vendor': {'delta': true, 'shared': 'delta'},
        },
      ),
      const StreamPartReasoningEnd(
        id: 'reasoning-1',
        signature: 'signature-1',
        providerMetadata: {
          'vendor': {'end': true, 'shared': 'end'},
        },
      ),
      const StreamPartFinish(finishReason: LanguageModelV4FinishReason.stop),
    ]),
  );
}

class _MetadataTextSequenceModel extends LanguageModelV4 {
  final seenMessages = <List<LanguageModelV4Message>>[];
  int calls = 0;

  @override
  String get provider => 'test';

  @override
  String get modelId => 'metadata-text';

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
    seenMessages.add(List.unmodifiable(options.prompt.messages));
    final first = calls++ == 0;
    final parts = first
        ? <LanguageModelV4StreamPart>[
            const StreamPartTextStart(
              id: 'text-1',
              providerMetadata: {
                'vendor': {'start': true, 'shared': 'start'},
              },
            ),
            const StreamPartTextDelta(
              id: 'text-1',
              delta: 'first',
              providerMetadata: {
                'vendor': {'delta': true, 'shared': 'delta'},
              },
            ),
            const StreamPartTextEnd(
              id: 'text-1',
              providerMetadata: {
                'vendor': {'end': true, 'shared': 'end'},
              },
            ),
          ]
        : <LanguageModelV4StreamPart>[
            const StreamPartTextStart(id: 'text-2'),
            const StreamPartTextDelta(id: 'text-2', delta: 'second'),
            const StreamPartTextEnd(id: 'text-2'),
          ];
    return LanguageModelV4StreamResult(
      stream: Stream.fromIterable([
        ...parts,
        const StreamPartFinish(finishReason: LanguageModelV4FinishReason.stop),
      ]),
    );
  }
}

class _UnsupportedConversationPart extends ConversationPart {
  _UnsupportedConversationPart()
    : super(id: 'unsupported-part', type: 'custom');

  @override
  Map<String, dynamic> toJson() => {'id': id, 'type': type};
}

ToolLoopAgent _textAgent(String text) =>
    ToolLoopAgent(model: MockLanguageModelV4(response: [mockText(text)]));

Conversation _empty() => Conversation(id: 'chat-1', messages: const []);

class _NoRetryBackend implements ConversationBackend {
  _NoRetryBackend(this.conversation, {this.failApproval = false});
  @override
  Conversation conversation;
  final bool failApproval;
  final _changes = StreamController<Conversation>.broadcast();

  @override
  Stream<Conversation> get changes => _changes.stream;

  @override
  Future<void> send(String text) async => throw StateError('send failed');

  @override
  Future<void> interrupt() async {}

  @override
  Future<void> restore(Map<String, dynamic> encoded) async {}

  @override
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) async {
    if (failApproval) throw StateError('approval failed');
  }

  @override
  Future<void> dispose() async {
    await _changes.close();
  }
}

class _FailingEditBackend extends LocalConversationBackend {
  _FailingEditBackend({required super.agent, required super.initial});

  @override
  Future<void> updateMessage(ConversationMessage message) async =>
      throw StateError('read-only');
}

class _SynchronouslyFailingEditBackend extends LocalConversationBackend {
  _SynchronouslyFailingEditBackend({
    required super.agent,
    required super.initial,
  });

  @override
  Future<void> updateMessage(ConversationMessage message) {
    throw StateError('read-only');
  }
}

/// A backend that shows [shown] instead of its conversation while it is set.
class _AheadBackend extends LocalConversationBackend {
  _AheadBackend({required super.agent, required super.initial});

  Conversation? shown;

  @override
  Conversation get conversation => shown ?? super.conversation;
}

class _DelayedEditBackend extends LocalConversationBackend {
  _DelayedEditBackend({required super.agent, required super.initial});

  final completions = <Completer<void>>[];
  final writes = <ConversationMessage>[];

  @override
  Future<void> updateMessage(ConversationMessage message) {
    writes.add(message);
    final completion = Completer<void>();
    completions.add(completion);
    return completion.future.then((_) => super.updateMessage(message));
  }
}

class _DelayedRestoreEditBackend extends LocalConversationBackend {
  _DelayedRestoreEditBackend({required super.agent, required super.initial});

  final restoreEvent = Completer<void>();
  final releaseRestore = Completer<void>();

  @override
  Future<void> restore(Map<String, dynamic> encoded) async {
    final message = conversation.messages.single;
    await super.updateMessage(
      ConversationMessage(
        id: message.id,
        role: message.role,
        status: message.status,
        parts: [TextPart(id: '${message.id}-interim', text: 'interim')],
      ),
    );
    restoreEvent.complete();
    await releaseRestore.future;
    await super.restore(encoded);
  }
}

class _StreamPartsModel extends LanguageModelV4 {
  _StreamPartsModel(this.parts);
  final List<LanguageModelV4StreamPart> parts;

  @override
  String get provider => 'test';
  @override
  String get modelId => 'stream-parts';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) => throw UnimplementedError();

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(stream: Stream.fromIterable(parts));
}

void main() {
  test(
    'conversation stream disposals do not wait for paused listeners',
    () async {
      Future<void> disposeWithPausedListener(
        Stream<dynamic> stream,
        Future<void> Function() dispose,
      ) async {
        final subscription = stream.listen((_) {})..pause();
        await dispose().timeout(const Duration(seconds: 1));
        await subscription.cancel();
      }

      final local = LocalConversationBackend(
        agent: _textAgent('unused'),
        initial: _empty(),
      );
      final controller = ConversationController(local, disposeBackend: false);
      await disposeWithPausedListener(controller.changes, controller.dispose);
      await disposeWithPausedListener(local.changes, local.dispose);

      final remote = RemoteConversationBackend(
        transport: RemoteConversationTransport(
          endpoint: Uri.parse('http://127.0.0.1:1/chat'),
        ),
        initial: _empty(),
      );
      await disposeWithPausedListener(remote.changes, remote.dispose);

      final cancellation = RemoteCancellationToken();
      await disposeWithPausedListener(
        cancellation.changes,
        cancellation.dispose,
      );
    },
  );

  test(
    'local and remote adapters normalize a scripted text turn equally',
    () async {
      final local = LocalConversationBackend(
        agent: _textAgent('hello'),
        initial: _empty(),
      );
      await local.send('hi');

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((request) async {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType('text', 'event-stream')
          ..headers.set('x-vercel-ai-ui-message-stream', 'v1');
        request.response.write(
          'data: ${jsonEncode({'type': 'start', 'messageId': 'message-2'})}\n\n'
          'data: ${jsonEncode({'type': 'text-start', 'id': 'text-0'})}\n\n'
          'data: ${jsonEncode({'type': 'text-delta', 'id': 'text-0', 'delta': 'hello'})}\n\n'
          'data: ${jsonEncode({'type': 'text-end', 'id': 'text-0'})}\n\n'
          'data: ${jsonEncode({'type': 'finish'})}\n\n'
          'data: [DONE]\n\n',
        );
        await request.response.close();
      });
      final remote = RemoteConversationBackend(
        transport: RemoteConversationTransport(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
        ),
        initial: _empty(),
      );
      await remote.send('hi');

      expect(remote.conversation, local.conversation);
      expect(remote.conversation.messages.map((m) => m.id), [
        'message-1',
        'message-2',
      ]);
      await local.dispose();
      await remote.dispose();
    },
  );

  test(
    'local backend carries lossless typed history into the next turn',
    () async {
      final model = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'next answer')],
      ]);
      final initial = Conversation(
        id: 'lossless-local',
        messages: [
          ConversationMessage(
            id: 'assistant-1',
            role: ConversationRole.assistant,
            parts: [
              ToolCallPart(
                id: 'call-part',
                callId: 'call-1',
                name: 'search',
                arguments: {'q': 'dart'},
                providerExecuted: true,
                providerOptions: {
                  'vendor': {'trace': 't-1'},
                },
              ),
              ToolResultPart(
                id: 'result-part',
                callId: 'call-1',
                toolName: 'search',
                output: {'ok': true},
                outputKind: 'json',
                preliminary: true,
                isDynamic: true,
                providerOptions: {
                  'vendor': {'requestId': 'r-1'},
                },
              ),
              ReasoningFilePart(
                id: 'reasoning-file',
                data: ConversationFileBytes(Uint8List.fromList([1, 2, 255])),
                mimeType: 'application/octet-stream',
                name: 'trace.bin',
              ),
              DocumentSourcePart(
                id: 'doc-source',
                sourceId: 'provider-document-1',
                mediaType: 'application/pdf',
                title: 'Paper',
                providerMetadata: {
                  'vendor': {'documentId': 'doc-1'},
                },
              ),
              SourcePart(
                id: 'source-part-1',
                sourceId: 'provider-source-1',
                uri: 'https://example.test/source',
                title: 'Citation',
              ),
              UnknownPart(
                id: 'opaque-part',
                type: 'opaque',
                raw: {
                  'id': 'opaque-part',
                  'type': 'opaque',
                  'provider': 'vendor-x',
                  'raw': ['opaque', 3],
                },
              ),
            ],
          ),
        ],
      );
      final restored = ConversationCodec.decode(
        jsonDecode(jsonEncode(ConversationCodec.encode(initial)))
            as Map<String, dynamic>,
      );
      expect(
        restored.messages.single.parts
            .whereType<DocumentSourcePart>()
            .single
            .sourceId,
        'provider-document-1',
      );
      expect(
        restored.messages.single.parts.whereType<SourcePart>().single.sourceId,
        'provider-source-1',
      );
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(model: model),
        initial: restored,
      );

      await backend.send('continue');

      final assistant = model.seenMessages.single.singleWhere(
        (message) => message.role == LanguageModelV4Role.assistant,
      );
      final parts = assistant.content;
      final call = parts.whereType<LanguageModelV4ToolCallPart>().single;
      expect(call.toolCallId, 'call-1');
      expect(call.providerExecuted, isTrue);
      expect(call.providerOptions?['vendor'], {'trace': 't-1'});
      final result = parts.whereType<LanguageModelV4ToolResultPart>().single;
      expect(result.output, isA<ToolResultOutputJson>());
      expect(result.preliminary, isTrue);
      expect(result.isDynamic, isTrue);
      expect(result.providerOptions?['vendor'], {'requestId': 'r-1'});
      final file = parts.whereType<LanguageModelV4ReasoningFilePart>().single;
      expect((file.data as DataContentBytes).bytes, [1, 2, 255]);
      expect(file.filename, 'trace.bin');
      final document = parts
          .whereType<LanguageModelV4DocumentSourcePart>()
          .single;
      expect(document.id, 'provider-document-1');
      expect(document.providerMetadata?['vendor'], {'documentId': 'doc-1'});
      final source = parts.whereType<LanguageModelV4SourcePart>().single;
      expect(source.id, 'provider-source-1');
      final opaque = parts.whereType<LanguageModelV4OpaquePart>().single;
      expect(opaque.provider, 'vendor-x');
      expect(opaque.raw, ['opaque', 3]);
      await backend.dispose();
    },
  );

  test(
    'approval resume failure settles the assistant turn as failed',
    () async {
      final model = _FailAfterFirstStreamModel();
      var executions = 0;
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          tools: {'delete': _countedApprovalTool(() => executions++)},
        ),
        initial: _empty(),
      );

      await backend.send('delete the file');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      final approval = backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .single;
      await backend.respondToApproval(
        approvalId: approval.approvalId!,
        approved: true,
      );
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.failed,
      );

      expect(executions, 1);
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );
      await backend.dispose();
    },
  );

  test('replays tool-role and URI-only file history', () async {
    final model = _ApprovalSequenceModel([
      [const LanguageModelV4TextPart(text: 'continued')],
    ]);
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(model: model),
      initial: Conversation(
        id: 'replay-history',
        messages: [
          ConversationMessage(
            id: 'assistant-call',
            role: ConversationRole.assistant,
            parts: [
              ToolCallPart(
                id: 'call-part',
                callId: 'call-1',
                name: 'lookup',
                arguments: const {},
              ),
            ],
          ),
          ConversationMessage(
            id: 'tool-history',
            role: ConversationRole.tool,
            parts: [
              ToolResultPart(
                id: 'tool-output',
                callId: 'call-1',
                output: {'ok': true},
                outputKind: 'json',
              ),
            ],
          ),
          ConversationMessage(
            id: 'assistant-history',
            role: ConversationRole.assistant,
            parts: [
              FilePart(
                id: 'uri-file',
                uri: 'https://example.com/file',
                mimeType: 'application/octet-stream',
              ),
            ],
          ),
        ],
      ),
    );

    await backend.send('continue');

    final messages = model.seenMessages.single;
    expect(messages[1].role, LanguageModelV4Role.tool);
    final file = messages[2].content
        .whereType<LanguageModelV4FilePart>()
        .single;
    expect(
      (file.data as DataContentUrl).url,
      Uri.parse('https://example.com/file'),
    );
    await backend.dispose();
  });

  test(
    'rejects malformed persisted tool content before provider dispatch',
    () async {
      final invalidParts = [
        {'type': 'custom'},
        {
          'type': 'redacted_reasoning',
          'data': {'kind': 'url', 'url': 'https://example.com'},
        },
        {
          'type': 'image',
          'data': {'kind': 'custom'},
        },
        {'type': 'text', 'text': 'bad metadata', 'providerOptions': 'invalid'},
        {'type': 'image', 'data': 'invalid'},
        {
          'type': 'image',
          'data': {'kind': 'bytes'},
        },
      ];
      for (final part in invalidParts) {
        final model = _ApprovalSequenceModel([
          [const LanguageModelV4TextPart(text: 'unused')],
        ]);
        final backend = LocalConversationBackend(
          agent: ToolLoopAgent(model: model),
          initial: Conversation(
            id: 'malformed-tool-content',
            messages: [
              ConversationMessage(
                id: 'assistant-call',
                role: ConversationRole.assistant,
                parts: [
                  ToolCallPart(
                    id: 'call-part',
                    callId: 'call-1',
                    name: 'lookup',
                    arguments: const {},
                  ),
                ],
              ),
              ConversationMessage(
                id: 'tool-history',
                role: ConversationRole.tool,
                parts: [
                  ToolResultPart(
                    id: 'bad-content',
                    callId: 'call-1',
                    output: [part],
                    outputKind: 'content',
                  ),
                ],
              ),
            ],
          ),
        );

        await backend.send('continue');

        expect(model.streamCalls, 0);
        expect(
          backend.conversation.messages.last.status,
          ConversationMessageStatus.failed,
        );
        await backend.dispose();
      }
    },
  );

  test(
    'accumulates reasoning provider metadata across stream events',
    () async {
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(model: _MetadataReasoningModel()),
        initial: _empty(),
      );

      await backend.send('trace');

      final reasoning = backend.conversation.messages
          .expand((message) => message.parts)
          .whereType<ReasoningPart>()
          .single;
      expect(reasoning.text, 'trace');
      expect(reasoning.signature, 'signature-1');
      expect(reasoning.metadata, {
        'vendor': {'start': true, 'delta': true, 'end': true, 'shared': 'end'},
      });
      expect(reasoning.providerOptions, reasoning.metadata);
      await backend.dispose();
    },
  );

  test('persists text provider metadata into the next local request', () async {
    final model = _MetadataTextSequenceModel();
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(model: model),
      initial: _empty(),
    );

    await backend.send('first');
    final firstText = backend.conversation.messages
        .where((message) => message.role == ConversationRole.assistant)
        .expand((message) => message.parts)
        .whereType<TextPart>()
        .singleWhere((part) => part.text == 'first');
    expect(firstText.providerOptions, {
      'vendor': {'start': true, 'delta': true, 'end': true, 'shared': 'end'},
    });

    await backend.send('second');
    final replayedAssistant = model.seenMessages[1].singleWhere(
      (message) => message.role == LanguageModelV4Role.assistant,
    );
    final replayedText = replayedAssistant.content
        .whereType<LanguageModelV4TextPart>()
        .single;
    expect(replayedText.providerOptions, firstText.providerOptions);
    await backend.dispose();
  });

  test(
    'unsupported conversation parts fail before provider dispatch',
    () async {
      final model = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'unexpected')],
      ]);
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(model: model),
        initial: Conversation(
          id: 'unsupported-history',
          messages: [
            ConversationMessage(
              id: 'assistant-1',
              role: ConversationRole.assistant,
              parts: [_UnsupportedConversationPart()],
            ),
          ],
        ),
      );

      await backend.send('continue');

      expect(model.streamCalls, 0);
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );
      await backend.dispose();
    },
  );

  test(
    'remote approval resumes once and preserves the conversation history',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      var requests = 0;
      final requestBodies = <Map<String, dynamic>>[];
      server.listen((request) async {
        requests++;
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        requestBodies.add(body);
        final messages = (body['messages'] as List)
            .cast<Map<String, dynamic>>();
        final parts = messages
            .expand(
              (message) =>
                  (message['parts'] as List).cast<Map<String, dynamic>>(),
            )
            .toList();
        final approved = parts
            .where((part) => (part['type'] as String).startsWith('tool-'))
            .map((part) => part['approval'])
            .whereType<Map<String, dynamic>>()
            .any((approval) => approval['approved'] == true);
        final events = requests == 1
            ? [
                {'type': 'start', 'messageId': 'assistant-1'},
                {
                  'type': 'tool-input-available',
                  'toolCallId': 'call-1',
                  'toolName': 'delete',
                  'input': {'path': '/tmp/example'},
                },
                {
                  'type': 'tool-approval-request',
                  'approvalId': 'remote-approval-1',
                  'toolCallId': 'call-1',
                },
                {'type': 'finish'},
              ]
            : [
                {'type': 'start', 'messageId': 'assistant-1'},
                {
                  'type': 'tool-input-available',
                  'toolCallId': 'call-1',
                  'toolName': 'delete',
                  'input': {'path': '/tmp/example'},
                },
                {
                  'type': approved
                      ? 'tool-output-available'
                      : 'tool-output-denied',
                  'toolCallId': 'call-1',
                  if (approved) 'output': {'ok': true},
                },
                {'type': 'text-start', 'id': 'answer-1'},
                {
                  'type': 'text-delta',
                  'id': 'answer-1',
                  'delta': approved ? 'approved answer' : 'denied answer',
                },
                {'type': 'text-end', 'id': 'answer-1'},
                {'type': 'finish'},
              ];
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType('text', 'event-stream')
          ..headers.set('x-vercel-ai-ui-message-stream', 'v1');
        for (final event in events) {
          request.response.write('data: ${jsonEncode(event)}\n\n');
        }
        request.response.write('data: [DONE]\n\n');
        await request.response.close();
      });

      final backend = RemoteConversationBackend(
        transport: RemoteConversationTransport(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
        ),
        initial: _empty(),
      );
      await backend.send('delete it');
      final pending = backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .single;
      expect(pending.approvalId, 'remote-approval-1');
      await backend.respondToApproval(
        approvalId: 'remote-approval-other',
        approved: true,
      );
      expect(
        backend.conversation.messages.last.parts
            .whereType<ApprovalPart>()
            .single
            .status,
        ApprovalStatus.pending,
      );

      final first = backend.respondToApproval(
        approvalId: pending.approvalId!,
        approved: true,
        reason: 'approved by test',
      );
      final duplicate = backend.respondToApproval(
        approvalId: pending.approvalId!,
        approved: true,
      );
      await Future.wait([first, duplicate]);

      expect(requests, 2);
      final resumedMessages = requestBodies[1]['messages'] as List;
      expect(resumedMessages, hasLength(2));
      expect(
        (resumedMessages.first as Map<String, dynamic>)['id'],
        'message-1',
      );
      final resumedTool =
          (resumedMessages.last as Map<String, dynamic>)['parts'] as List;
      final wireTool = resumedTool.cast<Map<String, dynamic>>().singleWhere(
        (part) => (part['type'] as String).startsWith('tool-'),
      );
      expect((wireTool['approval'] as Map)['id'], 'remote-approval-1');
      expect((wireTool['approval'] as Map)['approved'], isTrue);
      expect((wireTool['approval'] as Map)['reason'], 'approved by test');
      expect(backend.conversation.messages.map((message) => message.id), [
        'message-1',
        'assistant-1',
      ]);
      expect(
        backend.conversation.messages.last.parts
            .whereType<TextPart>()
            .single
            .text,
        'approved answer',
      );
      expect(
        backend.conversation.messages.last.parts
            .whereType<ToolResultPart>()
            .single
            .output,
        {'ok': true},
      );
      await backend.dispose();
    },
  );

  test(
    'restore is pure, preserves unknown parts, and keeps IDs stable',
    () async {
      final backend = LocalConversationBackend(
        agent: _textAgent('unused'),
        initial: _empty(),
      );
      final snapshot = Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'message-1',
            role: ConversationRole.assistant,
            status: ConversationMessageStatus.pendingApproval,
            parts: [
              ToolCallPart(
                id: 'part-call',
                callId: 'call-1',
                name: 'secure',
                arguments: const {'x': 1},
              ),
              ApprovalPart(
                id: 'part-approval',
                callId: 'call-1',
                status: ApprovalStatus.pending,
              ),
              UnknownPart(
                id: 'part-provider',
                type: 'provider-file',
                raw: const {
                  'id': 'part-provider',
                  'type': 'provider-file',
                  'payload': {'opaque': true},
                },
              ),
            ],
          ),
        ],
      );
      await backend.restore(ConversationCodec.encode(snapshot));
      expect(backend.conversation, snapshot);
      expect(
        backend.conversation.messages.single.parts,
        snapshot.messages.single.parts,
      );
      await backend.dispose();
    },
  );

  test('interrupt preserves partial snapshot and blocks late output', () async {
    final model = _ControllableModel();
    final initial = Conversation(
      id: 'chat-1',
      messages: [
        ConversationMessage(
          id: 'message-2',
          role: ConversationRole.user,
          parts: [TextPart(id: 'system-part', text: 'system')],
        ),
      ],
    );
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(model: model),
      initial: initial,
    );
    final snapshots = <Conversation>[];
    final subscription = backend.changes.listen(snapshots.add);
    final send = backend.send('hi');
    await model.started.future;
    await Future<void>.delayed(Duration.zero);
    expect(snapshots.last.messages.last.parts.single, isA<TextPart>());
    expect(
      (snapshots.last.messages.last.parts.single as TextPart).id,
      'text-0',
    );
    await backend.interrupt();
    await send;
    final interrupted = backend.conversation.messages.last;
    expect(interrupted.status, ConversationMessageStatus.interrupted);
    expect((interrupted.parts.single as TextPart).text, 'partial');
    expect(
      ConversationCodec.decode(ConversationCodec.encode(backend.conversation)),
      backend.conversation,
    );
    final count = snapshots.length;
    if (!model.release.isCompleted) model.release.complete();
    await Future<void>.delayed(Duration.zero);
    expect(snapshots.length, count);
    await subscription.cancel();
    await backend.dispose();
  });

  test('restored remote approval resumes with the restored IDs', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var requests = 0;
    server.listen((request) async {
      requests++;
      await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType('text', 'event-stream')
        ..headers.set('x-vercel-ai-ui-message-stream', 'v1')
        ..write(
          'data: ${jsonEncode({'type': 'start', 'messageId': 'assistant-restored'})}\n\n',
        )
        ..write(
          'data: ${jsonEncode({'type': 'text-start', 'id': 'answer-restored'})}\n\n',
        )
        ..write(
          'data: ${jsonEncode({'type': 'text-delta', 'id': 'answer-restored', 'delta': 'resumed'})}\n\n',
        )
        ..write(
          'data: ${jsonEncode({'type': 'text-end', 'id': 'answer-restored'})}\n\n',
        )
        ..write('data: ${jsonEncode({'type': 'finish'})}\n\n')
        ..write('data: [DONE]\n\n');
      await request.response.close();
    });
    final backend = RemoteConversationBackend(
      transport: RemoteConversationTransport(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
      ),
      initial: _empty(),
    );
    final restored = Conversation(
      id: 'chat-1',
      messages: [
        ConversationMessage(
          id: 'assistant-restored',
          role: ConversationRole.assistant,
          status: ConversationMessageStatus.pendingApproval,
          parts: [
            ToolCallPart(
              id: 'call-part-restored',
              callId: 'call-restored',
              name: 'delete',
              arguments: const {'path': '/tmp/restored'},
            ),
            ApprovalPart(
              id: 'approval-part-restored',
              approvalId: 'approval-restored',
              callId: 'call-restored',
              status: ApprovalStatus.pending,
            ),
          ],
        ),
      ],
    );
    await backend.restore(ConversationCodec.encode(restored));
    await backend.respondToApproval(
      approvalId: 'approval-restored',
      approved: false,
      reason: 'restored denial',
    );
    expect(requests, 1);
    expect(backend.conversation.messages.first.id, 'assistant-restored');
    expect(
      backend.conversation.messages.last.parts
          .whereType<TextPart>()
          .single
          .text,
      'resumed',
    );
    await backend.dispose();
  });

  test(
    'restored approval uses its approval ID when the part ID differs',
    () async {
      final model = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'resumed')],
      ]);
      var executions = 0;
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          approvalPolicyRevision: 'v1',
          tools: {'delete': _countedApprovalTool(() => executions++)},
        ),
        initial: _empty(),
      );
      final restored = Conversation(
        id: 'arbitrary-approval-part-id',
        messages: [
          ConversationMessage(
            id: 'user-1',
            role: ConversationRole.user,
            parts: [TextPart(id: 'user-text', text: 'delete it')],
          ),
          ConversationMessage(
            id: 'assistant-1',
            role: ConversationRole.assistant,
            status: ConversationMessageStatus.pendingApproval,
            parts: [
              ToolCallPart(
                id: 'call-part',
                callId: 'call-1',
                name: 'delete',
                arguments: const {'path': '/tmp/a'},
              ),
              ApprovalPart(
                id: 'part-42',
                approvalId: 'approval-A',
                callId: 'call-1',
                toolName: 'delete',
                argumentsFingerprint: '{"path":"/tmp/a"}',
                policyVersion: 'v1',
                status: ApprovalStatus.pending,
                extra: {
                  'vendor': {'binding': 'kept'},
                },
              ),
              ToolCallPart(
                id: 'call-part-2',
                callId: 'call-2',
                name: 'delete',
                arguments: const {'path': '/tmp/b'},
              ),
              ApprovalPart(
                id: 'approval-fallback',
                callId: 'call-2',
                toolName: 'delete',
                argumentsFingerprint: '{"path":"/tmp/b"}',
                policyVersion: 'v1',
                status: ApprovalStatus.pending,
                extra: {
                  'vendor': {'fallback': 'kept'},
                },
              ),
            ],
          ),
        ],
      );
      await backend.restore(ConversationCodec.encode(restored));
      await backend.respondToApproval(approvalId: 'approval-A', approved: true);
      await backend.respondToApproval(
        approvalId: 'approval-fallback',
        approved: true,
      );
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.complete,
      );
      expect(executions, 2);
      final approvals = backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .toList();
      expect(approvals.map((part) => part.status), [
        ApprovalStatus.approved,
        ApprovalStatus.approved,
      ]);
      expect(approvals.first.extra['vendor'], {'binding': 'kept'});
      expect(approvals.last.extra['vendor'], {'fallback': 'kept'});
      await backend.dispose();
    },
  );

  test('remote failures settle only the latest assistant turn', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var requests = 0;
    server.listen((request) async {
      requests++;
      if (requests == 1) {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType('text', 'event-stream')
          ..headers.set('x-vercel-ai-ui-message-stream', 'v1')
          ..write(
            'data: ${jsonEncode({'type': 'start', 'messageId': 'assistant-failed'})}\n\n',
          );
        await request.response.flush();
        request.response.write('data: not-json\n\n');
      } else {
        request.response.statusCode = 500;
      }
      await request.response.close();
    });
    RemoteConversationBackend backend() => RemoteConversationBackend(
      transport: RemoteConversationTransport(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
      ),
      initial: _empty(),
    );

    final started = backend();
    await expectLater(started.send('fail after start'), throwsA(anything));
    expect(
      started.conversation.messages.last.status,
      ConversationMessageStatus.failed,
    );
    await started.dispose();

    final noAssistant = backend();
    await expectLater(noAssistant.send('fail before start'), throwsA(anything));
    expect(noAssistant.conversation.messages, hasLength(1));
    expect(
      noAssistant.conversation.messages.single.role,
      ConversationRole.user,
    );
    await noAssistant.dispose();

    final noUser = backend();
    await noUser.restore(
      ConversationCodec.encode(
        Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'assistant-pending',
              role: ConversationRole.assistant,
              status: ConversationMessageStatus.pendingApproval,
              parts: [
                ToolCallPart(
                  id: 'call-part',
                  callId: 'call-1',
                  name: 'lookup',
                  arguments: const {},
                ),
                ApprovalPart(
                  id: 'approval-part',
                  approvalId: 'approval-1',
                  callId: 'call-1',
                  status: ApprovalStatus.pending,
                ),
              ],
            ),
          ],
        ),
      ),
    );
    await expectLater(
      noUser.respondToApproval(approvalId: 'approval-1', approved: true),
      throwsA(anything),
    );
    // The answer reached nobody, so the question is open again.
    expect(
      noUser.conversation.messages.single.status,
      ConversationMessageStatus.pendingApproval,
    );
    await noUser.dispose();
  });

  test(
    'chained approvals retain complete history and one result per call',
    () async {
      const firstCall = LanguageModelV4ToolCallPart(
        toolCallId: 'call-first',
        toolName: 'deleteFile',
        input: {'path': '/tmp/first'},
      );
      const secondCall = LanguageModelV4ToolCallPart(
        toolCallId: 'call-second',
        toolName: 'deleteFile',
        input: {'path': '/tmp/second'},
      );
      final model = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'first phase'), firstCall],
        [const LanguageModelV4TextPart(text: 'second phase'), secondCall],
        [const LanguageModelV4TextPart(text: 'complete')],
      ]);
      var executions = 0;
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          tools: {'deleteFile': _countedApprovalTool(() => executions++)},
        ),
        initial: _empty(),
      );

      await backend.send('run the approved steps');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      Future<void> approveCall(String callId) async {
        final approval = backend.conversation.messages.last.parts
            .whereType<ApprovalPart>()
            .singleWhere((part) => part.callId == callId);
        await backend.respondToApproval(
          approvalId: approval.approvalId!,
          approved: true,
        );
      }

      await approveCall('call-first');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      await approveCall('call-second');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
                ConversationMessageStatus.complete &&
            backend.conversation.messages.last.parts.whereType<TextPart>().any(
              (part) => part.text == 'complete',
            ),
      );

      expect(executions, 2);
      final assistant = backend.conversation.messages.last;
      expect(assistant.parts.whereType<TextPart>().map((part) => part.text), [
        'first phase',
        'second phase',
        'complete',
      ]);
      expect(
        assistant.parts.whereType<ToolCallPart>().map((part) => part.callId),
        ['call-first', 'call-second'],
      );
      expect(
        assistant.parts.whereType<ToolResultPart>().map((part) => part.callId),
        ['call-first', 'call-second'],
      );
      expect(
        assistant.parts.map(
          (part) => switch (part) {
            TextPart(:final text) => 'text:$text',
            ToolCallPart(:final callId) => 'call:$callId',
            ApprovalPart(:final callId) => 'approval:$callId',
            ToolResultPart(:final callId) => 'result:$callId',
            _ => part.type,
          },
        ),
        [
          'text:first phase',
          'call:call-first',
          'approval:call-first',
          'result:call-first',
          'text:second phase',
          'call:call-second',
          'approval:call-second',
          'result:call-second',
          'text:complete',
        ],
      );
      for (final prompt in model.seenMessages.skip(1)) {
        final results = prompt
            .expand((message) => message.content)
            .whereType<LanguageModelV4ToolResultPart>()
            .map((part) => part.toolCallId)
            .toList();
        expect(results.toSet(), containsAll(['call-first']));
        if (prompt == model.seenMessages.last) {
          expect(results, ['call-first', 'call-second']);
        }
      }

      await backend.send('follow up');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
                ConversationMessageStatus.complete &&
            backend.conversation.messages.last.parts.whereType<TextPart>().any(
              (part) => part.text == 'complete',
            ),
      );
      final laterPrompt = model.seenMessages.last;
      expect(laterPrompt.map((message) => message.role), [
        LanguageModelV4Role.user,
        LanguageModelV4Role.assistant,
        LanguageModelV4Role.tool,
        LanguageModelV4Role.assistant,
        LanguageModelV4Role.tool,
        LanguageModelV4Role.assistant,
        LanguageModelV4Role.user,
      ]);
      expect(
        laterPrompt[1].content.map(
          (part) => switch (part) {
            LanguageModelV4TextPart(:final text) => 'text:$text',
            LanguageModelV4ToolCallPart(:final toolCallId) =>
              'call:$toolCallId',
            _ => part.runtimeType.toString(),
          },
        ),
        ['text:first phase', 'call:call-first'],
      );
      expect(
        laterPrompt[2].content.whereType<LanguageModelV4ToolResultPart>().map(
          (part) => part.toolCallId,
        ),
        ['call-first'],
      );
      expect(
        laterPrompt[3].content.map(
          (part) => switch (part) {
            LanguageModelV4TextPart(:final text) => 'text:$text',
            LanguageModelV4ToolCallPart(:final toolCallId) =>
              'call:$toolCallId',
            _ => part.runtimeType.toString(),
          },
        ),
        ['text:second phase', 'call:call-second'],
      );
      expect(
        laterPrompt[4].content.whereType<LanguageModelV4ToolResultPart>().map(
          (part) => part.toolCallId,
        ),
        ['call-second'],
      );
      expect(
        laterPrompt[5].content.whereType<LanguageModelV4TextPart>().single.text,
        'complete',
      );
      final laterResults = laterPrompt
          .expand((message) => message.content)
          .whereType<LanguageModelV4ToolResultPart>()
          .map((part) => part.toolCallId)
          .toList();
      expect(laterResults, ['call-first', 'call-second']);
      expect(
        laterPrompt
            .expand((message) => message.content)
            .whereType<LanguageModelV4TextPart>()
            .map((part) => part.text),
        containsAll(['first phase', 'second phase', 'complete']),
      );
      await backend.dispose();
    },
  );

  test(
    'mixed automatic and approval replay keeps each tool result in one role',
    () async {
      const automaticCall = LanguageModelV4ToolCallPart(
        toolCallId: 'call-auto',
        toolName: 'lookup',
        input: {'q': 'dart'},
      );
      const approvalCall = LanguageModelV4ToolCallPart(
        toolCallId: 'call-delete',
        toolName: 'delete',
        input: {'path': '/tmp/a'},
      );
      final model = _ApprovalSequenceModel([
        [automaticCall, approvalCall],
        [const LanguageModelV4TextPart(text: 'complete')],
      ]);
      var automaticExecutions = 0;
      var approvalExecutions = 0;
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: model,
          tools: {
            'lookup': _countedTool(() => automaticExecutions++),
            'delete': _countedApprovalTool(() => approvalExecutions++),
          },
        ),
        initial: _empty(),
      );

      await backend.send('look up then delete');
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      final approval = backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .single;
      await backend.respondToApproval(
        approvalId: approval.approvalId!,
        approved: true,
      );
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.complete,
      );

      expect(automaticExecutions, 1);
      expect(approvalExecutions, 1);
      final resumedPrompt = model.seenMessages.last;
      final resultRoles = <String, List<LanguageModelV4Role>>{};
      for (final message in resumedPrompt) {
        for (final result
            in message.content.whereType<LanguageModelV4ToolResultPart>()) {
          resultRoles
              .putIfAbsent(result.toolCallId, () => [])
              .add(message.role);
        }
      }
      expect(resultRoles['call-auto'], [LanguageModelV4Role.tool]);
      expect(resultRoles['call-delete'], [LanguageModelV4Role.tool]);
      await backend.dispose();
    },
  );

  test(
    'restoring between chained approvals does not rerun completed tools',
    () async {
      const firstCall = LanguageModelV4ToolCallPart(
        toolCallId: 'restore-first',
        toolName: 'deleteFile',
        input: {'path': '/tmp/first'},
      );
      const deniedCall = LanguageModelV4ToolCallPart(
        toolCallId: 'restore-denied',
        toolName: 'deleteFile',
        input: {'path': '/tmp/denied'},
      );
      const secondCall = LanguageModelV4ToolCallPart(
        toolCallId: 'restore-second',
        toolName: 'deleteFile',
        input: {'path': '/tmp/second'},
      );
      final firstModel = _ApprovalSequenceModel([
        [firstCall, deniedCall],
        [secondCall],
      ]);
      final originalExecutions = <String>[];
      Tool<Map<String, dynamic>, String> trackedTool(List<String> executions) =>
          Tool<Map<String, dynamic>, String>(
            inputSchema: Schema<Map<String, dynamic>>(
              jsonSchema: const {'type': 'object'},
              fromJson: (json) => json,
            ),
            approvalPolicy: ToolApprovalPolicy.always,
            executeDynamic: (input, options) async {
              final path = (input as Map<String, dynamic>)['path'] as String;
              executions.add(path);
              if (path == '/tmp/first') throw StateError('first tool failed');
              return 'done';
            },
          );
      final original = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: firstModel,
          tools: {'deleteFile': trackedTool(originalExecutions)},
        ),
        initial: _empty(),
      );
      await original.send('run both steps');
      await pumpUntil(
        () =>
            original.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      final firstApprovals = original.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .toList();
      final firstApproval = firstApprovals.singleWhere(
        (part) => part.callId == 'restore-first',
      );
      final deniedApproval = firstApprovals.singleWhere(
        (part) => part.callId == 'restore-denied',
      );
      await original.respondToApproval(
        approvalId: firstApproval.approvalId!,
        approved: true,
      );
      await original.respondToApproval(
        approvalId: deniedApproval.approvalId!,
        approved: false,
        reason: 'not authorized',
      );
      await pumpUntil(
        () =>
            original.conversation.messages.last.status ==
                ConversationMessageStatus.pendingApproval &&
            original.conversation.messages.last.parts
                .whereType<ApprovalPart>()
                .any((part) => part.callId == 'restore-second'),
      );
      expect(originalExecutions, ['/tmp/first']);
      final beforeRestore = original.conversation.messages.last;
      final beforeRestoreResults = beforeRestore.parts
          .whereType<ToolResultPart>()
          .toList();
      expect(beforeRestoreResults.map((part) => part.callId), [
        'restore-first',
        'restore-denied',
      ]);
      expect(
        beforeRestoreResults
            .singleWhere((part) => part.callId == 'restore-first')
            .isError,
        isTrue,
      );
      expect(
        beforeRestoreResults
            .singleWhere((part) => part.callId == 'restore-denied')
            .executionDeniedReason,
        'not authorized',
      );

      final restoredModel = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'restored complete')],
      ]);
      final restoredExecutions = <String>[];
      final restored = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: restoredModel,
          tools: {'deleteFile': trackedTool(restoredExecutions)},
        ),
        initial: _empty(),
      );
      await restored.restore(ConversationCodec.encode(original.conversation));
      final restoredPending = restored.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .singleWhere((part) => part.callId == 'restore-second');
      await restored.respondToApproval(
        approvalId: restoredPending.approvalId!,
        approved: true,
      );
      await pumpUntil(
        () =>
            restored.conversation.messages.last.status ==
                ConversationMessageStatus.complete &&
            restored.conversation.messages.last.parts.whereType<TextPart>().any(
              (part) => part.text == 'restored complete',
            ),
      );

      expect(restoredExecutions, ['/tmp/second']);
      final restoredResults = restored.conversation.messages.last.parts
          .whereType<ToolResultPart>()
          .toList();
      expect(restoredResults.map((part) => part.callId), [
        'restore-first',
        'restore-denied',
        'restore-second',
      ]);
      expect(
        restoredResults
            .singleWhere((part) => part.callId == 'restore-first')
            .isError,
        isTrue,
      );
      expect(
        restoredResults
            .singleWhere((part) => part.callId == 'restore-denied')
            .executionDeniedReason,
        'not authorized',
      );
      final restoredPrompt = restoredModel.seenMessages.single;
      expect(
        restoredPrompt
            .expand((message) => message.content)
            .map(
              (part) => switch (part) {
                LanguageModelV4TextPart(:final text) => 'text:$text',
                LanguageModelV4ToolCallPart(:final toolCallId) =>
                  'call:$toolCallId',
                LanguageModelV4ToolResultPart(:final toolCallId) =>
                  'result:$toolCallId',
                _ => part.runtimeType.toString(),
              },
            ),
        containsAllInOrder([
          'call:restore-first',
          'call:restore-denied',
          'result:restore-first',
          'result:restore-denied',
          'call:restore-second',
          'result:restore-second',
        ]),
      );
      await original.dispose();
      await restored.dispose();
    },
  );

  test(
    'persists a pending approval and resumes it exactly once after restore',
    () async {
      final first = LocalConversationBackend(
        agent: approvalAgent(repeatCallAfterApproval: false),
        initial: _empty(),
      );
      await first.send('delete it');
      final encoded = ConversationCodec.encode(first.conversation);
      final second = LocalConversationBackend(
        agent: approvalAgent(
          repeatCallAfterApproval: false,
          continuationOnly: true,
        ),
        initial: _empty(),
      );
      await second.restore(encoded);
      final pending = second.conversation.messages.singleWhere(
        (message) =>
            message.status == ConversationMessageStatus.pendingApproval,
      );
      final approval = pending.parts.whereType<ApprovalPart>().single;
      await second.respondToApproval(
        approvalId: approval.approvalId!,
        approved: true,
      );
      await pumpUntil(
        () => second.conversation.messages.any(
          (message) =>
              message.status == ConversationMessageStatus.complete &&
              message.parts.whereType<TextPart>().any(
                (part) => part.text == 'final answer',
              ),
        ),
      );
      expect(
        second.conversation.messages
            .expand((message) => message.parts)
            .whereType<TextPart>()
            .any((part) => part.text == 'final answer'),
        isTrue,
      );
      await first.dispose();
      await second.dispose();
    },
  );

  test(
    'restored approval replays the complete provider content tree',
    () async {
      final continuation = _ApprovalSequenceModel([
        [const LanguageModelV4TextPart(text: 'resumed')],
      ]);
      var executions = 0;
      final backend = LocalConversationBackend(
        agent: ToolLoopAgent(
          model: continuation,
          maxSteps: 2,
          approvalPolicyRevision: 'v1',
          tools: {'delete': _countedApprovalTool(() => executions++)},
        ),
        initial: _empty(),
      );
      final snapshot = Conversation(
        id: 'rich-replay',
        messages: [
          ConversationMessage(
            id: 'user-1',
            role: ConversationRole.user,
            parts: [TextPart(id: 'user-text', text: 'delete it')],
          ),
          ConversationMessage(
            id: 'assistant-1',
            role: ConversationRole.assistant,
            status: ConversationMessageStatus.pendingApproval,
            parts: [
              TextPart(
                id: 'assistant-text',
                text: 'I will delete it',
                providerOptions: {
                  'vendor': {'segment': 'answer'},
                },
              ),
              ReasoningPart(
                id: 'assistant-reasoning',
                text: 'checking permissions',
                signature: 'sig-replay',
                providerOptions: {
                  'vendor': {'trace': 'trace-1'},
                },
              ),
              ImagePart(
                id: 'assistant-image',
                data: ConversationFileBytes(Uint8List.fromList([1, 2, 3])),
                mimeType: 'image/png',
                providerOptions: {
                  'vendor': {'image': 'img-1'},
                },
              ),
              RedactedReasoningPart(
                id: 'assistant-redacted',
                data: Uint8List.fromList([4, 5, 6]),
                providerOptions: {
                  'vendor': {'redacted': true},
                },
              ),
              FilePart(
                id: 'assistant-file',
                data: ConversationFileProviderReference(
                  namespace: 'vendor',
                  id: 'file-1',
                ),
                mimeType: 'application/pdf',
                name: 'report.pdf',
                providerOptions: {
                  'vendor': {'file': 'file-1'},
                },
              ),
              SourcePart(
                id: 'assistant-source',
                uri: 'https://example.com/source',
                title: 'Source',
                providerMetadata: {
                  'vendor': {'citation': 'cite-1'},
                },
              ),
              UnknownPart(
                id: 'assistant-opaque',
                type: 'opaque',
                raw: {
                  'id': 'assistant-opaque',
                  'type': 'opaque',
                  'provider': 'vendor',
                  'raw': {'token': 'opaque-1'},
                },
              ),
              ToolCallPart(
                id: 'old-call-part',
                callId: 'old-call',
                name: 'lookup',
                arguments: {'id': 'old'},
                providerOptions: {
                  'vendor': {'call': 'old'},
                },
                providerExecuted: true,
              ),
              ToolResultPart(
                id: 'old-result-part',
                callId: 'old-call',
                toolName: 'lookup',
                output: [
                  {
                    'type': 'text',
                    'text': 'lookup result',
                    'providerOptions': {
                      'vendor': {'result': 'old'},
                    },
                  },
                  {'type': 'reasoning', 'text': 'verified', 'signature': 'sig'},
                  {
                    'type': 'redacted_reasoning',
                    'data': {'kind': 'bytes', 'base64': 'AQI='},
                  },
                  {
                    'type': 'image',
                    'data': {'kind': 'base64', 'base64': 'AQI='},
                    'mediaType': 'image/png',
                  },
                  {
                    'type': 'file',
                    'data': {'kind': 'url', 'url': 'https://example.com/a.pdf'},
                    'mediaType': 'application/pdf',
                  },
                  {
                    'type': 'reasoning_file',
                    'data': {
                      'kind': 'provider_reference',
                      'namespace': 'vendor',
                      'id': 'reasoning-1',
                    },
                    'mediaType': 'application/octet-stream',
                  },
                  {
                    'type': 'source',
                    'id': 'source-1',
                    'url': 'https://example.com/source',
                  },
                  {
                    'type': 'source-document',
                    'id': 'document-1',
                    'mediaType': 'application/pdf',
                    'title': 'Document',
                  },
                  {
                    'type': 'opaque',
                    'provider': 'vendor',
                    'raw': {'id': 'opaque-1'},
                  },
                ],
                outputKind: 'content',
                providerOptions: {
                  'vendor': {'result': 'old'},
                },
              ),
              ToolCallPart(
                id: 'pending-call-part',
                callId: 'pending-call',
                name: 'delete',
                arguments: const {},
                providerOptions: {
                  'vendor': {'call': 'pending'},
                },
              ),
              ApprovalPart(
                id: 'approval-delete',
                callId: 'pending-call',
                approvalId: 'approval-delete',
                toolName: 'delete',
                argumentsFingerprint: '{}',
                policyVersion: 'v1',
                status: ApprovalStatus.pending,
              ),
            ],
          ),
        ],
      );

      await backend.restore(ConversationCodec.encode(snapshot));
      await backend.respondToApproval(
        approvalId: 'approval-delete',
        approved: true,
      );
      await pumpUntil(
        () => backend.conversation.messages.any(
          (message) =>
              message.status == ConversationMessageStatus.complete &&
              message.parts.whereType<TextPart>().any(
                (part) => part.text == 'resumed',
              ),
        ),
      );

      final prompt = continuation.seenMessages.single;
      final assistantParts = prompt
          .where((message) => message.role == LanguageModelV4Role.assistant)
          .expand((message) => message.content)
          .toList();
      expect(
        assistantParts
            .whereType<LanguageModelV4TextPart>()
            .single
            .providerOptions,
        {
          'vendor': {'segment': 'answer'},
        },
      );
      final reasoning = assistantParts
          .whereType<LanguageModelV4ReasoningPart>()
          .single;
      expect(reasoning.signature, 'sig-replay');
      expect(reasoning.providerOptions, {
        'vendor': {'trace': 'trace-1'},
      });
      final image = assistantParts.whereType<LanguageModelV4ImagePart>().single;
      expect(image.mediaType, 'image/png');
      expect(image.providerOptions, {
        'vendor': {'image': 'img-1'},
      });
      expect((image.image as DataContentBytes).bytes, [1, 2, 3]);
      final redacted = assistantParts
          .whereType<LanguageModelV4RedactedReasoningPart>()
          .single;
      expect(redacted.providerOptions, {
        'vendor': {'redacted': true},
      });
      expect(redacted.data, [4, 5, 6]);
      final file = assistantParts.whereType<LanguageModelV4FilePart>().single;
      expect(file.filename, 'report.pdf');
      expect(file.providerOptions, {
        'vendor': {'file': 'file-1'},
      });
      expect(file.data, isA<DataContentProviderReference>());
      final source = assistantParts
          .whereType<LanguageModelV4SourcePart>()
          .single;
      expect(source.providerMetadata, {
        'vendor': {'citation': 'cite-1'},
      });
      final opaque = assistantParts
          .whereType<LanguageModelV4OpaquePart>()
          .single;
      expect(opaque.provider, 'vendor');
      expect(opaque.raw, {'token': 'opaque-1'});
      final oldCall = assistantParts
          .whereType<LanguageModelV4ToolCallPart>()
          .singleWhere((part) => part.toolCallId == 'old-call');
      expect(oldCall.providerOptions, {
        'vendor': {'call': 'old'},
      });
      expect(oldCall.providerExecuted, isTrue);
      final pendingCall = assistantParts
          .whereType<LanguageModelV4ToolCallPart>()
          .singleWhere((part) => part.toolCallId == 'pending-call');
      expect(pendingCall.providerOptions, {
        'vendor': {'call': 'pending'},
      });
      expect(pendingCall.providerExecuted, isFalse);

      final oldResult = prompt
          .where((message) => message.role == LanguageModelV4Role.assistant)
          .expand((message) => message.content)
          .whereType<LanguageModelV4ToolResultPart>()
          .singleWhere((part) => part.toolCallId == 'old-call');
      expect(oldResult.providerOptions, {
        'vendor': {'result': 'old'},
      });
      final content = oldResult.output as ToolResultOutputContent;
      final contentText = content.parts.first as LanguageModelV4TextPart;
      expect(contentText.providerOptions, {
        'vendor': {'result': 'old'},
      });
      expect(
        (content.parts[1] as LanguageModelV4ReasoningPart).signature,
        'sig',
      );
      expect((content.parts[2] as LanguageModelV4RedactedReasoningPart).data, [
        1,
        2,
      ]);
      expect(
        (content.parts[3] as LanguageModelV4ImagePart).image,
        isA<DataContentBase64>(),
      );
      expect(
        (content.parts[4] as LanguageModelV4FilePart).data,
        isA<DataContentUrl>(),
      );
      expect(
        (content.parts[5] as LanguageModelV4ReasoningFilePart).data,
        isA<DataContentProviderReference>(),
      );
      expect(content.parts[6], isA<LanguageModelV4SourcePart>());
      expect(content.parts[7], isA<LanguageModelV4DocumentSourcePart>());
      expect((content.parts[8] as LanguageModelV4OpaquePart).raw, {
        'id': 'opaque-1',
      });
      expect(executions, 1);
      await backend.dispose();
    },
  );

  test(
    'restored binding changes retain pending approval without dispatch',
    () async {
      final source = LocalConversationBackend(
        agent: approvalAgent(repeatCallAfterApproval: false),
        initial: _empty(),
      );
      await source.send('delete it');
      final encoded = ConversationCodec.encode(source.conversation);
      final message =
          (encoded['messages'] as List).last as Map<String, dynamic>;
      final parts = message['parts'] as List;
      final approval = parts.whereType<Map<String, dynamic>>().firstWhere(
        (part) => part['type'] == 'approval',
      );
      approval['toolName'] = 'changedTool';
      final restored = LocalConversationBackend(
        agent: approvalAgent(repeatCallAfterApproval: false),
        initial: _empty(),
      );
      await restored.restore(encoded);
      await restored.respondToApproval(
        approvalId: approval['approvalId'] as String,
        approved: true,
      );
      await pumpUntil(
        () =>
            restored.conversation.messages.last.status ==
            ConversationMessageStatus.pendingApproval,
      );
      expect(
        restored.conversation.messages.last.parts
            .whereType<ApprovalPart>()
            .single
            .status,
        ApprovalStatus.pending,
      );
      await source.dispose();
      await restored.dispose();
    },
  );

  test(
    'persists two independent approvals and resumes each tool exactly once',
    () async {
      final firstModel = _ApprovalSequenceModel([
        [
          mockToolCall(
            toolName: 'first',
            input: const {'value': 1},
            toolCallId: 'call-first',
          ),
          mockToolCall(
            toolName: 'second',
            input: const {'value': 2},
            toolCallId: 'call-second',
          ),
        ],
      ]);
      final continuationModel = _ApprovalSequenceModel([
        [mockText('both approved')],
      ]);
      var firstExecutions = 0;
      var secondExecutions = 0;
      ToolLoopAgent buildAgent(LanguageModelV4 model) => ToolLoopAgent(
        model: model,
        maxSteps: 3,
        tools: {
          'first': _countedApprovalTool(() => firstExecutions++),
          'second': _countedApprovalTool(() => secondExecutions++),
        },
        approvalPolicyRevision: 'v1',
      );

      final source = LocalConversationBackend(
        agent: buildAgent(firstModel),
        initial: _empty(),
      );
      await source.send('approve both');
      final pending = source.conversation.messages.singleWhere(
        (message) =>
            message.status == ConversationMessageStatus.pendingApproval,
      );
      final approvals = pending.parts.whereType<ApprovalPart>().toList();
      expect(approvals, hasLength(2));
      final firstApproval = approvals.singleWhere(
        (approval) => approval.callId == 'call-first',
      );
      final secondApproval = approvals.singleWhere(
        (approval) => approval.callId == 'call-second',
      );

      await source.respondToApproval(
        approvalId: firstApproval.approvalId!,
        approved: true,
      );
      final encoded = ConversationCodec.encode(source.conversation);
      final restored = LocalConversationBackend(
        agent: buildAgent(continuationModel),
        initial: _empty(),
      );
      await restored.restore(encoded);
      final restoredApprovals = restored.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .toList();
      expect(
        restoredApprovals
            .singleWhere((part) => part.callId == 'call-first')
            .status,
        ApprovalStatus.approved,
      );
      expect(
        restoredApprovals
            .singleWhere((part) => part.callId == 'call-second')
            .status,
        ApprovalStatus.pending,
      );

      await restored.respondToApproval(
        approvalId: secondApproval.approvalId!,
        approved: true,
      );
      await pumpUntil(
        () => restored.conversation.messages.any(
          (message) =>
              message.status == ConversationMessageStatus.complete &&
              message.parts.whereType<TextPart>().any(
                (part) => part.text == 'both approved',
              ),
        ),
      );

      expect(firstExecutions, 1);
      expect(secondExecutions, 1);
      expect(firstModel.streamCalls, 1);
      expect(continuationModel.streamCalls, 1);
      final replayedToolResults = continuationModel.seenMessages.single
          .expand((message) => message.content)
          .whereType<LanguageModelV4ToolResultPart>()
          .toList();
      expect(
        replayedToolResults.map((part) => part.toolCallId),
        containsAll(<String>['call-first', 'call-second']),
      );
      expect(
        replayedToolResults.map(
          (part) =>
              (part.toolCallId, (part.output as ToolResultOutputText).text),
        ),
        containsAll(<(String, String)>[
          ('call-first', 'done'),
          ('call-second', 'done'),
        ]),
      );
      expect(
        continuationModel.seenMessages.single.map((message) => message.role),
        containsAll(<LanguageModelV4Role>[
          LanguageModelV4Role.user,
          LanguageModelV4Role.assistant,
          LanguageModelV4Role.tool,
        ]),
      );
      final finalApprovals = restored.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .toList();
      expect(finalApprovals, hasLength(2));
      expect(
        finalApprovals,
        everyElement(
          predicate<ApprovalPart>(
            (part) => part.status == ApprovalStatus.approved,
          ),
        ),
      );
      await source.dispose();
      await restored.dispose();
    },
  );

  test('denial persists across restore and skips both executors', () async {
    final model = _ApprovalSequenceModel([
      [
        mockToolCall(
          toolName: 'first',
          input: const {'value': 1},
          toolCallId: 'call-first',
        ),
        mockToolCall(
          toolName: 'second',
          input: const {'value': 2},
          toolCallId: 'call-second',
        ),
      ],
      [mockText('both denied')],
    ]);
    var executions = 0;
    ToolLoopAgent buildAgent() => ToolLoopAgent(
      model: model,
      maxSteps: 3,
      tools: {
        'first': _countedApprovalTool(() => executions++),
        'second': _countedApprovalTool(() => executions++),
      },
    );
    final source = LocalConversationBackend(
      agent: buildAgent(),
      initial: _empty(),
    );
    await source.send('deny both');
    final approvals = source.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .toList();
    expect(approvals, hasLength(2));
    await source.respondToApproval(
      approvalId: approvals.first.approvalId!,
      approved: false,
      reason: 'first denied',
    );
    final restored = LocalConversationBackend(
      agent: buildAgent(),
      initial: _empty(),
    );
    await restored.restore(ConversationCodec.encode(source.conversation));
    final second = restored.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .singleWhere((part) => part.callId == 'call-second');
    await restored.respondToApproval(
      approvalId: second.approvalId!,
      approved: false,
      reason: 'second denied',
    );
    await pumpUntil(
      () =>
          restored.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(executions, 0);
    expect(model.streamCalls, 2);
    expect(
      restored.conversation.messages.last.parts.whereType<ApprovalPart>().map(
        (part) => part.status,
      ),
      everyElement(ApprovalStatus.rejected),
    );
    expect(
      restored.conversation.messages.last.parts.whereType<ToolResultPart>().map(
        (part) => part.executionDeniedReason,
      ),
      everyElement(isNotNull),
    );
    expect(
      restored.conversation.messages.last.parts.whereType<TextPart>().map(
        (part) => part.text,
      ),
      contains('both denied'),
    );
    await source.dispose();
    await restored.dispose();
  });

  test('live tool execution errors are persisted as error results', () async {
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: _ApprovalSequenceModel([
          [
            mockToolCall(
              toolName: 'fail',
              input: const {},
              toolCallId: 'call-fail',
            ),
          ],
        ]),
        tools: {
          'fail': Tool<Map<String, dynamic>, String>(
            inputSchema: Schema<Map<String, dynamic>>(
              jsonSchema: const {'type': 'object'},
              fromJson: (json) => json,
            ),
            executeDynamic: (input, options) async =>
                throw StateError('tool failed'),
          ),
        },
      ),
      initial: _empty(),
    );

    await backend.send('run failing tool');

    final result = backend.conversation.messages.last.parts
        .whereType<ToolResultPart>()
        .single;
    expect(result.isError, isTrue);
    expect(result.outputKind, 'text');
    expect(result.output, contains('tool failed'));
    expect(result.executionDeniedReason, isNull);
    expect(result.executionDeniedApprovalId, isNull);
    await backend.dispose();
  });

  test(
    'live tool error and execution-denied events retain their details',
    () async {
      final agent = RecordingStreamAgent();
      final backend = LocalConversationBackend(agent: agent, initial: _empty());
      final sending = backend.send('run tools');
      await pumpUntil(() => agent.invocations.isNotEmpty);
      await pumpUntil(
        () =>
            backend.conversation.messages.last.status ==
            ConversationMessageStatus.streaming,
      );
      final invocation = agent.invocations.single;
      invocation
        ..emitToolInputEnd(
          toolCallId: 'error-call',
          toolName: 'lookup',
          input: const {},
        )
        ..emitToolInputEnd(
          toolCallId: 'denied-call',
          toolName: 'delete',
          input: const {},
        )
        ..emitToolError(
          toolCallId: 'error-call',
          toolName: 'lookup',
          error: {'message': 'lookup failed'},
        )
        ..emitToolInputEnd(
          toolCallId: 'busy-call',
          toolName: 'lookup',
          input: const {},
        )
        ..emitToolError(
          toolCallId: 'busy-call',
          toolName: 'lookup',
          error: const AiApiCallError('Overloaded', statusCode: 529),
        )
        ..emitToolResult(
          const LanguageModelV4ToolResultPart(
            toolCallId: 'denied-call',
            toolName: 'delete',
            output: ToolResultOutputExecutionDenied(
              'policy denied',
              'approval-1',
            ),
          ),
        );
      final finishing = invocation.finish(
        finalText: 'done',
        closeTextStream: false,
      );
      await sending;
      await finishing;

      final results = backend.conversation.messages.last.parts
          .whereType<ToolResultPart>()
          .toList();
      final error = results.singleWhere((part) => part.callId == 'error-call');
      expect(error.output, {'message': 'lookup failed'});
      expect(error.outputKind, 'error_json');
      expect(error.isError, isTrue);
      final busy = results.singleWhere((part) => part.callId == 'busy-call');
      expect(busy.output, 'AiApiCallError: Overloaded');
      final denied = results.singleWhere(
        (part) => part.callId == 'denied-call',
      );
      expect(denied.executionDeniedReason, 'policy denied');
      expect(denied.executionDeniedApprovalId, 'approval-1');
      await backend.dispose();
    },
  );

  test('provider failure settles a failed assistant snapshot', () async {
    final backend = LocalConversationBackend(
      agent: syncThrowingAgent(StateError('provider failed')),
      initial: _empty(),
    );
    await backend.send('fail safely');
    expect(backend.conversation.messages, hasLength(2));
    expect(
      backend.conversation.messages.last.status,
      ConversationMessageStatus.failed,
    );
    await backend.dispose();
  });

  test(
    'stream invocation failure settles a failed assistant snapshot',
    () async {
      final backend = LocalConversationBackend(
        agent: ThrowingStreamAgent(StateError('stream invocation failed')),
        initial: _empty(),
      );
      await backend.send('fail before opening the stream');
      expect(backend.conversation.messages, hasLength(2));
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );
      await backend.dispose();
    },
  );

  test(
    'failed pure-text retry settles back to the same failed assistant',
    () async {
      final backend = LocalConversationBackend(
        agent: ThrowingStreamAgent(
          StateError('retry stream invocation failed'),
        ),
        initial: _empty(),
      );
      await backend.send('retry safely');
      final failedAssistantId = backend.conversation.messages.last.id;
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );

      await backend.retryLastTurn();

      expect(backend.conversation.messages, hasLength(2));
      expect(backend.conversation.messages.first.role, ConversationRole.user);
      expect(backend.conversation.messages.last.id, failedAssistantId);
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.failed,
      );
      await backend.dispose();
    },
  );

  test('renews a changed approval policy and persists the renewal', () async {
    final model = _ApprovalSequenceModel([
      [
        mockToolCall(
          toolName: 'secure',
          input: const {'value': 1},
          toolCallId: 'call-secure',
        ),
      ],
      [mockText('renewed answer')],
    ]);
    var executions = 0;
    ToolLoopAgent buildAgent(String revision) => ToolLoopAgent(
      model: model,
      maxSteps: 2,
      approvalPolicyRevision: revision,
      tools: {'secure': _countedApprovalTool(() => executions++)},
    );
    final source = LocalConversationBackend(
      agent: buildAgent('v1'),
      initial: _empty(),
    );
    await source.send('secure it');
    final encoded = ConversationCodec.encode(source.conversation);

    final changedPolicy = LocalConversationBackend(
      agent: buildAgent('v2'),
      initial: _empty(),
    );
    await changedPolicy.restore(encoded);
    final staleApproval = changedPolicy.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    await changedPolicy.respondToApproval(
      approvalId: staleApproval.approvalId!,
      approved: true,
    );
    await pumpUntil(
      () =>
          changedPolicy.conversation.messages.last.parts
              .whereType<ApprovalPart>()
              .single
              .policyVersion ==
          'v2',
    );
    final renewedWire = ConversationCodec.encode(changedPolicy.conversation);
    final resumed = LocalConversationBackend(
      agent: buildAgent('v2'),
      initial: _empty(),
    );
    await resumed.restore(renewedWire);
    final renewedApproval = resumed.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    expect(renewedApproval.status, ApprovalStatus.pending);
    expect(renewedApproval.policyVersion, 'v2');
    await resumed.respondToApproval(
      approvalId: renewedApproval.approvalId!,
      approved: true,
    );
    await pumpUntil(
      () =>
          resumed.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(executions, 1);
    expect(model.streamCalls, 2);
    expect(
      resumed.conversation.messages.last.parts.whereType<TextPart>().map(
        (part) => part.text,
      ),
      contains('renewed answer'),
    );
    await source.dispose();
    await changedPolicy.dispose();
    await resumed.dispose();
  });

  test('accepts a new approval round after the first continuation', () async {
    final model = _ApprovalSequenceModel([
      [
        mockToolCall(
          toolName: 'first',
          input: const {'value': 1},
          toolCallId: 'call-first',
        ),
      ],
      [
        mockToolCall(
          toolName: 'second',
          input: const {'value': 2},
          toolCallId: 'call-second',
        ),
      ],
      [mockText('two rounds complete')],
    ]);
    var firstExecutions = 0;
    var secondExecutions = 0;
    final agent = ToolLoopAgent(
      model: model,
      maxSteps: 3,
      tools: {
        'first': _countedApprovalTool(() => firstExecutions++),
        'second': _countedApprovalTool(() => secondExecutions++),
      },
    );
    final backend = LocalConversationBackend(agent: agent, initial: _empty());
    await backend.send('run in rounds');
    var approval = backend.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    expect(approval.callId, 'call-first');
    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await pumpUntil(
      () => backend.conversation.messages.last.parts
          .whereType<ApprovalPart>()
          .any((part) => part.callId == 'call-second'),
    );
    approval = backend.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .singleWhere((part) => part.callId == 'call-second');
    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await pumpUntil(
      () =>
          backend.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(firstExecutions, 1);
    expect(secondExecutions, 1);
    expect(model.streamCalls, 3);
    expect(
      backend.conversation.messages.last.parts.whereType<TextPart>().map(
        (part) => part.text,
      ),
      contains('two rounds complete'),
    );
    expect(
      backend.conversation.messages.last.parts.whereType<ApprovalPart>().map(
        (part) => part.status,
      ),
      everyElement(ApprovalStatus.approved),
    );
    await backend.dispose();
  });

  test('duplicate approval while executing runs the tool once', () async {
    var executions = 0;
    final entered = Completer<void>();
    final release = Completer<String>();
    final backend = LocalConversationBackend(
      initial: Conversation(id: 'chat', messages: const []),
      agent: ToolLoopAgent(
        model: QueuedStreamModel([
          [
            mockToolCall(
              toolName: 'write',
              toolCallId: 'call-1',
              input: const {},
            ),
          ],
          [mockText('finished')],
        ]),
        tools: {
          'write': Tool<Map<String, dynamic>, String>(
            inputSchema: Schema<Map<String, dynamic>>(
              jsonSchema: const {'type': 'object'},
              fromJson: (json) => json,
            ),
            approvalPolicy: ToolApprovalPolicy.always,
            executeDynamic: (_, _) async {
              executions++;
              if (!entered.isCompleted) entered.complete();
              return release.future;
            },
          ),
        },
      ),
    );
    addTearDown(() async {
      if (!release.isCompleted) release.complete('written');
      await backend.dispose();
    });
    await backend.send('write once');
    final approval = backend.conversation.messages
        .expand((message) => message.parts)
        .whereType<ApprovalPart>()
        .single;
    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await entered.future;
    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(executions, 1);
    release.complete('written');
    await pumpUntil(
      () =>
          backend.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(executions, 1);
  });

  test('retry can pause for and resume a tool approval', () async {
    final model = _ApprovalSequenceModel([
      [
        mockToolCall(
          toolName: 'delete',
          input: const {'path': '/tmp/retry'},
          toolCallId: 'retry-call',
        ),
      ],
      [mockText('retry complete')],
    ]);
    var executions = 0;
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: model,
        maxSteps: 2,
        tools: {'delete': _countedApprovalTool(() => executions++)},
      ),
      initial: Conversation(
        id: 'retry-approval',
        messages: [
          ConversationMessage(
            id: 'user-1',
            role: ConversationRole.user,
            parts: [TextPart(id: 'user-text', text: 'delete it')],
          ),
          ConversationMessage(
            id: 'assistant-1',
            role: ConversationRole.assistant,
            status: ConversationMessageStatus.failed,
            parts: [TextPart(id: 'failed-text', text: 'failed')],
          ),
        ],
      ),
    );

    await backend.retryLastTurn();
    final approval = backend.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    expect(
      backend.conversation.messages.last.status,
      ConversationMessageStatus.pendingApproval,
    );
    expect(executions, 0);

    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await pumpUntil(
      () =>
          backend.conversation.messages.last.status ==
          ConversationMessageStatus.complete,
    );
    expect(executions, 1);
    expect(model.streamCalls, 2);
    await backend.dispose();
  });

  test('controller retry is unsupported unless the backend opts in', () async {
    final backend = _NoRetryBackend(_empty());
    final controller = ConversationController(backend, disposeBackend: false);
    expect(controller.retryInfo.isAvailable, isFalse);
    expect(
      controller.retryInfo.availability,
      ConversationRetryAvailability.unsupported,
    );
    expect(ConversationRetryError('retry failed').toString(), 'retry failed');
    await expectLater(
      controller.retryLastTurn(),
      throwsA(isA<RetryUnsupportedError>()),
    );
    await controller.interrupt();
    await controller.restore({
      'schemaVersion': 1,
      'id': 'chat-1',
      'messages': [],
    });
    await controller.dispose();
    await backend.dispose();

    final local = LocalConversationBackend(
      agent: _textAgent('unused'),
      initial: _empty(),
    );
    final retryController = ConversationController(local);
    expect(
      retryController.retryInfo.availability,
      ConversationRetryAvailability.noFailedTurn,
    );
    await retryController.dispose();
  });

  test('chat adapter reports backend failures and stop interrupts', () async {
    final backend = _NoRetryBackend(_empty(), failApproval: true);
    final controller = ConversationController(backend);
    final chat = ConversationChatController(controller);
    expect(chat.retryInfo.isAvailable, isFalse);
    await chat.sendMessage(agent: _textAgent('ignored'), text: 'hi');
    expect(chat.error, isA<StateError>());
    expect(chat.status, ChatStatus.error);
    expect(chat.isStreaming, isFalse);
    chat.clearError();
    expect(chat.error, isNull);
    chat.addToolApprovalResponse(approvalId: 'approval', approved: true);
    await pumpUntil(() => chat.status == ChatStatus.error);
    expect(chat.error, isA<StateError>());
    await chat.stop();
    chat.dispose();
  });

  test('an approval that a custom backend takes without a new snapshot is no '
      'error', () async {
    final chat = ConversationChatController(
      ConversationController(_NoRetryBackend(_empty())),
    );
    addTearDown(chat.dispose);
    chat.addToolApprovalResponse(approvalId: 'approval', approved: true);
    await pumpUntil(() => false, tries: 10);
    expect(chat.error, isNull);
    expect(chat.status, ChatStatus.ready);
  });

  test('stopping a remote stream settles the chat as ready', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final release = Completer<void>();
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await server.close(force: true);
    });
    server.listen((request) async {
      request.response.bufferOutput = false;
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType('text', 'event-stream')
        ..headers.set('x-vercel-ai-ui-message-stream', 'v1')
        ..write(
          'data: ${jsonEncode({'type': 'start', 'messageId': 'assistant-live'})}\n\n',
        )
        ..write(
          'data: ${jsonEncode({'type': 'text-start', 'id': 'live-text'})}\n\n',
        )
        ..write(
          'data: ${jsonEncode({'type': 'text-delta', 'id': 'live-text', 'delta': 'partial'})}\n\n',
        );
      await request.response.flush();
      await release.future;
      await request.response.close();
    });
    final chat = ConversationChatController(
      ConversationController(
        RemoteConversationBackend(
          transport: RemoteConversationTransport(
            endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
          ),
          initial: _empty(),
        ),
      ),
    );
    addTearDown(chat.dispose);

    unawaited(chat.sendMessage(agent: _textAgent('unused'), text: 'hi'));
    for (var i = 0; i < 200; i++) {
      if (chat.conversationController.conversation.messages.any(
        (message) => message.role == ConversationRole.assistant,
      )) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    await chat.stop();

    expect(chat.status, ChatStatus.ready);
    expect(chat.isLoading, isFalse);
    expect(
      chat.conversationController.conversation.messages.last.status,
      ConversationMessageStatus.interrupted,
    );
  });

  test('chat adapter maps tool message roles', () async {
    final backend = _NoRetryBackend(
      Conversation(
        id: 'tool-role',
        messages: [
          ConversationMessage(
            id: 'tool-message',
            role: ConversationRole.tool,
            parts: const [],
          ),
        ],
      ),
    );
    final controller = ConversationController(backend, disposeBackend: false);
    final chat = ConversationChatController(
      controller,
      disposeConversationController: false,
    );

    expect(chat.messages.single.role, ModelMessageRole.tool);

    chat.dispose();
    await controller.dispose();
    await backend.dispose();
  });

  test('local backend records live media, sources, and tool output', () async {
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: _StreamPartsModel([
          StreamPartFile(
            file: LanguageModelV4FilePart(
              data: DataContentBytes(Uint8List.fromList([1, 2])),
              mediaType: 'application/pdf',
              filename: 'a.pdf',
            ),
          ),
          StreamPartFile(
            file: LanguageModelV4FilePart(
              data: const DataContentBase64('AQI='),
              mediaType: 'image/png',
            ),
          ),
          StreamPartFile(
            file: LanguageModelV4FilePart(
              data: DataContentUrl(Uri.parse('https://example.com/b.bin')),
              mediaType: 'application/octet-stream',
            ),
          ),
          const StreamPartFile(
            file: LanguageModelV4FilePart(
              data: DataContentProviderReference(
                namespace: 'vendor',
                id: 'file-1',
              ),
              mediaType: 'application/octet-stream',
            ),
          ),
          const StreamPartReasoningFile(
            file: LanguageModelV4ReasoningFilePart(
              data: DataContentBase64('AwQ='),
              mediaType: 'application/octet-stream',
            ),
          ),
          StreamPartReasoningFile(
            file: LanguageModelV4ReasoningFilePart(
              data: DataContentUrl(Uri.parse('https://example.com')),
              mediaType: 'application/octet-stream',
            ),
          ),
          const StreamPartReasoningFile(
            file: LanguageModelV4ReasoningFilePart(
              data: DataContentProviderReference(
                namespace: 'vendor',
                id: 'trace-1',
              ),
              mediaType: 'application/octet-stream',
            ),
          ),
          const StreamPartSource(
            source: LanguageModelV4SourcePart(
              id: 'source-1',
              url: 'https://example.com/source',
              title: 'Source',
            ),
          ),
          const StreamPartDocumentSource(
            source: LanguageModelV4DocumentSourcePart(
              id: 'doc-1',
              mediaType: 'application/pdf',
              title: 'Document',
            ),
          ),
          const StreamPartOpaque(
            opaque: LanguageModelV4OpaquePart(
              provider: 'vendor',
              raw: {'id': 'opaque-1'},
            ),
          ),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.stop,
          ),
        ]),
      ),
      initial: _empty(),
    );
    await backend.send('media');
    final parts = backend.conversation.messages.last.parts;
    expect(parts.whereType<FilePart>(), hasLength(4));
    expect(parts.whereType<ReasoningFilePart>(), hasLength(3));
    expect(
      (parts.whereType<FilePart>().last.data
              as ConversationFileProviderReference)
          .namespace,
      'vendor',
    );
    expect(
      (parts.whereType<ReasoningFilePart>().first.data as ConversationFileBytes)
          .bytes,
      [3, 4],
    );
    expect(
      parts.whereType<ReasoningFilePart>().map((part) => part.uri),
      contains('https://example.com'),
    );
    expect(parts.whereType<SourcePart>(), hasLength(1));
    expect(parts.whereType<DocumentSourcePart>(), hasLength(1));
    expect(parts.whereType<UnknownPart>(), hasLength(1));
    await backend.dispose();
  });

  test('local source part IDs stay unique across turns and updates', () async {
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: _StreamPartsModel([
          const StreamPartSource(
            source: LanguageModelV4SourcePart(
              id: 'source-shared',
              url: 'https://example.test/first',
            ),
          ),
          const StreamPartDocumentSource(
            source: LanguageModelV4DocumentSourcePart(
              id: 'document-shared',
              mediaType: 'application/pdf',
              title: 'First',
            ),
          ),
          const StreamPartSource(
            source: LanguageModelV4SourcePart(
              id: 'source-shared',
              url: 'https://example.test/updated',
            ),
          ),
          const StreamPartDocumentSource(
            source: LanguageModelV4DocumentSourcePart(
              id: 'document-shared',
              mediaType: 'application/pdf',
              title: 'Updated',
            ),
          ),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.stop,
          ),
        ]),
      ),
      initial: _empty(),
    );
    await backend.send('first');
    await backend.send('second');
    final messages = backend.conversation.messages
        .where((message) => message.role == ConversationRole.assistant)
        .toList();
    final sources = messages
        .expand((message) => message.parts)
        .where((part) => part is SourcePart || part is DocumentSourcePart)
        .toList();
    expect(sources, hasLength(4));
    expect(sources.map((part) => part.id).toSet(), hasLength(4));
    expect(
      sources.map(
        (part) => switch (part) {
          SourcePart(:final sourceId) => sourceId,
          DocumentSourcePart(:final sourceId) => sourceId,
          _ => null,
        },
      ),
      ['source-shared', 'document-shared', 'source-shared', 'document-shared'],
    );
    for (final message in messages) {
      expect(
        message.parts.whereType<SourcePart>().single.uri,
        'https://example.test/updated',
      );
      expect(
        message.parts.whereType<DocumentSourcePart>().single.title,
        'Updated',
      );
    }
    await backend.dispose();
  });

  test('local backend persists rich tool results and tool errors', () async {
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: _StreamPartsModel([
          const StreamPartToolInputStart(id: 'call-rich', toolName: 'lookup'),
          const StreamPartToolInputEnd(id: 'call-rich'),
          StreamPartToolCall(
            toolCall: mockToolCall(
              toolName: 'lookup',
              input: const {},
              toolCallId: 'call-rich',
            ),
          ),
          StreamPartToolResult(
            toolResult: LanguageModelV4ToolResultPart(
              toolCallId: 'call-rich',
              toolName: 'lookup',
              output: ToolResultOutputContent([
                const LanguageModelV4TextPart(
                  text: 'ok',
                  providerOptions: {
                    'vendor': {'text': true},
                  },
                ),
                const LanguageModelV4ReasoningPart(
                  text: 'why',
                  signature: 'sig',
                  providerOptions: {
                    'vendor': {'reasoning': true},
                  },
                ),
                LanguageModelV4RedactedReasoningPart(
                  data: Uint8List.fromList([5, 6]),
                  providerOptions: const {
                    'vendor': {'redacted': true},
                  },
                ),
                const LanguageModelV4ImagePart(
                  image: DataContentBase64('AQI='),
                  mediaType: 'image/png',
                  providerOptions: {
                    'vendor': {'image': true},
                  },
                ),
                LanguageModelV4FilePart(
                  data: DataContentBytes(Uint8List.fromList([7, 8])),
                  mediaType: 'application/pdf',
                  filename: 'a.pdf',
                  providerOptions: {
                    'vendor': {'file': true},
                  },
                ),
                LanguageModelV4ReasoningFilePart(
                  data: DataContentBytes(Uint8List.fromList([9, 10])),
                  mediaType: 'application/octet-stream',
                  filename: 'reasoning.bin',
                  providerOptions: const {
                    'vendor': {'reasoningFile': true},
                  },
                ),
                LanguageModelV4FilePart(
                  data: DataContentUrl(
                    Uri.parse('https://example.com/out.pdf'),
                  ),
                  mediaType: 'application/pdf',
                ),
                const LanguageModelV4ReasoningFilePart(
                  data: DataContentProviderReference(
                    namespace: 'vendor',
                    id: 'reasoning-file-1',
                  ),
                  mediaType: 'application/octet-stream',
                ),
                const LanguageModelV4SourcePart(
                  id: 'source-1',
                  url: 'https://example.com/source',
                  title: 'Source',
                  providerMetadata: {
                    'vendor': {'source': true},
                  },
                ),
                const LanguageModelV4DocumentSourcePart(
                  id: 'doc-1',
                  mediaType: 'application/pdf',
                  title: 'Document',
                  filename: 'document.pdf',
                  providerMetadata: {
                    'vendor': {'document': true},
                  },
                ),
                LanguageModelV4OpaquePart(
                  provider: 'vendor',
                  raw: {
                    'id': 'opaque-1',
                    'bytes': Uint8List.fromList([11]),
                  },
                ),
              ]),
            ),
          ),
          const StreamPartFinish(
            finishReason: LanguageModelV4FinishReason.stop,
          ),
        ]),
      ),
      initial: _empty(),
    );
    await backend.send('lookup');
    final result = backend.conversation.messages
        .expand((message) => message.parts)
        .whereType<ToolResultPart>()
        .single;
    expect(result.outputKind, 'content');
    expect(result.output, isA<List>());
    expect((result.output as List), hasLength(11));
    final encoded = (result.output as List).cast<Map<String, dynamic>>();
    expect(encoded.first['providerOptions'], {
      'vendor': {'text': true},
    });
    expect(encoded[2]['type'], 'redacted_reasoning');
    expect((encoded[2]['data'] as Map)['base64'], 'BQY=');
    expect(encoded[5]['type'], 'reasoning_file');
    expect(encoded[5]['filename'], 'reasoning.bin');
    expect((encoded[5]['data'] as Map)['base64'], 'CQo=');
    expect(encoded[5]['providerOptions'], {
      'vendor': {'reasoningFile': true},
    });
    expect((encoded[6]['data'] as Map)['kind'], 'url');
    expect((encoded[7]['data'] as Map)['kind'], 'provider_reference');
    expect((encoded.last['raw'] as Map)['bytes'], {
      'kind': 'bytes',
      'base64': 'Cw==',
      'length': 1,
    });
    await backend.dispose();
  });

  test(
    'a completed assistant turn stays complete after the next send',
    () async {
      final backend = LocalConversationBackend(
        agent: _textAgent('first'),
        initial: _empty(),
      );
      await backend.send('hi');
      final firstAssistantId = backend.conversation.messages.last.id;
      expect(
        backend.conversation.messages.last.status,
        ConversationMessageStatus.complete,
      );

      await backend.send('again');

      final firstAssistant = backend.conversation.messages.firstWhere(
        (message) => message.id == firstAssistantId,
      );
      expect(firstAssistant.status, ConversationMessageStatus.complete);
      await backend.dispose();
    },
  );

  test('a new send invalidates an earlier local approval', () async {
    var executions = 0;
    final model = _ApprovalSequenceModel([
      [
        mockToolCall(
          toolName: 'delete',
          input: const {},
          toolCallId: 'old-call',
        ),
      ],
      [mockText('new answer')],
      [mockText('unexpected replay')],
    ]);
    final backend = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: model,
        tools: {'delete': _countedApprovalTool(() => executions++)},
      ),
      initial: _empty(),
    );
    addTearDown(backend.dispose);
    await backend.send('delete it');
    final approval = backend.conversation.messages.last.parts
        .whereType<ApprovalPart>()
        .single;
    await backend.send('do something else');
    await backend.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(executions, 0);
    expect(model.streamCalls, 2);
    expect(
      backend.conversation.messages.last.parts
          .whereType<TextPart>()
          .single
          .text,
      'new answer',
    );
    final restored = LocalConversationBackend(
      agent: ToolLoopAgent(
        model: model,
        tools: {'delete': _countedApprovalTool(() => executions++)},
      ),
      initial: _empty(),
    );
    addTearDown(restored.dispose);
    await restored.restore(ConversationCodec.encode(backend.conversation));
    await restored.respondToApproval(
      approvalId: approval.approvalId!,
      approved: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(executions, 0);
    expect(model.streamCalls, 2);
  });

  test(
    'updateMessage saves an edit through a LocalConversationBackend',
    () async {
      final local = LocalConversationBackend(
        agent: _textAgent('unused'),
        initial: Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'a1',
              role: ConversationRole.assistant,
              parts: [TextPart(id: 'p1', text: 'old')],
            ),
          ],
        ),
      );
      final chat = ConversationChatController(ConversationController(local));
      addTearDown(chat.dispose);

      expect(
        chat.updateMessage(
          'a1',
          const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
        ),
        isTrue,
      );
      expect(chat.chatMessages.single.id, 'a1');
      expect(chat.chatMessages.single.message.text, 'new');
      expect(
        chat.chatMessages.single.status,
        ConversationMessageStatus.complete,
      );

      await Future<void>.delayed(Duration.zero);
      final stored = local.conversation.messages.single;
      expect(stored.parts.single, isA<TextPart>());
      expect(stored.parts.single.id, 'p1');
      expect((stored.parts.single as TextPart).text, 'new');
      expect(chat.chatMessages.single.message.text, 'new');
      expect(
        chat.updateMessage(
          'missing',
          const ModelMessage(role: ModelMessageRole.assistant, content: 'x'),
        ),
        isFalse,
      );
    },
  );

  test('a local backend rejects an edit to an unknown message id', () async {
    final local = LocalConversationBackend(
      agent: _textAgent('unused'),
      initial: _empty(),
    );
    addTearDown(local.dispose);

    await expectLater(
      local.updateMessage(
        ConversationMessage(
          id: 'missing',
          role: ConversationRole.assistant,
          parts: [TextPart(id: 'p1', text: 'x')],
        ),
      ),
      throwsArgumentError,
    );
  });

  test('updateMessage keeps the message other parts', () async {
    final local = LocalConversationBackend(
      agent: _textAgent('unused'),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [
              ReasoningPart(id: 'r1', text: 'think'),
              TextPart(id: 'p1', text: 'a'),
              TextPart(id: 'p2', text: 'b'),
            ],
          ),
          ConversationMessage(
            id: 'a2',
            role: ConversationRole.assistant,
            parts: [ReasoningPart(id: 'r2', text: 'x')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(local));
    addTearDown(chat.dispose);

    expect(
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
      ),
      isTrue,
    );
    expect(
      chat.updateMessage(
        'a2',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
      ),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);

    final [first, second] = local.conversation.messages;
    expect(first.parts.map((part) => part.id), ['r1', 'p1']);
    expect((first.parts[0] as ReasoningPart).text, 'think');
    expect((first.parts[1] as TextPart).text, 'new');
    expect(second.parts.map((part) => part.id), ['r2', 'a2-text']);
    expect((second.parts[1] as TextPart).text, 'new');
  });

  test('updateMessage is false without an edit-capable backend', () async {
    final backend = _NoRetryBackend(
      Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    expect(
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
      ),
      isFalse,
    );
    expect(chat.chatMessages.single.message.text, 'old');
  });

  test('a failed backend edit becomes the controller error', () async {
    final chat = ConversationChatController(
      ConversationController(
        _FailingEditBackend(
          agent: _textAgent('unused'),
          initial: Conversation(
            id: 'chat-1',
            messages: [
              ConversationMessage(
                id: 'a1',
                role: ConversationRole.assistant,
                parts: [TextPart(id: 'p1', text: 'old')],
              ),
            ],
          ),
        ),
      ),
    );
    addTearDown(chat.dispose);

    expect(
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
      ),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);

    expect(chat.status, ChatStatus.error);
    expect(chat.error, isA<StateError>());
  });

  test('a synchronous backend edit failure becomes the controller error', () {
    final chat = ConversationChatController(
      ConversationController(
        _SynchronouslyFailingEditBackend(
          agent: _textAgent('unused'),
          initial: Conversation(
            id: 'chat-1',
            messages: [
              ConversationMessage(
                id: 'a1',
                role: ConversationRole.assistant,
                parts: [TextPart(id: 'p1', text: 'old')],
              ),
            ],
          ),
        ),
      ),
    );
    addTearDown(chat.dispose);

    expect(
      () => chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'new'),
      ),
      returnsNormally,
    );
    expect(chat.status, ChatStatus.error);
    expect(chat.error, isA<StateError>());
  });

  test(
    'updateMessage rejects the streaming target but edits completed history',
    () async {
      final model = _ControllableModel();
      addTearDown(() {
        if (!model.release.isCompleted) model.release.complete();
      });
      final local = LocalConversationBackend(
        agent: ToolLoopAgent(model: model),
        initial: Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'old-assistant',
              role: ConversationRole.assistant,
              metadata: {'source': 'seed'},
              extra: {'retained': true},
              parts: [
                ReasoningPart(id: 'old-reasoning', text: 'keep'),
                TextPart(id: 'old-text', text: 'old'),
              ],
            ),
          ],
        ),
      );
      final chat = ConversationChatController(ConversationController(local));
      addTearDown(chat.dispose);

      final send = chat.sendText('next');
      await model.started.future;
      final streaming = chat.chatMessages.singleWhere(
        (message) => message.status == ConversationMessageStatus.streaming,
      );
      expect(
        chat.updateMessage(
          streaming.id,
          const ModelMessage(role: ModelMessageRole.assistant, content: 'edit'),
        ),
        isFalse,
      );
      expect(
        chat.updateMessage(
          'old-assistant',
          const ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'edited',
          ),
        ),
        isTrue,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        (local.conversation.messages
                    .singleWhere((message) => message.id == 'old-assistant')
                    .parts
                    .last
                as TextPart)
            .text,
        'edited',
      );

      model.release.complete();
      await send;
      final finalAssistant = local.conversation.messages.singleWhere(
        (message) => message.id == streaming.id,
      );
      expect(finalAssistant.id, streaming.id);
      expect(finalAssistant.status, ConversationMessageStatus.complete);
      expect(finalAssistant.parts.whereType<TextPart>().single.text, 'partial');
      expect(
        chat.chatMessages
            .singleWhere((message) => message.id == 'old-assistant')
            .id,
        'old-assistant',
      );
      final editedHistory = local.conversation.messages.singleWhere(
        (message) => message.id == 'old-assistant',
      );
      expect(editedHistory.status, ConversationMessageStatus.complete);
      expect(editedHistory.metadata, {'source': 'seed'});
      expect(editedHistory.extra, {'retained': true});
      expect(editedHistory.parts.map((part) => part.id), [
        'old-reasoning',
        'old-text',
      ]);
      expect((editedHistory.parts.first as ReasoningPart).text, 'keep');
      expect((editedHistory.parts.last as TextPart).text, 'edited');
    },
  );

  test('a new send does not suppress a pending edit failure', () async {
    final model = _ControllableModel();
    addTearDown(() {
      if (!model.release.isCompleted) model.release.complete();
    });
    final backend = _DelayedEditBackend(
      agent: ToolLoopAgent(model: model),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    expect(
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'edit'),
      ),
      isTrue,
    );
    final send = chat.sendText('next');
    await model.started.future;
    backend.completions.single.completeError(StateError('edit rejected'));
    await Future<void>.delayed(Duration.zero);

    expect(chat.error, isA<StateError>());
    expect(chat.status, ChatStatus.error);
    model.release.complete();
    await send;
  });

  test(
    'restoring a transcript supersedes an older pending edit failure',
    () async {
      final initial = Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      );
      final backend = _DelayedEditBackend(
        agent: _textAgent('unused'),
        initial: initial,
      );
      final chat = ConversationChatController(ConversationController(backend));
      addTearDown(chat.dispose);

      expect(
        chat.updateMessage(
          'a1',
          const ModelMessage(role: ModelMessageRole.assistant, content: 'edit'),
        ),
        isTrue,
      );
      await Future<void>.delayed(Duration.zero);
      await chat.conversationController.restore(
        ConversationCodec.encode(initial),
      );
      backend.completions.single.completeError(
        StateError('stale edit rejected'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(chat.error, isNull);
      expect(chat.status, ChatStatus.ready);
      expect(chat.chatMessages.single.message.text, 'old');
    },
  );

  test(
    'serializes edits per message and retains the latest optimistic text',
    () async {
      final backend = _DelayedEditBackend(
        agent: _textAgent('unused'),
        initial: Conversation(
          id: 'chat-1',
          messages: [
            ConversationMessage(
              id: 'a1',
              role: ConversationRole.assistant,
              parts: [TextPart(id: 'p1', text: 'old')],
            ),
          ],
        ),
      );
      final chat = ConversationChatController(ConversationController(backend));
      addTearDown(chat.dispose);

      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'first'),
      );
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'last'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(backend.completions, hasLength(1));

      backend.completions.single.complete();
      await pumpUntil(() => backend.completions.length == 2);
      expect(chat.chatMessages.single.message.text, 'last');
      expect(
        (backend.conversation.messages.single.parts.single as TextPart).text,
        'first',
      );

      backend.completions[1].complete();
      await Future<void>.delayed(Duration.zero);
      expect(
        (backend.conversation.messages.single.parts.single as TextPart).text,
        'last',
      );
      expect(chat.chatMessages.single.message.text, 'last');
    },
  );

  test('edit queues are independent for different messages', () async {
    final backend = _DelayedEditBackend(
      agent: _textAgent('unused'),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'one')],
          ),
          ConversationMessage(
            id: 'a2',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p2', text: 'two')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'first'),
    );
    chat.updateMessage(
      'a2',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'second'),
    );

    expect(backend.writes.map((message) => message.id), ['a1', 'a2']);
    backend.completions[0].complete();
    backend.completions[1].complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('a failed edit does not prevent the next queued edit', () async {
    final backend = _DelayedEditBackend(
      agent: _textAgent('unused'),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'first'),
    );
    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'last'),
    );
    expect(backend.completions, hasLength(1));

    backend.completions[0].completeError(StateError('first write failed'));
    await pumpUntil(() => backend.completions.length == 2);
    expect(chat.error, isA<StateError>());
    backend.completions[1].complete();
    await Future<void>.delayed(Duration.zero);

    expect(
      (backend.conversation.messages.single.parts.single as TextPart).text,
      'last',
    );
    expect(chat.chatMessages.single.message.text, 'last');
    expect(chat.status, ChatStatus.error);
  });

  test('restore releases queued edits for the restored transcript', () async {
    final initial = Conversation(
      id: 'chat-1',
      messages: [
        ConversationMessage(
          id: 'a1',
          role: ConversationRole.assistant,
          parts: [TextPart(id: 'p1', text: 'old')],
        ),
      ],
    );
    final backend = _DelayedEditBackend(
      agent: _textAgent('unused'),
      initial: initial,
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'stale'),
    );
    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'queued'),
    );
    await chat.conversationController.restore(
      ConversationCodec.encode(initial),
    );
    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'restored'),
    );
    expect(backend.completions, hasLength(2));

    backend.completions[0].complete();
    await Future<void>.delayed(Duration.zero);
    expect(backend.completions, hasLength(2));
    backend.completions[1].complete();
    await Future<void>.delayed(Duration.zero);
    expect(
      (backend.conversation.messages.single.parts.single as TextPart).text,
      'restored',
    );
  });

  test('edits stay disabled through intermediate restore snapshots', () async {
    final initial = Conversation(
      id: 'chat-1',
      messages: [
        ConversationMessage(
          id: 'a1',
          role: ConversationRole.assistant,
          parts: [TextPart(id: 'p1', text: 'original')],
        ),
      ],
    );
    final backend = _DelayedRestoreEditBackend(
      agent: _textAgent('unused'),
      initial: initial,
    );
    addTearDown(() {
      if (!backend.releaseRestore.isCompleted) {
        backend.releaseRestore.complete();
      }
    });
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    final restore = chat.conversationController.restore(
      ConversationCodec.encode(initial),
    );
    try {
      await backend.restoreEvent.future;
      await Future<void>.delayed(Duration.zero);
      expect(chat.chatMessages.single.message.text, 'interim');

      expect(
        chat.updateMessage(
          'a1',
          const ModelMessage(role: ModelMessageRole.assistant, content: 'edit'),
        ),
        isFalse,
      );
    } finally {
      if (!backend.releaseRestore.isCompleted) {
        backend.releaseRestore.complete();
      }
      await restore;
    }
  });

  test('backend status wins over a stale streaming adapter snapshot', () async {
    Conversation withStatus(ConversationMessageStatus status) => Conversation(
      id: 'chat-1',
      messages: [
        ConversationMessage(
          id: 'a1',
          role: ConversationRole.assistant,
          status: status,
          parts: [TextPart(id: 'p1', text: 'old')],
        ),
      ],
    );
    final backend = _AheadBackend(
      agent: _textAgent('unused'),
      initial: withStatus(ConversationMessageStatus.complete),
    )..shown = withStatus(ConversationMessageStatus.streaming);
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);
    expect(chat.isStreaming, isTrue);

    // The backend has finished, and the listeners have not heard of it yet.
    backend.shown = null;
    expect(chat.isStreaming, isTrue);
    expect(
      chat.updateMessage(
        'a1',
        const ModelMessage(role: ModelMessageRole.assistant, content: 'edited'),
      ),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);
    expect(chat.chatMessages.single.message.text, 'edited');
  });

  test('dispose prevents queued edits from reaching the backend', () async {
    final backend = _DelayedEditBackend(
      agent: _textAgent('unused'),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));

    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'first'),
    );
    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'queued'),
    );
    expect(backend.completions, hasLength(1));
    chat.dispose();
    backend.completions.single.complete();
    await Future<void>.delayed(Duration.zero);

    expect(backend.completions, hasLength(1));
  });

  test('stopping a stream retains a pending completed-message edit', () async {
    final model = _ControllableModel();
    addTearDown(() {
      if (!model.release.isCompleted) model.release.complete();
    });
    final backend = _DelayedEditBackend(
      agent: ToolLoopAgent(model: model),
      initial: Conversation(
        id: 'chat-1',
        messages: [
          ConversationMessage(
            id: 'a1',
            role: ConversationRole.assistant,
            parts: [TextPart(id: 'p1', text: 'old')],
          ),
        ],
      ),
    );
    final chat = ConversationChatController(ConversationController(backend));
    addTearDown(chat.dispose);

    chat.updateMessage(
      'a1',
      const ModelMessage(role: ModelMessageRole.assistant, content: 'edited'),
    );
    final send = chat.sendText('next');
    await model.started.future;
    await chat.stop();

    expect(
      chat.chatMessages
          .firstWhere((message) => message.id == 'a1')
          .message
          .text,
      'edited',
    );
    backend.completions.single.complete();
    model.release.complete();
    await send;
  });
}
