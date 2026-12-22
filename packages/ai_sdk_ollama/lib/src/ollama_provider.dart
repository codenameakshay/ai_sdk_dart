import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

/// Ollama provider for local language models and embeddings.
///
/// Use [call] to create a language model, and [embedding] for an embedding
/// model. Requires a running Ollama instance (default: http://localhost:11434).
///
/// Example:
/// ```dart
/// final model = ollama('llama3.2');
/// final embedder = ollama.embedding('nomic-embed-text');
/// ```
class OllamaProvider {
  OllamaProvider({this.baseUrl, Dio? client})
    : _client = client ?? _ollamaDio(baseUrl: baseUrl),
      _ownsClient = client == null;

  /// Base URL — defaults to `http://localhost:11434/api`.
  final String? baseUrl;

  final Dio _client;
  final bool _ownsClient;

  void dispose({bool force = true}) {
    if (_ownsClient) {
      _client.close(force: force);
    }
  }

  /// Returns a language model for the given [model].
  LanguageModelV4 call(String model) =>
      _OllamaLanguageModel(model: model, client: _client);

  /// Returns an embedding model for the given [model].
  EmbeddingModelV2<String> embedding(String model) =>
      _OllamaEmbeddingModel(model: model, client: _client);
}

/// Default Ollama provider instance (connects to http://localhost:11434).
final ollama = OllamaProvider();

// ---------------------------------------------------------------------------
// HTTP helper
// ---------------------------------------------------------------------------

Dio _ollamaDio({String? baseUrl}) => createProviderDio(
  baseUrl: baseUrl ?? 'http://localhost:11434/api',
  headers: {'Content-Type': 'application/json'},
);

// ---------------------------------------------------------------------------
// Language model
// ---------------------------------------------------------------------------

class _OllamaLanguageModel extends LanguageModelV4 {
  _OllamaLanguageModel({required this.model, required this.client});

  final String model;
  final Dio client;

  @override
  String get modelId => model;

  @override
  String get provider => 'ollama';

  @override
  String get specificationVersion => 'v4';

  /// Build Ollama `/api/chat` messages from a [LanguageModelV4Prompt].
  ///
  /// Image parts are attached to the message via the Ollama `images` field
  /// (base64 strings, no `data:` prefix). Assistant tool calls and `tool`
  /// result messages are preserved rather than dropped.
  List<Map<String, dynamic>> _buildMessages(LanguageModelV4Prompt prompt) {
    final messages = <Map<String, dynamic>>[];
    if (prompt.system != null) {
      messages.add({'role': 'system', 'content': prompt.system!});
    }
    for (final msg in prompt.messages) {
      final role = switch (msg.role) {
        LanguageModelV4Role.user => 'user',
        LanguageModelV4Role.assistant => 'assistant',
        LanguageModelV4Role.tool => 'tool',
        LanguageModelV4Role.system => 'system',
      };

      // Tool result messages: one Ollama `tool` message per result part.
      if (role == 'tool') {
        final toolResults = msg.content
            .whereType<LanguageModelV4ToolResultPart>();
        var emitted = false;
        for (final result in toolResults) {
          messages.add({
            'role': 'tool',
            'tool_name': result.toolName,
            'content': _toolResultText(result),
          });
          emitted = true;
        }
        if (emitted) continue;
      }

      final textContent = msg.content
          .whereType<LanguageModelV4TextPart>()
          .map((p) => p.text)
          .join('\n');

      // Assistant messages may carry tool calls.
      if (role == 'assistant') {
        final toolCalls = msg.content
            .whereType<LanguageModelV4ToolCallPart>()
            .map(
              (call) => {
                'function': {'name': call.toolName, 'arguments': call.input},
              },
            )
            .toList();
        if (toolCalls.isNotEmpty) {
          messages.add({
            'role': 'assistant',
            'content': textContent,
            'tool_calls': toolCalls,
          });
          continue;
        }
      }

      // Collect base64 image data for the Ollama `images` field.
      final images = <String>[];
      for (final part in msg.content) {
        if (part is LanguageModelV4ImagePart) {
          final b64 = _imageBase64(part.image);
          if (b64 != null) images.add(b64);
        } else if (part is LanguageModelV4FilePart &&
            part.mediaType.startsWith('image/')) {
          final b64 = _imageBase64(part.data);
          if (b64 != null) images.add(b64);
        }
      }

      messages.add({
        'role': role,
        'content': textContent,
        if (images.isNotEmpty) 'images': images,
      });
    }
    return messages;
  }

