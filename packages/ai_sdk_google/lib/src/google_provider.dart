import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:dio/dio.dart';

import 'google_model_limits.dart';

/// Google Generative AI provider for Gemini language, embedding and speech
/// models.
///
/// Use [call] for language models, [embedding] for embeddings and [speech] for
/// text-to-speech.
///
/// Example:
/// ```dart
/// final model = google('gemini-3.5-flash-lite');
/// final result = await generateText(model: model, prompt: 'Hello');
/// ```
class GoogleGenerativeAIProvider {
  GoogleGenerativeAIProvider({
    this.apiKey,
    this.baseUrl,
    CredentialProvider? credentialProvider,
    Dio? client,
  }) : _credentialProvider =
           credentialProvider ??
           (() => apiKey ?? const String.fromEnvironment('GOOGLE_API_KEY')),
       _client = client ?? _googleDio(baseUrl: baseUrl),
       _ownsClient = client == null;

  /// API key (defaults to `GOOGLE_API_KEY` environment variable).
  final String? apiKey;

  /// Base URL for the API.
  final String? baseUrl;

  final CredentialProvider _credentialProvider;
  final Dio _client;
  final bool _ownsClient;

  Future<String> _apiKey() async {
    final key = await _credentialProvider();
    if (key == null || key.isEmpty) {
      throw StateError('Missing GOOGLE_API_KEY for Google provider.');
    }
    return key;
  }

  void dispose({bool force = true}) {
    if (_ownsClient) {
      _client.close(force: force);
    }
  }

  /// Returns a language model for the given [modelId].
  LanguageModelV4 call(String modelId) =>
      _GoogleLanguageModel(modelId: modelId, client: _client, apiKey: _apiKey);

  /// Returns an embedding model for the given [modelId], such as
  /// `gemini-embedding-2`.
  ///
  /// Every input gets its own vector. The `google` provider options are added to
  /// each embedding request, for example `{'outputDimensionality': 768}`.
  ///
  /// `gemini-embedding-2` returns unit vectors at every size and does not
  /// support `taskType`: put the task in the text instead, for example
  /// `task: search result | query: ...`. `gemini-embedding-001` supports
  /// `taskType`, but does not normalize vectors smaller than 3072.
  EmbeddingModelV2<String> embedding(String modelId) =>
      _GoogleEmbeddingModel(modelId: modelId, client: _client, apiKey: _apiKey);

  /// Returns a text-to-speech model for the given [modelId], such as
  /// `gemini-3.8-flash-lite-tts` or `gemini-3.8-flash-tts`.
  ///
  /// ```dart
  /// final speech = await generateSpeech(
  ///   model: google.speech('gemini-3.8-flash-lite-tts'),
  ///   text: 'Have a wonderful day!',
  /// );
  /// await File('speech.wav').writeAsBytes(speech.audio);
  /// ```
  ///
  /// The settings of `generateSpeech` work like this:
  ///
  /// - `voice`: a prebuilt voice name, or a `voice_...` or `voicekey_...` id.
  ///   The default is `Kore`.
  /// - `format`: `wav` (the default), `mp3`, `pcm`, `mulaw` or `alaw`. `wav`
  ///   works with every Gemini speech model. `pcm`, `mulaw` and `alaw` have no
  ///   file header; the sample rate is in the returned media type. PCM is
  ///   16-bit little-endian. Any other format throws an [UnsupportedError].
  /// - `speed`: Gemini has no such setting, so any value other than `1` throws
  ///   an [UnsupportedError]. Set a style such as `speaking slowly` instead.
  ///
  /// Set how the text is spoken with the provider option
  /// `{'google': {'style': 'calm and warm'}}`, which needs a Gemini 3.8 speech
  /// model. A `generationConfig` provider option is merged over the generated
  /// one, key by key. Other `google` options are added to the request body.
  ///
  /// Throws an [AiApiCallError] when the API rejects the request or returns no
  /// audio.
  SpeechModelV1 speech(String modelId) =>
      _GoogleSpeechModel(modelId: modelId, client: _client, apiKey: _apiKey);
}

/// Default Google Generative AI provider instance.
final google = GoogleGenerativeAIProvider();

class _GoogleLanguageModel extends LanguageModelV4 {
  _GoogleLanguageModel({
    required this.modelId,
    required this.client,
    required this.apiKey,
  });

  @override
  final String modelId;
  final Dio client;
  final CredentialProvider apiKey;

  @override
  String get provider => 'google';

  @override
  String get specificationVersion => 'v4';