  String _toolResultText(LanguageModelV4ToolResultPart result) {
    final output = result.output;
    if (output is ToolResultOutputText) return output.text;
    if (output is ToolResultOutputErrorText) return output.text;
    if (output is ToolResultOutputJson) return jsonEncode(output.value);
    if (output is ToolResultOutputErrorJson) {
      return jsonEncode(output.value);
    }
    if (output is ToolResultOutputExecutionDenied) return output.reason;
    if (output is ToolResultOutputContent) {
      if (output.parts.any((part) => part is! LanguageModelV4TextPart)) {
        throw UnsupportedError(
          'Ollama cannot serialize non-text tool result content.',
        );
      }
      return output.parts
          .whereType<LanguageModelV4TextPart>()
          .map((p) => p.text)
          .join('\n');
    }
    return '';
  }

  /// Serialize function tools into Ollama's OpenAI-style `tools` field.
  List<Map<String, dynamic>> _buildTools(List<LanguageModelV4Tool> tools) {
    return tools
        .map(
          (tool) => switch (tool) {
            LanguageModelV4FunctionTool() => {
              'type': 'function',
              'function': {
                'name': tool.name,
                if (tool.description != null) 'description': tool.description,
                'parameters': tool.inputSchema,
              },
            },
            LanguageModelV4ProviderDefinedTool() => {
              'type': tool.id,
              'name': tool.name,
              if (tool.description != null) 'description': tool.description,
              ...tool.args,
            },
          },
        )
        .toList();
  }

  Map<String, dynamic> _buildBody(LanguageModelV4CallOptions options) {
    final providerOptions = options.providerOptions?['ollama'];
    final ollamaOptions = <String, dynamic>{
      if (options.maxOutputTokens != null)
        'num_predict': options.maxOutputTokens,
      if (options.temperature != null) 'temperature': options.temperature,
      if (options.topP != null) 'top_p': options.topP,
      if (options.topK != null) 'top_k': options.topK,
      if (options.seed != null) 'seed': options.seed,
      if (options.stopSequences.isNotEmpty) 'stop': options.stopSequences,
      ...?providerOptions,
    };

    return <String, dynamic>{
      'model': model,
      'messages': _buildMessages(options.prompt),
      if (options.tools.isNotEmpty) 'tools': _buildTools(options.tools),
      if (ollamaOptions.isNotEmpty) 'options': ollamaOptions,
      'stream': false,
    };
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    final body = _buildBody(options);
    final cancellation = DioCancellationScope(options.abortSignal);
    if (options.abortSignal?.isCancelled == true) {
      await cancellation.dispose();
      throw const AiOperationCancelledError();
    }

    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        '/chat',
        data: body,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw await apiErrorFromDioException(e, provider: provider);
    } catch (_) {
      await cancellation.dispose();
      rethrow;
    }
    await cancellation.dispose();
    final data = response.data;
    if (data == null) {
      throw _invalidResponse(response);
    }

    try {
      final message = data['message'] as Map<String, dynamic>?;
      final text = (message?['content'] as String?) ?? '';
      final rawFinishReason = data['done_reason'] as String?;

      final content = <LanguageModelV4ContentPart>[];
      if (text.isNotEmpty) {
        content.add(LanguageModelV4TextPart(text: text));
      }
      content.addAll(_parseToolCalls(message?['tool_calls'] as List?));

      return LanguageModelV4GenerateResult(
        content: content,
        finishReason: content.any((p) => p is LanguageModelV4ToolCallPart)
            ? LanguageModelV4FinishReason.toolCalls
            : _mapFinishReason(rawFinishReason),
        rawFinishReason: rawFinishReason,
        usage: _usageFrom(data),
      );
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    // Override stream to true for streaming mode.
    final body = _buildBody(options);
    body['stream'] = true;
    final cancellation = DioCancellationScope(
      options.abortSignal,
      alwaysCreateToken: true,
    );
    if (options.abortSignal?.isCancelled == true) {
      await cancellation.dispose();
      throw const AiOperationCancelledError();
    }

    final Response<ResponseBody> response;
    try {
      response = await client.post<ResponseBody>(
        '/chat',
        data: body,
        options: Options(
          responseType: ResponseType.stream,
          headers: options.headers,
        ),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw await apiErrorFromDioException(e, provider: provider);
    } catch (_) {
      await cancellation.dispose();
      rethrow;
    }

    final controller = StreamController<LanguageModelV4StreamPart>();
    controller.onCancel = () async {
      if (cancellation.token case final token?) {
        if (!token.isCancelled) token.cancel('stream subscription cancelled');
      }
      await cancellation.dispose();
    };
    final responseHeaders = response.headers.map.map(
      (key, value) => MapEntry(key, value.join(',')),
    );
    final responseTimestamp = DateTime.now().toUtc();
    final responseBody = response.data;
    if (responseBody == null) {
      await cancellation.dispose();
      throw _invalidResponse(response);
    }
    unawaited(() async {
      try {
        await _processStream(
          responseBody.stream,
          controller,
          includeRawChunks: options.includeRawChunks,
          responseHeaders: responseHeaders,
          responseTimestamp: responseTimestamp,
          isCancelled: () => cancellation.isCancelled,
        );
      } catch (e) {
        if (!controller.isClosed) {
          if (!cancellation.isCancelled) {
            controller.add(StreamPartError(error: e));
          }
          await controller.close();
        }
      } finally {
        await cancellation.dispose();
      }
    }());

    return LanguageModelV4StreamResult(
      stream: controller.stream,
      request: LanguageModelV4RequestMetadata(body: body),
      response: LanguageModelV4ResponseMetadata(
        modelId: model,
        timestamp: responseTimestamp,
        headers: responseHeaders,
      ),
    );
  }

  Future<void> _processStream(
    Stream<List<int>> byteStream,
    StreamController<LanguageModelV4StreamPart> controller, {
    required bool includeRawChunks,
    required Map<String, String> responseHeaders,
    required DateTime responseTimestamp,
    required bool Function() isCancelled,
  }) async {
    var textStarted = false;
    var sawAnyToolCall = false;
    var sawTerminalEvent = false;
    Map<String, dynamic>? lastEvent;
    controller.add(const StreamPartStreamStart());
    await for (final line
        in utf8.decoder.bind(byteStream).transform(const LineSplitter())) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final event = jsonDecode(trimmed) as Map<String, dynamic>;
        lastEvent = event;
        if (includeRawChunks) {
          controller.add(StreamPartRaw(rawValue: event));
        }
        final errorMessage = event['error'];
        if (errorMessage is String) {
          controller.add(
            StreamPartError(
              error: AiApiCallError(
                errorMessage,
                responseBody: trimmed,
                responseHeaders: responseHeaders,
              ),
            ),
          );
          await controller.close();
          return;
        }
        final message = event['message'] as Map<String, dynamic>?;
        final content = message?['content'] as String?;
        if (content != null && content.isNotEmpty) {
          if (!textStarted) {
            textStarted = true;
            controller.add(const StreamPartTextStart(id: 'text-0'));
          }
          controller.add(StreamPartTextDelta(id: 'text-0', delta: content));
        }

        // Ollama emits whole tool calls (not incremental deltas).
        final toolCalls = _parseToolCalls(message?['tool_calls'] as List?);
        for (final call in toolCalls) {
          sawAnyToolCall = true;
          controller.add(
            StreamPartToolInputStart(
              id: call.toolCallId,
              toolName: call.toolName,
            ),
          );
          controller.add(
            StreamPartToolInputDelta(
              id: call.toolCallId,
              delta: jsonEncode(call.input),
            ),
          );
          controller.add(StreamPartToolInputEnd(id: call.toolCallId));
          controller.add(StreamPartToolCall(toolCall: call));
        }

        final done = event['done'] as bool? ?? false;
        if (done) {
          sawTerminalEvent = true;
          final doneReason = event['done_reason'] as String?;
          if (textStarted) {
            controller.add(const StreamPartTextEnd(id: 'text-0'));
          }
          controller.add(
            StreamPartResponseMetadata(
              metadata: LanguageModelV4ResponseMetadata(
                modelId: model,
                timestamp: responseTimestamp,
                headers: responseHeaders,
                body: lastEvent,
              ),
            ),
          );
          controller.add(
            StreamPartFinish(
              finishReason: sawAnyToolCall
                  ? LanguageModelV4FinishReason.toolCalls
                  : _mapFinishReason(doneReason),
              rawFinishReason: doneReason,
              usage: _usageFrom(event),
            ),
          );
        }
      } catch (_) {}
    }
    if (!sawTerminalEvent && !isCancelled()) {
      controller.add(
        StreamPartError(
          error: AiApiCallError(
            'Ollama stream ended before done: true.',
            responseHeaders: responseHeaders,
          ),
        ),
      );
    }
    await controller.close();
  }

  LanguageModelV4FinishReason _mapFinishReason(String? reason) {
    return switch (reason) {
      'stop' => LanguageModelV4FinishReason.stop,
      'length' => LanguageModelV4FinishReason.length,
      _ => LanguageModelV4FinishReason.other,
    };
  }

  /// Parse `message.tool_calls` from an Ollama response into tool-call parts.
  List<LanguageModelV4ToolCallPart> _parseToolCalls(List? toolCalls) {
    if (toolCalls == null) return const [];
    final out = <LanguageModelV4ToolCallPart>[];
    for (final raw in toolCalls.whereType<Map<String, dynamic>>()) {
      final function = raw['function'] as Map<String, dynamic>?;
      if (function == null) continue;
      // Ollama returns arguments as an already-decoded JSON object.
      final args = function['arguments'];
      out.add(
        LanguageModelV4ToolCallPart(
          toolCallId: raw['id']?.toString() ?? prefixedId('ollama-tool'),
          toolName: function['name']?.toString() ?? 'unknown_tool',
          input: args ?? <String, dynamic>{},
        ),
      );
    }
    return out;
  }

  /// Read real token usage from an Ollama response / final stream chunk.
  ///
  /// Ollama reports `prompt_eval_count` (input) and `eval_count` (output).
  LanguageModelV4Usage _usageFrom(Map<String, dynamic> data) {
    final input = (data['prompt_eval_count'] as num?)?.toInt();
    final output = (data['eval_count'] as num?)?.toInt();
    return LanguageModelV4Usage(
      inputTokens: LanguageModelV4InputTokenUsage(total: input),
      outputTokens: LanguageModelV4OutputTokenUsage(total: output),
    );
  }

  /// Resolve raw base64 image data (no `data:` prefix) from data content.
  String? _imageBase64(LanguageModelV4DataContent data) {
    return switch (data) {
      DataContentBytes(:final bytes) => base64Encode(bytes),
      DataContentBase64(:final base64) => base64,
      // Ollama embeds images inline; remote URLs are not supported here.
      DataContentUrl() => null,
      DataContentProviderReference() => throw UnsupportedError(
        'Ollama does not accept provider file references',
      ),
    };
  }
}