  /// The request body for [doGenerate] and [doStream], with a warning for each
  /// setting that [modelId] cannot take as given.
  ({Map<String, dynamic> body, List<LanguageModelV4Warning> warnings})
  _buildRequest(LanguageModelV4CallOptions options) {
    final (:config, :warnings) = fitGoogleSettings(modelId, options);
    final contents = _toGoogleContents(options.prompt.messages);
    if (requiresThoughtSignature(modelId)) {
      _signUnsignedToolCalls(contents, warnings);
    }
    return (
      body: {
        'contents': contents,
        if (options.prompt.system != null)
          'systemInstruction': {
            'parts': [
              {'text': options.prompt.system},
            ],
          },
        'generationConfig': {
          if (options.maxOutputTokens != null)
            'maxOutputTokens': options.maxOutputTokens,
          if (options.stopSequences.isNotEmpty)
            'stopSequences': options.stopSequences,
          if (options.responseFormat
              case final LanguageModelV4JsonResponseFormat format) ...{
            'responseMimeType': 'application/json',
            'responseJsonSchema': ?format.schema,
          },
          ...config,
        },
        if (options.tools.isNotEmpty) 'tools': _buildGoogleTools(options.tools),
        ..._googleToolChoicePayload(options.toolChoice),
        ...?_googleProviderOptions(options.providerOptions),
      },
      warnings: warnings,
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedApiKey = await cancellation.run(
      () async => (await apiKey())!,
    );
    final modelPath = _modelPath(modelId);
    final (body: requestBody, warnings: requestWarnings) = await cancellation
        .run(() => _buildRequest(options));

    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        '/$modelPath:generateContent',
        queryParameters: {'key': resolvedApiKey},
        data: requestBody,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    }
    await cancellation.dispose();

    final data = response.data;
    if (data == null) throw _invalidResponse(response);
    try {
      final rawCandidates = data['candidates'];
      if (rawCandidates is List) {
        for (final candidate in rawCandidates) {
          if (candidate is! Map) throw StateError('candidate is not an object');
          final content = candidate['content'];
          if (content is Map) {
            final parts = content['parts'];
            if (parts is List && parts.any((part) => part is! Map)) {
              throw StateError('content part is not an object');
            }
            if (parts != null && parts is! List) {
              throw StateError('content parts are not a list');
            }
          } else if (content != null) {
            throw StateError('candidate content is not an object');
          }
        }
      } else if (rawCandidates != null) {
        throw StateError('candidates are not a list');
      }
      final usage = data['usageMetadata'];
      if (usage != null && usage is! Map) {
        throw StateError('usage metadata is not an object');
      }
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
    try {
      final candidates = (data['candidates'] as List?) ?? const [];
      final first = candidates.isNotEmpty
          ? (candidates.first as Map).cast<String, dynamic>()
          : <String, dynamic>{};

      final content = <LanguageModelV4ContentPart>[];
      final contentObj =
          (first['content'] as Map?)?.cast<String, dynamic>() ??
          <String, dynamic>{};
      final parts = (contentObj['parts'] as List?) ?? const [];
      for (final part in parts) {
        final partMap = (part as Map).cast<String, dynamic>();
        if (partMap['text'] is String) {
          final text = partMap['text'].toString();
          if (text.isNotEmpty) {
            if (partMap['thought'] == true) {
              content.add(
                LanguageModelV4ReasoningPart(
                  text: text,
                  providerOptions: {
                    provider: {
                      'thought': true,
                      if (partMap['thoughtSignature'] != null)
                        'thoughtSignature': partMap['thoughtSignature'],
                    },
                  },
                ),
              );
            } else {
              content.add(
                LanguageModelV4TextPart(
                  text: text,
                  providerOptions: _googleThoughtOptions(partMap),
                ),
              );
            }
          }
        }
        final functionCall = (partMap['functionCall'] as Map?)
            ?.cast<String, dynamic>();
        if (functionCall != null) {
          final toolCall = _parseGoogleFunctionCall(functionCall);
          content.add(
            LanguageModelV4ToolCallPart(
              toolCallId: toolCall.id ?? prefixedId('tool'),
              toolName: toolCall.toolName,
              input: toolCall.input,
              providerOptions: _googleThoughtOptions(partMap),
            ),
          );
        }

        final fileData = (partMap['fileData'] as Map?)?.cast<String, dynamic>();
        if (fileData != null) {
          final uri = fileData['fileUri']?.toString();
          final mime =
              fileData['mimeType']?.toString() ?? 'application/octet-stream';
          if (uri != null && uri.isNotEmpty) {
            final parsed = Uri.tryParse(uri);
            if (parsed != null) {
              content.add(
                LanguageModelV4FilePart(
                  data: DataContentUrl(parsed),
                  mediaType: mime,
                ),
              );
            }
          }
        }

        final inlineData = (partMap['inlineData'] as Map?)
            ?.cast<String, dynamic>();
        if (inlineData != null) {
          final mime =
              inlineData['mimeType']?.toString() ?? 'application/octet-stream';
          final data = inlineData['data']?.toString();
          if (data != null && data.isNotEmpty) {
            content.add(
              LanguageModelV4FilePart(
                data: DataContentBase64(data),
                mediaType: mime,
                providerOptions: _googleThoughtOptions(partMap),
              ),
            );
          }
        }
      }

      final grounding =
          (first['groundingMetadata'] as Map?)?.cast<String, dynamic>() ??
          <String, dynamic>{};
      final chunks = (grounding['groundingChunks'] as List?) ?? const [];
      for (var i = 0; i < chunks.length; i++) {
        final chunk = (chunks[i] as Map).cast<String, dynamic>();
        final web = (chunk['web'] as Map?)?.cast<String, dynamic>();
        if (web == null) continue;
        final url = web['uri']?.toString();
        if (url == null || url.isEmpty) continue;
        content.add(
          LanguageModelV4SourcePart(
            id: 'google_source_$i',
            url: url,
            title: web['title']?.toString(),
            providerMetadata: chunk,
          ),
        );
      }

      final usage = (data['usageMetadata'] as Map?)?.cast<String, dynamic>();
      final warnings = [...requestWarnings, ..._readGoogleWarnings(data)];
      final candidateFinishReason = first['finishReason']?.toString();
      final promptBlockReason = _googlePromptBlockReason(data);
      final rawFinishReason = candidateFinishReason ?? promptBlockReason;
      return LanguageModelV4GenerateResult(
        content: content,
        finishReason: candidateFinishReason != null
            ? _mapGoogleFinishReason(candidateFinishReason)
            : _mapGooglePromptBlockReason(promptBlockReason),
        rawFinishReason: rawFinishReason,
        usage: usage == null ? null : _googleUsageFrom(usage),
        warnings: warnings,
        request: LanguageModelV4RequestMetadata(body: requestBody),
        response: LanguageModelV4ResponseMetadata(
          modelId: modelId,
          timestamp: DateTime.now().toUtc(),
          headers: response.headers.map.map(
            (key, value) => MapEntry(key, value.join(',')),
          ),
          body: data,
        ),
      );
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(
      options.abortSignal,
      alwaysCreateToken: true,
    );
    final resolvedApiKey = await cancellation.run(
      () async => (await apiKey())!,
    );
    final modelPath = _modelPath(modelId);
    final (body: requestBody, warnings: requestWarnings) = await cancellation
        .run(() => _buildRequest(options));
    final Response<ResponseBody> response;
    try {
      response = await client.post<ResponseBody>(
        '/$modelPath:streamGenerateContent',
        queryParameters: {'alt': 'sse', 'key': resolvedApiKey},
        data: requestBody,
        options: Options(
          responseType: ResponseType.stream,
          headers: options.headers,
        ),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    }

    final body = response.data;
    if (body == null) {
      // Defensive; Dio stream body is never null on a 200 streaming response.
      // coverage:ignore-start
      await cancellation.dispose();
      throw StateError('Google stream response body is null.');
      // coverage:ignore-end
    }

    final controller = StreamController<LanguageModelV4StreamPart>();
    controller.onCancel = () async {
      final token = cancellation.token;
      if (token != null && !token.isCancelled) {
        token.cancel('stream subscription cancelled');
      }
      await cancellation.dispose();
    };
    var textStarted = false;
    ProviderMetadata? textProviderOptions;
    var streamStarted = false;
    var sawTerminalEvent = false;
    final activeToolCalls = <int, _GoogleStreamFunctionCallState>{};
    final activeReasoning = <int, _GoogleStreamReasoningState>{};
    var reasoningCount = 0;

    // Called before the first part that follows a thought, so the content has
    // the order in which the model sent it.
    void endReasoning() {
      for (final state in activeReasoning.values) {
        controller.add(
          StreamPartReasoningEnd(
            id: state.id,
            providerMetadata: state.providerMetadata,
          ),
        );
      }
      activeReasoning.clear();
    }

    LanguageModelV4Usage? streamUsage;
    final warnings = [...requestWarnings];
    Map<String, dynamic>? lastChunk;
    final responseHeaders = response.headers.map.map(
      (key, value) => MapEntry(key, value.join(',')),
    );
    final responseTimestamp = DateTime.now().toUtc();

    unawaited(() async {
      try {
        await for (final payload in sseDataLines(body.stream)) {
          final json = _safeParseMap(payload);
          if (json == null) continue;
          lastChunk = json;
          warnings.addAll(_readGoogleWarnings(json));
          if (!streamStarted) {
            streamStarted = true;
            controller.add(
              StreamPartStreamStart(warnings: List.unmodifiable(warnings)),
            );
          }
          if (options.includeRawChunks) {
            controller.add(StreamPartRaw(rawValue: json));
          }
          final usage = (json['usageMetadata'] as Map?)
              ?.cast<String, dynamic>();
          if (usage != null) {
            streamUsage = _googleUsageFrom(usage);
          }
          final candidates = (json['candidates'] as List?) ?? const [];
          if (candidates.isEmpty) {
            final blocked = _googlePromptBlockReason(json);
            if (blocked != null) {
              sawTerminalEvent = true;
              controller.add(
                StreamPartResponseMetadata(
                  metadata: LanguageModelV4ResponseMetadata(
                    modelId: modelId,
                    timestamp: responseTimestamp,
                    headers: responseHeaders,
                    body: lastChunk,
                  ),
                ),
              );
              controller.add(
                StreamPartFinish(
                  finishReason: _mapGooglePromptBlockReason(blocked),
                  rawFinishReason: blocked,
                  usage: streamUsage ?? const LanguageModelV4Usage(),
                  providerMetadata: {
                    provider: {
                      'model': modelId,
                      'timestamp': DateTime.now().toUtc().toIso8601String(),
                      if (warnings.isNotEmpty)
                        'warnings': warnings
                            .map((warning) => warning.type)
                            .toList(growable: false),
                    },
                  },
                ),
              );
            }
            continue;
          }
          final first = (candidates.first as Map).cast<String, dynamic>();
          final content =
              (first['content'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{};
          final parts = (content['parts'] as List?) ?? const [];
          for (var partIndex = 0; partIndex < parts.length; partIndex++) {
            final part = parts[partIndex];
            final map = (part as Map).cast<String, dynamic>();
            final text = map['text']?.toString();
            if (map['thought'] == true) {
              final thoughtSignature = map['thoughtSignature'];
              if ((text != null && text.isNotEmpty) ||
                  thoughtSignature != null) {
                final state = activeReasoning.putIfAbsent(partIndex, () {
                  final id = 'reasoning-${reasoningCount++}';
                  controller.add(
                    StreamPartReasoningStart(
                      id: id,
                      providerMetadata: {
                        provider: {'thought': true},
                      },
                    ),
                  );
                  return _GoogleStreamReasoningState(id);
                });
                if (thoughtSignature != null) {
                  state.thoughtSignature = thoughtSignature;
                }
                if (text != null && text.isNotEmpty) {
                  controller.add(
                    StreamPartReasoningDelta(id: state.id, delta: text),
                  );
                }
              }
            } else if (text != null) {
              textProviderOptions =
                  _googleThoughtOptions(map) ?? textProviderOptions;
            }
            if (text != null && text.isNotEmpty && map['thought'] != true) {
              endReasoning();
              if (!textStarted) {
                textStarted = true;
                controller.add(const StreamPartTextStart(id: 'text-0'));
              }
              controller.add(StreamPartTextDelta(id: 'text-0', delta: text));
            }

            final functionCall = (map['functionCall'] as Map?)
                ?.cast<String, dynamic>();
            if (functionCall != null) {
              endReasoning();
              final toolCall = _parseGoogleFunctionCall(functionCall);
              var state = activeToolCalls[partIndex];
              if (state == null ||
                  state.toolName != toolCall.toolName ||
                  (toolCall.id != null && state.toolCallId != toolCall.id)) {
                if (state != null) {
                  _emitGoogleToolCall(controller, state);
                  // Queue the new call after the calls that came before it.
                  activeToolCalls.remove(partIndex);
                }
                state = _GoogleStreamFunctionCallState(
                  toolCallId: toolCall.id ?? prefixedId('tool'),
                  toolName: toolCall.toolName,
                  input: toolCall.input,
                  providerOptions: _googleThoughtOptions(map),
                );
                activeToolCalls[partIndex] = state;
                controller.add(
                  StreamPartToolInputStart(
                    id: state.toolCallId,
                    toolName: state.toolName,
                  ),
                );
              }
              final providerOptions = _googleThoughtOptions(map);
              if (providerOptions != null) {
                state.providerOptions = providerOptions;
              }

              final argsDelta = _googleFunctionArgsDelta(
                previous: state.argsText,
                current: toolCall.argsText,
              );
              state
                ..input = toolCall.input
                ..argsText = toolCall.argsText;
              if (argsDelta.isNotEmpty) {
                controller.add(
                  StreamPartToolInputDelta(
                    id: state.toolCallId,
                    delta: argsDelta,
                  ),
                );
              }
            }

            final fileData = (map['fileData'] as Map?)?.cast<String, dynamic>();
            if (fileData != null) {
              final uri = fileData['fileUri']?.toString();
              final mime =
                  fileData['mimeType']?.toString() ??
                  'application/octet-stream';
              final parsed = uri == null ? null : Uri.tryParse(uri);
              if (parsed != null) {
                controller.add(
                  StreamPartFile(
                    file: LanguageModelV4FilePart(
                      data: DataContentUrl(parsed),
                      mediaType: mime,
                    ),
                  ),
                );
              }
            }

            final inlineData = (map['inlineData'] as Map?)
                ?.cast<String, dynamic>();
            if (inlineData != null) {
              final mime =
                  inlineData['mimeType']?.toString() ??
                  'application/octet-stream';
              final data = inlineData['data']?.toString();
              if (data != null && data.isNotEmpty) {
                controller.add(
                  StreamPartFile(
                    file: LanguageModelV4FilePart(
                      data: DataContentBase64(data),
                      mediaType: mime,
                      providerOptions: _googleThoughtOptions(map),
                    ),
                  ),
                );
              }
            }
          }

          final grounding =
              (first['groundingMetadata'] as Map?)?.cast<String, dynamic>() ??
              <String, dynamic>{};
          final chunks = (grounding['groundingChunks'] as List?) ?? const [];
          for (var i = 0; i < chunks.length; i++) {
            final chunk = (chunks[i] as Map).cast<String, dynamic>();
            final web = (chunk['web'] as Map?)?.cast<String, dynamic>();
            if (web == null) continue;
            final url = web['uri']?.toString();
            if (url == null || url.isEmpty) continue;
            controller.add(
              StreamPartSource(
                source: LanguageModelV4SourcePart(
                  id: 'google_source_$i',
                  url: url,
                  title: web['title']?.toString(),
                  providerMetadata: chunk,
                ),
              ),
            );
          }

          final finishReason = first['finishReason']?.toString();
          if (finishReason != null) {
            sawTerminalEvent = true;
            endReasoning();
            if (textStarted) {
              controller.add(
                StreamPartTextEnd(
                  id: 'text-0',
                  providerMetadata: textProviderOptions,
                ),
              );
            }
            for (final state in activeToolCalls.values.toList()) {
              _emitGoogleToolCall(controller, state);
            }
            activeToolCalls.clear();
            controller.add(
              StreamPartResponseMetadata(
                metadata: LanguageModelV4ResponseMetadata(
                  modelId: modelId,
                  timestamp: responseTimestamp,
                  headers: responseHeaders,
                  body: lastChunk,
                ),
              ),
            );
            controller.add(
              StreamPartFinish(
                finishReason: _mapGoogleFinishReason(finishReason),
                rawFinishReason: finishReason,
                usage: streamUsage ?? const LanguageModelV4Usage(),
                providerMetadata: {
                  provider: {
                    'model': modelId,
                    'timestamp': DateTime.now().toUtc().toIso8601String(),
                    if (warnings.isNotEmpty)
                      'warnings': warnings
                          .map((warning) => warning.type)
                          .toList(growable: false),
                  },
                },
              ),
            );
          }
        }
        if (!sawTerminalEvent && !cancellation.isCancelled) {
          if (!streamStarted) {
            streamStarted = true;
            controller.add(StreamPartStreamStart(warnings: requestWarnings));
          }
          controller.add(
            StreamPartError(
              error: AiApiCallError(
                'Google stream ended before finishReason.',
                statusCode: response.statusCode,
                url: response.requestOptions.uri.toString(),
                responseHeaders: responseHeaders,
              ),
            ),
          );
        }
      } catch (error) {
        if (!cancellation.isCancelled && !controller.isClosed) {
          if (!streamStarted) {
            streamStarted = true;
            controller.add(StreamPartStreamStart(warnings: requestWarnings));
          }
          controller.add(StreamPartError(error: error));
        }
      } finally {
        if (!streamStarted) {
          controller.add(StreamPartStreamStart(warnings: requestWarnings));
        }
        await controller.close();
        await cancellation.dispose();
      }
    }());

    return LanguageModelV4StreamResult(
      stream: controller.stream,
      warnings: List.unmodifiable(warnings),
      request: LanguageModelV4RequestMetadata(body: requestBody),
      response: LanguageModelV4ResponseMetadata(
        modelId: modelId,
        timestamp: responseTimestamp,
        headers: responseHeaders,
        body: lastChunk,
      ),
    );
  }
}

class _GoogleEmbeddingModel implements EmbeddingModelV2<String> {
  @override
  int? get maxEmbeddingsPerCall => null;

  @override
  bool get supportsParallelCalls => true;

  _GoogleEmbeddingModel({
    required this.modelId,
    required this.client,
    required this.apiKey,
  });

  @override
  final String modelId;
  final Dio client;
  final CredentialProvider apiKey;

  @override
  String get provider => 'google';

  @override
  String get specificationVersion => 'v2';

  @override
  Future<EmbeddingModelV2GenerateResult<String>> doEmbed(
    EmbeddingModelV2CallOptions<String> options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedApiKey = await cancellation.run(
      () async => (await apiKey())!,
    );
    final modelPath = _modelPath(modelId);
    final requestOptions = {...?options.providerOptions?[provider]};
    final warnings = <String>[
      if (modelId.contains('gemini-embedding-2') &&
          requestOptions.remove('taskType') != null)
        '$modelId does not support taskType, so it was not sent. Put the task '
            'in the text instead.',
    ];
    final embedRequest = <String, dynamic>{
      'requests': [
        for (final value in options.values)
          {
            'model': modelPath,
            'content': {
              'parts': [
                {'text': value},
              ],
            },
            ...requestOptions,
          },
      ],
    };
    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        '/$modelPath:batchEmbedContents',
        queryParameters: {'key': resolvedApiKey},
        data: embedRequest,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    }
    await cancellation.dispose();

    final data = response.data;
    if (data == null) throw _invalidResponse(response);
    try {
      final rawEmbeddings = data['embeddings'];
      if (rawEmbeddings is! List ||
          rawEmbeddings.length != options.values.length) {
        throw const FormatException(
          'Expected one embedding row for each input.',
        );
      }
      int? dimensions;
      for (final row in rawEmbeddings) {
        if (row is! Map) throw StateError('embedding is not an object');
        final values = row['values'];
        if (values is! List ||
            values.isEmpty ||
            values.any((value) => value is! num || !value.isFinite)) {
          throw StateError('embedding values must be non-empty finite numbers');
        }
        dimensions ??= values.length;
        if (values.length != dimensions) {
          throw StateError('embedding dimensions differ between rows');
        }
      }
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
    final embeddings = (data['embeddings'] as List?) ?? const [];

    final out = <EmbeddingModelV2Embedding<String>>[];
    for (var i = 0; i < embeddings.length; i++) {
      final row = (embeddings[i] as Map).cast<String, dynamic>();
      final values = ((row['values'] as List?) ?? const [])
          .map((e) => (e as num).toDouble())
          .toList();
      out.add(
        EmbeddingModelV2Embedding<String>(
          value: options.values[i],
          embedding: values,
        ),
      );
    }

    return EmbeddingModelV2GenerateResult<String>(
      embeddings: out,
      warnings: warnings,
    );
  }
}

class _GoogleSpeechModel implements SpeechModelV1 {
  _GoogleSpeechModel({
    required this.modelId,
    required this.client,
    required this.apiKey,
  });

  @override
  final String modelId;
  final Dio client;
  final CredentialProvider apiKey;

  @override
  String get provider => 'google';

  @override
  String get specificationVersion => 'v1';

  @override
  Future<SpeechModelV1GenerateResult> doGenerate(
    SpeechModelV1CallOptions options,
  ) async {
    if (options.speed != null && options.speed != 1) {
      throw UnsupportedError(
        'Google speech models have no speed setting. Set a style such as '
        '"speaking slowly" in the google provider options instead.',
      );
    }
    final format = options.format?.toLowerCase();
    final audioFormat = switch (format) {
      // The API default is WAV on Gemini 3.8 and raw PCM on older models, which
      // reject an explicit WAV format. Raw PCM gets its WAV header below.
      null || 'wav' => null,
      'mp3' => 'AUDIO_MP3',
      'pcm' => 'AUDIO_L16',
      'mulaw' => 'AUDIO_MULAW',
      'alaw' => 'AUDIO_ALAW',
      _ => throw UnsupportedError(
        'Google speech models do not support the "${options.format}" format. '
        'Use wav, mp3, pcm, mulaw or alaw.',
      ),
    };
    final providerOptions = {...?options.providerOptions?[provider]};
    final style = providerOptions.remove('style');
    final generationConfig = providerOptions.remove('generationConfig');

    final cancellation = DioCancellationScope(options.abortSignal);
    final resolvedApiKey = await cancellation.run(
      () async => (await apiKey())!,
    );
    final Response<Map<String, dynamic>> response;
    try {
      response = await client.post<Map<String, dynamic>>(
        '/${_modelPath(modelId)}:generateContent',
        data: {
          'contents': [
            {
              'role': 'user',
              'parts': [
                {
                  'text': options.text,
                  if (style != null) 'speechMetadata': {'style': style},
                },
              ],
            },
          ],
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'voiceConfig': {'voice': options.voice ?? 'Kore'},
            },
            if (audioFormat != null)
              'responseFormat': {
                'audio': {'mimeType': audioFormat},
              },
            if (generationConfig is Map) ...generationConfig,
          },
          ...providerOptions,
        },
        options: Options(
          headers: {...?options.headers, 'x-goog-api-key': resolvedApiKey},
        ),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      await cancellation.dispose();
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    }
    await cancellation.dispose();

    final data = response.data;
    if (data == null) throw _invalidResponse(response);
    final chunks = <Uint8List>[];
    var mimeType = '';
    String? reason;
    try {
      reason = _googlePromptBlockReason(data);
      final candidate = (data['candidates'] as List?)?.firstOrNull as Map?;
      reason ??= candidate?['finishReason'] as String?;
      final parts = (candidate?['content'] as Map?)?['parts'] as List?;
      for (final part in parts ?? const []) {
        final audio = (part as Map)['inlineData'] as Map?;
        if (audio == null) continue;
        mimeType = audio['mimeType'] as String;
        chunks.add(base64Decode(audio['data'] as String));
      }
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
    if (chunks.every((chunk) => chunk.isEmpty)) {
      throw AiApiCallError(
        'Google returned no audio${reason == null ? '' : ' ($reason)'}.',
        statusCode: response.statusCode,
        url: response.requestOptions.uri.toString(),
      );
    }

    final type = mimeType.split(';').first.trim().toLowerCase();
    if (type != 'audio/l16') {
      // Files with a header cannot be joined by appending their bytes.
      if (chunks.length > 1) throw _invalidResponse(response);
      return SpeechModelV1GenerateResult(
        audio: chunks.single,
        mediaType: switch (type) {
          'audio/mp3' => 'audio/mpeg',
          'audio/wav' => type,
          _ => mimeType,
        },
      );
    }
    final pcm = Uint8List.fromList([for (final chunk in chunks) ...chunk]);
    if (format == 'pcm') {
      return SpeechModelV1GenerateResult(audio: pcm, mediaType: mimeType);
    }
    int parameter(String name, int fallback) => int.parse(
      RegExp('$name=(\\d+)').firstMatch(mimeType)?[1] ?? '$fallback',
    );
    return SpeechModelV1GenerateResult(
      audio: _wavFromPcm16(
        pcm,
        sampleRate: parameter('rate', 24000),
        channels: parameter('channels', 1),
      ),
      mediaType: 'audio/wav',
    );
  }
}

/// Puts a WAV header before 16-bit little-endian [pcm].
Uint8List _wavFromPcm16(
  Uint8List pcm, {
  required int sampleRate,
  required int channels,
}) {
  const headerSize = 44;
  final wav = Uint8List(headerSize + pcm.length)..setAll(headerSize, pcm);
  void text(int offset, String value) => wav.setAll(offset, value.codeUnits);
  text(0, 'RIFF');
  text(8, 'WAVEfmt ');
  text(36, 'data');
  ByteData.sublistView(wav)
    ..setUint32(4, headerSize - 8 + pcm.length, Endian.little)
    ..setUint32(16, 16, Endian.little) // Size of the format block.
    ..setUint16(20, 1, Endian.little) // Uncompressed PCM.
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, pcm.length, Endian.little);
  return wav;
}

Dio _googleDio({String? baseUrl}) => createProviderDio(
  baseUrl: baseUrl ?? 'https://generativelanguage.googleapis.com/v1beta',
  headers: {'content-type': 'application/json'},
);

AiApiCallError _invalidResponse<T>(Response<T> response, [Object? cause]) =>
    AiApiCallError(
      'Google returned an invalid 2xx response body.',
      statusCode: response.statusCode,
      url: response.requestOptions.uri.toString(),
      cause: cause,
    );

String _modelPath(String modelId) {
  if (modelId.startsWith('models/')) return modelId;
  return 'models/$modelId';
}

Map<String, dynamic>? _googleProviderOptions(ProviderOptions? options) {
  final providerOptions = options?["google"];
  if (providerOptions == null) return null;
  final cleaned = Map<String, dynamic>.from(providerOptions)
    ..remove('thinkingConfig');
  return cleaned.isEmpty ? null : cleaned;
}

List<Map<String, dynamic>> _buildGoogleTools(List<LanguageModelV4Tool> tools) {
  final entries = <Map<String, dynamic>>[];
  final declarations = <Map<String, dynamic>>[];

  void flushDeclarations() {
    if (declarations.isNotEmpty) {
      entries.add({'functionDeclarations': List.of(declarations)});
      declarations.clear();
    }
  }

  for (final tool in tools) {
    switch (tool) {
      case LanguageModelV4FunctionTool():
        declarations.add({
          'name': tool.name,
          if (tool.description != null) 'description': tool.description,
          _isGoogleSchema(tool.inputSchema)
                  ? 'parameters'
                  : 'parametersJsonSchema':
              tool.inputSchema,
        });
      case LanguageModelV4ProviderDefinedTool():
        flushDeclarations();
        entries.add({_googleToolKey(tool.id): tool.args});
    }
  }
  flushDeclarations();
  return entries;
}

const _googleSchemaKeys = {
  'type', 'format', 'title', 'description', 'nullable', 'enum', 'items', //
  'minItems', 'maxItems', 'properties', 'required', 'minProperties',
  'maxProperties', 'minimum', 'maximum', 'minLength', 'maxLength',
  'pattern', 'example', 'anyOf', 'propertyOrdering', 'default',
};

/// Whether [schema] fits the API's own `Schema` type, a small OpenAPI subset.
/// The `parameters` field rejects anything else, such as
/// `additionalProperties`, `$ref`, `const` or a list of types.
bool _isGoogleSchema(Object? schema) {
  if (schema is! Map || !schema.keys.every(_googleSchemaKeys.contains)) {
    return false;
  }
  final values = schema['enum'];
  final properties = schema['properties'];
  final anyOf = schema['anyOf'];
  final items = schema['items'];
  return schema['type'] is String? &&
      (values == null || values is List && values.every((v) => v is String)) &&
      (properties == null ||
          properties is Map && properties.values.every(_isGoogleSchema)) &&
      (anyOf == null || anyOf is List && anyOf.every(_isGoogleSchema)) &&
      (items == null || _isGoogleSchema(items));
}

/// Marks tool calls of the current turn that carry no thought signature.
///
/// Gemini 3 and later reject such a call with HTTP 400, for example when the
/// history comes from another provider. Google documents this placeholder for
/// that case: https://aistudio.google.com/docs/thought-signatures#faqs.
void _signUnsignedToolCalls(
  List<Map<String, dynamic>> contents,
  List<LanguageModelV4Warning> warnings,
) {
  bool isCall(Map<String, dynamic> part) => part.containsKey('functionCall');
  // The current turn starts after the last user message that has more than
  // function responses.
  final turnStart = contents.lastIndexWhere(
    (content) =>
        content['role'] == 'user' &&
        (content['parts'] as List<Map<String, dynamic>>).any(
          (part) => !part.containsKey('functionResponse'),
        ),
  );
  var changed = false;
  for (final content in contents.skip(turnStart + 1)) {
    final calls = (content['parts'] as List<Map<String, dynamic>>).where(
      isCall,
    );
    if (calls.isEmpty ||
        calls.any((call) => call.containsKey('thoughtSignature'))) {
      continue;
    }
    calls.first['thoughtSignature'] = 'skip_thought_signature_validator';
    changed = true;
  }
  if (!changed) return;
  warnings.add(
    const LanguageModelV4CompatibilityWarning(
      feature: 'toolCalls',
      details:
          'A tool call in the prompt has no thought signature, so signature '
          'validation was skipped for it. Answers can be worse. Keep the '
          'providerOptions of tool calls when you store a conversation.',
    ),
  );
}

String _googleToolKey(String id) {
  final raw = id.split('.').last;
  return raw.replaceAllMapped(
    RegExp(r'_([a-z])'),
    (match) => match.group(1)!.toUpperCase(),
  );
}

List<Map<String, dynamic>> _toGoogleContents(
  List<LanguageModelV4Message> messages,
) {
  return messages.map((message) {
    final role = switch (message.role) {
      LanguageModelV4Role.system => 'user',
      LanguageModelV4Role.user => 'user',
      LanguageModelV4Role.assistant => 'model',
      LanguageModelV4Role.tool => 'user',
    };

    final parts = <Map<String, dynamic>>[];
    for (final part in message.content) {
      if (part is LanguageModelV4TextPart) {
        final thought = part.providerOptions?['google'];
        parts.add({
          'text': part.text,
          if (thought is Map && thought['thoughtSignature'] != null)
            'thoughtSignature': thought['thoughtSignature'],
        });
      } else if (part is LanguageModelV4ImagePart) {
        final imagePart = _toGoogleInlinePart(part.image, part.mediaType);
        if (imagePart != null) {
          parts.add(imagePart);
        }
      } else if (part is LanguageModelV4FilePart) {
        final filePart = _toGoogleInlinePart(part.data, part.mediaType);
        if (filePart != null) {
          final thought = part.providerOptions?['google'];
          parts.add({
            ...filePart,
            if (thought is Map && thought['thoughtSignature'] != null)
              'thoughtSignature': thought['thoughtSignature'],
          });
        }
      } else if (part is LanguageModelV4ReasoningFilePart ||
          part is LanguageModelV4DocumentSourcePart) {
        throw UnsupportedError(
          'Google cannot serialize ${part.runtimeType} in a prompt.',
        );
      } else if (part is LanguageModelV4ToolCallPart) {
        final thought = part.providerOptions?['google'];
        parts.add({
          'functionCall': {
            if (part.toolCallId.isNotEmpty) 'id': part.toolCallId,
            'name': part.toolName,
            'args': part.input,
          },
          if (thought is Map && thought['thoughtSignature'] != null)
            'thoughtSignature': thought['thoughtSignature'],
        });
      } else if (part is LanguageModelV4ReasoningPart) {
        final thought = part.providerOptions?['google'];
        parts.add({
          'text': part.text,
          'thought': true,
          if (thought is Map && thought['thoughtSignature'] != null)
            'thoughtSignature': thought['thoughtSignature'],
        });
      } else if (part is LanguageModelV4ToolResultPart) {
        parts.add({
          'functionResponse': {
            if (part.toolCallId.isNotEmpty) 'id': part.toolCallId,
            'name': part.toolName,
            'response': {
              'isError': part.isError,
              'output': _toGoogleToolResultOutput(part.output),
            },
          },
        });
      }
    }

    if (parts.isEmpty) {
      final fallbackText = message.content
          .whereType<LanguageModelV4TextPart>()
          .map((e) => e.text)
          .join('\n');
      parts.add({'text': fallbackText});
    }

    return {'role': role, 'parts': parts};
  }).toList();
}

LanguageModelV4FinishReason _mapGoogleFinishReason(String? reason) {
  return switch (reason) {
    'STOP' => LanguageModelV4FinishReason.stop,
    'MAX_TOKENS' => LanguageModelV4FinishReason.length,
    'SAFETY' || 'RECITATION' => LanguageModelV4FinishReason.contentFilter,
    'OTHER' => LanguageModelV4FinishReason.other,
    null => LanguageModelV4FinishReason.unknown,
    _ => LanguageModelV4FinishReason.other,
  };
}

String? _googlePromptBlockReason(Map<String, dynamic> data) {
  final feedback = (data['promptFeedback'] as Map?)?.cast<String, dynamic>();
  final reason = feedback?['blockReason']?.toString();
  if (reason == null ||
      reason.isEmpty ||
      reason == 'BLOCK_REASON_UNSPECIFIED') {
    return null;
  }
  return reason;
}

LanguageModelV4FinishReason _mapGooglePromptBlockReason(String? reason) {
  return switch (reason) {
    'SAFETY' ||
    'BLOCKLIST' ||
    'PROHIBITED_CONTENT' ||
    'IMAGE_SAFETY' ||
    'RECITATION' => LanguageModelV4FinishReason.contentFilter,
    'OTHER' => LanguageModelV4FinishReason.other,
    _ => LanguageModelV4FinishReason.unknown,
  };
}

Map<String, dynamic>? _safeParseMap(String input) {
  try {
    final decoded = jsonDecode(input);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

_GoogleFunctionCall _parseGoogleFunctionCall(
  Map<String, dynamic> functionCall,
) {
  final rawArgs = functionCall['args'];
  final input = rawArgs is Map
      ? rawArgs.cast<String, dynamic>()
      : (rawArgs ?? const {});
  return _GoogleFunctionCall(
    id: functionCall['id']?.toString(),
    toolName: functionCall['name']?.toString() ?? 'unknown_tool',
    input: input,
    argsText: _googleFunctionArgsText(rawArgs, input),
  );
}

String _googleFunctionArgsText(Object? rawArgs, Object input) =>
    switch (rawArgs) {
      String value => value,
      null => jsonEncode(input),
      _ => jsonEncode(rawArgs),
    };

String _googleFunctionArgsDelta({
  required String previous,
  required String current,
}) {
  if (current.isEmpty || current == previous) return '';
  if (current.startsWith(previous)) {
    return current.substring(previous.length);
  }
  return current;
}

void _emitGoogleToolCall(
  StreamController<LanguageModelV4StreamPart> controller,
  _GoogleStreamFunctionCallState state,
) {
  controller.add(StreamPartToolInputEnd(id: state.toolCallId));
  controller.add(
    StreamPartToolCall(
      toolCall: LanguageModelV4ToolCallPart(
        toolCallId: state.toolCallId,
        toolName: state.toolName,
        input: state.input,
        providerOptions: state.providerOptions,
      ),
    ),
  );
}

/// Gemini's `promptTokenCount` already includes cached tokens, so `total`
/// remains the reported prompt total and the uncached remainder is surfaced via
/// `noCache`.
LanguageModelV4Usage _googleUsageFrom(Map<String, dynamic> usage) {
  final inputTokens = intOrNull(usage['promptTokenCount']);
  final cacheRead = intOrNull(usage['cachedContentTokenCount']);
  final candidates = intOrNull(usage['candidatesTokenCount']);
  final thoughts = intOrNull(usage['thoughtsTokenCount']);
  return LanguageModelV4Usage(
    inputTokens: LanguageModelV4InputTokenUsage(
      total: inputTokens,
      noCache: cacheRead == null || inputTokens == null
          ? null
          : inputTokens - cacheRead,
      cacheRead: cacheRead,
    ),
    outputTokens: LanguageModelV4OutputTokenUsage(
      total: candidates == null && thoughts == null
          ? null
          : (candidates ?? 0) + (thoughts ?? 0),
      text: candidates,
      reasoning: thoughts,
    ),
    raw: usage,
  );
}

class _GoogleFunctionCall {
  const _GoogleFunctionCall({
    this.id,
    required this.toolName,
    required this.input,
    required this.argsText,
  });

  final String? id;
  final String toolName;
  final Object input;
  final String argsText;
}

class _GoogleStreamFunctionCallState {
  _GoogleStreamFunctionCallState({
    required this.toolCallId,
    required this.toolName,
    required this.input,
    this.providerOptions,
  });

  final String toolCallId;
  final String toolName;
  Object input;
  Map<String, dynamic>? providerOptions;
  String argsText = '';
}

class _GoogleStreamReasoningState {
  _GoogleStreamReasoningState(this.id);

  final String id;
  Object? thoughtSignature;

  ProviderMetadata get providerMetadata => {
    'google': {
      'thought': true,
      if (thoughtSignature != null) 'thoughtSignature': thoughtSignature,
    },
  };
}

Map<String, dynamic>? _toGoogleInlinePart(
  LanguageModelV4DataContent data,
  String? mediaType,
) {
  if (data is DataContentUrl) {
    return {
      'fileData': {
        'mimeType': mediaType ?? 'application/octet-stream',
        'fileUri': data.url.toString(),
      },
    };
  }

  final b64 = dataContentToBase64(data);
  if (b64 == null) return null;
  return {
    'inlineData': {
      'mimeType': mediaType ?? 'application/octet-stream',
      'data': b64,
    },
  };
}

Object _toGoogleToolResultOutput(LanguageModelV4ToolResultOutput output) {
  return switch (output) {
    ToolResultOutputText(:final text) => {'type': 'text', 'text': text},
    ToolResultOutputErrorText(:final text) => {
      'type': 'error-text',
      'text': text,
    },
    ToolResultOutputJson(:final value) => {'type': 'json', 'value': value},
    ToolResultOutputErrorJson(:final value) => {
      'type': 'error-json',
      'value': value,
    },
    ToolResultOutputExecutionDenied(:final reason, :final approvalId) => {
      'type': 'execution-denied',
      'reason': reason,
      'approvalId': ?approvalId,
    },
    ToolResultOutputContent(:final parts) => {
      'type': 'content',
      'parts': parts.map(_toGoogleToolResultPart).toList(),
    },
  };
}

Map<String, dynamic> _toGoogleToolResultPart(LanguageModelV4ContentPart part) {
  if (part is LanguageModelV4TextPart) {
    return {'type': 'text', 'text': part.text};
  }
  if (part is LanguageModelV4ImagePart) {
    final inline = _toGoogleInlinePart(part.image, part.mediaType);
    if (inline == null) {
      throw UnsupportedError(
        'Google cannot serialize this tool image content.',
      );
    }
    return {'type': 'image', ...inline};
  }
  if (part is LanguageModelV4FilePart) {
    final inline = _toGoogleInlinePart(part.data, part.mediaType);
    if (inline == null) {
      throw UnsupportedError('Google cannot serialize this tool file content.');
    }
    return {
      'type': 'file',
      'mediaType': part.mediaType,
      if (part.filename != null) 'filename': part.filename,
      ...inline,
    };
  }
  throw UnsupportedError(
    'Google cannot serialize ${part.runtimeType} tool result content.',
  );
}

List<LanguageModelV4Warning> _readGoogleWarnings(Map<String, dynamic> payload) {
  final warnings = <LanguageModelV4Warning>[];
  final promptFeedback = payload['promptFeedback'];
  if (promptFeedback != null) {
    warnings.add(
      LanguageModelV4OtherWarning(
        message: 'promptFeedback: ${jsonEncode(promptFeedback)}',
      ),
    );
  }
  final list = payload['warnings'];
  if (list is List) {
    for (final item in list) {
      final warning = _parseGoogleWarning(item);
      if (warning != null) warnings.add(warning);
    }
  }
  return warnings;
}

LanguageModelV4Warning? _parseGoogleWarning(Object? item) {
  if (item == null) return null;
  if (item is String) {
    return item.isEmpty ? null : LanguageModelV4OtherWarning(message: item);
  }
  if (item is Map) {
    final map = item.cast<Object?, Object?>();
    final type = map['type']?.toString();
    final feature = map['feature']?.toString();
    final details = map['details']?.toString();
    return switch (type) {
      'unsupported' when feature != null => LanguageModelV4UnsupportedWarning(
        feature: feature,
        details: details,
      ),
      'compatibility' when feature != null =>
        LanguageModelV4CompatibilityWarning(feature: feature, details: details),
      'deprecated' when feature != null => LanguageModelV4DeprecatedWarning(
        setting: feature,
        message: details ?? 'This setting is deprecated.',
      ),
      'other' => LanguageModelV4OtherWarning(
        message: map['message']?.toString() ?? jsonEncode(item),
      ),
      _ => LanguageModelV4OtherWarning(message: jsonEncode(item)),
    };
  }
  final text = item.toString();
  return text.isEmpty ? null : LanguageModelV4OtherWarning(message: text);
}

Map<String, dynamic> _googleToolChoicePayload(
  LanguageModelV4ToolChoice? choice,
) {
  if (choice == null) {
    return const {};
  }
  return {
    'toolConfig': {
      'functionCallingConfig': switch (choice) {
        ToolChoiceAuto() => {'mode': 'AUTO'},
        ToolChoiceNone() => {'mode': 'NONE'},
        ToolChoiceRequired() => {'mode': 'ANY'},
        ToolChoiceSpecific(:final toolName) => {
          'mode': 'ANY',
          'allowedFunctionNames': [toolName],
        },
      },
    },
  };
}

/// Maps a [DioException] from a non-2xx response to a typed [AiApiCallError]
/// carrying the provider's message/status/code. Drains a streamed error body
/// (`ResponseType.stream`) when present so the message is recoverable.
ProviderMetadata? _googleThoughtOptions(Map<String, dynamic> functionCall) {
  final signature = functionCall['thoughtSignature'];
  if (signature == null) return null;
  return {
    'google': {'thoughtSignature': signature},
  };
}