// ---------------------------------------------------------------------------
// Embedding model
// ---------------------------------------------------------------------------

class _OllamaEmbeddingModel implements EmbeddingModelV2<String> {
  @override
  int? get maxEmbeddingsPerCall => null;

  @override
  bool get supportsParallelCalls => true;

  _OllamaEmbeddingModel({required this.model, required this.client});

  final String model;
  final Dio client;

  @override
  String get modelId => model;

  @override
  String get provider => 'ollama';

  @override
  String get specificationVersion => 'v2';

  @override
  Future<EmbeddingModelV2GenerateResult<String>> doEmbed(
    EmbeddingModelV2CallOptions<String> options,
  ) async {
    final providerOptions = options.providerOptions?['ollama'];
    final body = <String, dynamic>{
      'model': model,
      'input': options.values,
      ...?providerOptions,
    };

    final cancellation = DioCancellationScope(options.abortSignal);
    if (options.abortSignal?.isCancelled == true) {
      await cancellation.dispose();
      throw const AiOperationCancelledError();
    }

    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        '/embed',
        data: body,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw await apiErrorFromDioException(e, provider: provider);
    } catch (_) {
      await cancellation.dispose();
      rethrow;
    }
    await cancellation.dispose();
    final data = response.data;
    if (data == null) {
      throw _invalidResponse(response);
    }
    try {
      final embeddingsList = (data['embeddings'] as List?) ?? [];
      if (embeddingsList.length != options.values.length) {
        throw const FormatException(
          'Expected one embedding row for each input.',
        );
      }
      int? dimensions;
      final embeddings = embeddingsList.indexed.map((entry) {
        final rawVector = entry.$2;
        if (rawVector is! List ||
            rawVector.isEmpty ||
            rawVector.any((value) => value is! num || !value.isFinite)) {
          throw const FormatException(
            'Embedding vectors must contain finite numbers.',
          );
        }
        dimensions ??= rawVector.length;
        if (rawVector.length != dimensions) {
          throw const FormatException(
            'Embedding dimensions differ between rows.',
          );
        }
        final vector = rawVector
            .map((value) => (value as num).toDouble())
            .toList();
        return EmbeddingModelV2Embedding<String>(
          value: options.values[entry.$1],
          embedding: vector,
        );
      }).toList();

      return EmbeddingModelV2GenerateResult<String>(embeddings: embeddings);
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }
}

AiApiCallError _invalidResponse<T>(Response<T> response, [Object? cause]) =>
    AiApiCallError(
      'Ollama returned an invalid 2xx response body.',
      statusCode: response.statusCode,
      url: response.requestOptions.uri.toString(),
      cause: cause,
    );
