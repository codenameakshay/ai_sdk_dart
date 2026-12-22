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
      _signUnsignedToolCalls(options.prompt.messages, contents, warnings);
    }
    final providerOptions = _googleProviderOptions(options.providerOptions);
    final rawGenerationConfig = providerOptions?.remove('generationConfig');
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
          if (rawGenerationConfig is Map)
            ...rawGenerationConfig.cast<String, dynamic>(),
        },
        if (options.tools.isNotEmpty) 'tools': _buildGoogleTools(options.tools),
        ..._googleToolChoicePayload(options.toolChoice),
        ...?providerOptions,
      },
      warnings: warnings,
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    final cancellation = DioCancellationScope(options.abortSignal);
    final Map<String, dynamic> requestBody;
    final List<LanguageModelV4Warning> requestWarnings;
    final Response<Map<String, dynamic>> response;
    try {
      final resolvedApiKey = await cancellation.run(
        () async => (await apiKey())!,
      );
      final modelPath = _modelPath(modelId);
      final built = await cancellation.run(() => _buildRequest(options));
      requestBody = built.body;
      requestWarnings = built.warnings;
      response = await client.post<Map<String, dynamic>>(
        '/$modelPath:generateContent',
        queryParameters: {'key': resolvedApiKey},
        data: requestBody,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    } finally {
      await cancellation.dispose();
    }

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
        if (partMap['thought'] == true) {
          final text = partMap['text'] is String
              ? partMap['text'] as String
              : '';
          final signature = _nonEmptySignature(partMap['thoughtSignature']);
          if (text.isNotEmpty || signature != null) {
            content.add(
              LanguageModelV4ReasoningPart(
                text: text,
                providerOptions: {
                  provider: {'thought': true, 'thoughtSignature': ?signature},
                },
              ),
            );
          }
        } else if (partMap['text'] is String) {
          final text = partMap['text'] as String;
          final thoughtOptions = _googleThoughtOptions(partMap);
          if (text.isNotEmpty || thoughtOptions != null) {
            content.add(
              LanguageModelV4TextPart(
                text: text,
                providerOptions: thoughtOptions,
              ),
            );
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
                  providerOptions: _googleThoughtOptions(partMap),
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
    var textCount = 0;
    String? activeTextId;
    ProviderMetadata? textProviderOptions;
    var reasoningCount = 0;
    _GoogleStreamReasoningState? activeReasoning;
    _GoogleStreamFunctionCallState? activeToolCall;
    var sourceCount = 0;
    var chunkIndex = 0;
    var streamStarted = false;
    var sawTerminalEvent = false;

    void endText() {
      final id = activeTextId;
      if (id == null) return;
      final metadata = textProviderOptions;
      activeTextId = null;
      textProviderOptions = null;
      controller.add(StreamPartTextEnd(id: id, providerMetadata: metadata));
    }

    void endReasoning() {
      final state = activeReasoning;
      if (state == null) return;
      activeReasoning = null;
      controller.add(
        StreamPartReasoningEnd(
          id: state.id,
          providerMetadata: state.providerMetadata,
        ),
      );
    }

    void endToolCall() {
      final state = activeToolCall;
      if (state == null) return;
      activeToolCall = null;
      _emitGoogleToolCall(controller, state);
    }

    void endOpenParts() {
      endReasoning();
      endText();
      endToolCall();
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
          chunkIndex++;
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
          try {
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
                endOpenParts();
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
                break;
              }
              continue;
            }
            final first = (candidates.first as Map).cast<String, dynamic>();
            final content =
                (first['content'] as Map?)?.cast<String, dynamic>() ??
                <String, dynamic>{};
            final parts = (content['parts'] as List?) ?? const [];
            for (final part in parts) {
              final map = (part as Map).cast<String, dynamic>();
              if (map['thought'] == true) {
                final text = map['text'] is String
                    ? map['text'] as String
                    : null;
                final thoughtSignature = _nonEmptySignature(
                  map['thoughtSignature'],
                );
                if ((text != null && text.isNotEmpty) ||
                    thoughtSignature != null) {
                  endText();
                  endToolCall();
                  if (activeReasoning != null &&
                      activeReasoning!.thoughtSignature != null &&
                      text != null &&
                      text.isNotEmpty) {
                    endReasoning();
                  }
                  if (activeReasoning == null) {
                    final id = 'reasoning-${reasoningCount++}';
                    activeReasoning = _GoogleStreamReasoningState(id);
                    controller.add(
                      StreamPartReasoningStart(
                        id: id,
                        providerMetadata: {
                          provider: {'thought': true},
                        },
                      ),
                    );
                  }
                  if (thoughtSignature != null) {
                    activeReasoning!.thoughtSignature = thoughtSignature;
                  }
                  if (text != null && text.isNotEmpty) {
                    controller.add(
                      StreamPartReasoningDelta(
                        id: activeReasoning!.id,
                        delta: text,
                      ),
                    );
                  }
                }
              } else if (map['text'] is String) {
                final text = map['text'] as String;
                final thoughtOptions = _googleThoughtOptions(map);
                if (text.isNotEmpty) {
                  endReasoning();
                  endToolCall();
                  if (activeTextId != null && textProviderOptions != null) {
                    endText();
                  }
                  if (activeTextId == null) {
                    activeTextId = 'text-${textCount++}';
                    controller.add(StreamPartTextStart(id: activeTextId!));
                  }
                  if (thoughtOptions != null) {
                    textProviderOptions = thoughtOptions;
                  }
                  controller.add(
                    StreamPartTextDelta(id: activeTextId!, delta: text),
                  );
                } else if (thoughtOptions != null) {
                  if (activeTextId != null) {
                    textProviderOptions = thoughtOptions;
                  } else {
                    endReasoning();
                    endToolCall();
                    final id = 'text-${textCount++}';
                    controller.add(StreamPartTextStart(id: id));
                    controller.add(
                      StreamPartTextEnd(
                        id: id,
                        providerMetadata: thoughtOptions,
                      ),
                    );
                  }
                }
              }

              final functionCall = (map['functionCall'] as Map?)
                  ?.cast<String, dynamic>();
              if (functionCall != null) {
                endReasoning();
                endText();
                final toolCall = _parseGoogleFunctionCall(functionCall);
                final current = activeToolCall;
                final sameCall =
                    current != null &&
                    current.toolName == toolCall.toolName &&
                    (toolCall.id != null
                        ? current.hasExplicitId &&
                              current.toolCallId == toolCall.id
                        : !current.hasExplicitId &&
                              current.chunkIndex != chunkIndex &&
                              toolCall.argsText.startsWith(current.argsText));
                if (!sameCall) {
                  endToolCall();
                  final next = _GoogleStreamFunctionCallState(
                    toolCallId: toolCall.id ?? prefixedId('tool'),
                    hasExplicitId: toolCall.id != null,
                    toolName: toolCall.toolName,
                    input: toolCall.input,
                    chunkIndex: chunkIndex,
                    providerOptions: _googleThoughtOptions(map),
                  );
                  activeToolCall = next;
                  controller.add(
                    StreamPartToolInputStart(
                      id: next.toolCallId,
                      toolName: next.toolName,
                    ),
                  );
                }
                final state = activeToolCall!;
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
                  ..argsText = toolCall.argsText
                  ..chunkIndex = chunkIndex;
                if (argsDelta.isNotEmpty) {
                  controller.add(
                    StreamPartToolInputDelta(
                      id: state.toolCallId,
                      delta: argsDelta,
                    ),
                  );
                }
              }

              final fileData = (map['fileData'] as Map?)
                  ?.cast<String, dynamic>();
              if (fileData != null) {
                final uri = fileData['fileUri']?.toString();
                final mime =
                    fileData['mimeType']?.toString() ??
                    'application/octet-stream';
                if (uri != null && uri.isNotEmpty) {
                  final parsed = Uri.tryParse(uri);
                  if (parsed != null) {
                    endOpenParts();
                    controller.add(
                      StreamPartFile(
                        file: LanguageModelV4FilePart(
                          data: DataContentUrl(parsed),
                          mediaType: mime,
                          providerOptions: _googleThoughtOptions(map),
                        ),
                      ),
                    );
                  }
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
                  endOpenParts();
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
            for (final rawChunk in chunks) {
              final chunk = (rawChunk as Map).cast<String, dynamic>();
              final web = (chunk['web'] as Map?)?.cast<String, dynamic>();
              if (web == null) continue;
              final url = web['uri']?.toString();
              if (url == null || url.isEmpty) continue;
              endReasoning();
              endToolCall();
              controller.add(
                StreamPartSource(
                  source: LanguageModelV4SourcePart(
                    id: 'google_source_${sourceCount++}',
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
              endOpenParts();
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
              break;
            }
          } on Object catch (error) {
            throw _invalidResponse(response, error);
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
    final warnings = <String>[];
    final Response<Map<String, dynamic>> response;
    try {
      final resolvedApiKey = await cancellation.run(
        () async => (await apiKey())!,
      );
      final modelPath = _modelPath(modelId);
      final requestOptions = {...?options.providerOptions?[provider]};
      if (RegExp(
            r'^gemini-embedding-2(?:-|$)',
          ).hasMatch(bareGoogleModelId(modelId)) &&
          requestOptions.remove('taskType') != null) {
        warnings.add(
          '$modelId does not support taskType, so it was not sent. Put the '
          'task in the text instead.',
        );
      }
      final embedRequest = <String, dynamic>{
        'requests': [
          for (final value in options.values)
            {
              ...requestOptions,
              'model': modelPath,
              'content': {
                'parts': [
                  {'text': value},
                ],
              },
            },
        ],
      };
      response = await client.post<Map<String, dynamic>>(
        '/$modelPath:batchEmbedContents',
        queryParameters: {'key': resolvedApiKey},
        data: embedRequest,
        options: Options(headers: options.headers),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    } finally {
      await cancellation.dispose();
    }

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
    final Response<Map<String, dynamic>> response;
    try {
      final resolvedApiKey = await cancellation.run(
        () async => (await apiKey())!,
      );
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
            if (generationConfig is Map)
              ...generationConfig.cast<String, dynamic>(),
          },
          ...providerOptions,
        },
        options: Options(
          headers: {
            if (options.headers != null)
              for (final entry in options.headers!.entries)
                if (entry.key.toLowerCase() != 'x-goog-api-key')
                  entry.key: entry.value,
            'x-goog-api-key': resolvedApiKey,
          },
        ),
        cancelToken: cancellation.token,
      );
    } on DioException catch (e) {
      throw withMissingModelHint(
        await apiErrorFromDioException(e, provider: provider),
        modelId,
      );
    } finally {
      await cancellation.dispose();
    }

    final data = response.data;
    if (data == null) throw _invalidResponse(response);
    final chunks = <Uint8List>[];
    var mimeType = '';
    var normalizedMime = '';
    String? reason;
    try {
      reason = _googlePromptBlockReason(data);
      final candidate = (data['candidates'] as List?)?.firstOrNull as Map?;
      reason ??= candidate?['finishReason'] as String?;
      if (reason != null && reason.isEmpty) reason = null;
      final parts = (candidate?['content'] as Map?)?['parts'] as List?;
      for (final part in parts ?? const []) {
        final audio = (part as Map)['inlineData'] as Map?;
        if (audio == null) continue;
        final partMime = audio['mimeType'] as String;
        final partType = partMime.split(';').first.trim().toLowerCase();
        if (!partType.startsWith('audio/')) {
          throw FormatException('Invalid audio MIME type: $partMime');
        }
        final bytes = base64Decode(audio['data'] as String);
        if (bytes.isEmpty) continue;
        final key = partMime
            .split(';')
            .map((segment) => segment.trim().toLowerCase())
            .join(';');
        if (mimeType.isEmpty) {
          mimeType = partMime;
          normalizedMime = key;
        } else if (key != normalizedMime) {
          throw const FormatException('Mismatched audio MIME types.');
        }
        chunks.add(bytes);
      }
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
    if (chunks.isEmpty) {
      throw AiApiCallError(
        'Google returned no audio${reason == null ? '' : ' ($reason)'}.',
        statusCode: response.statusCode,
        url: response.requestOptions.uri.toString(),
      );
    }

    final type = mimeType.split(';').first.trim().toLowerCase();
    if (type != 'audio/l16') {
      // Files with a header cannot be joined by appending their bytes.
      if (chunks.length > 1 && type != 'audio/mulaw' && type != 'audio/alaw') {
        throw _invalidResponse(response);
      }
      return SpeechModelV1GenerateResult(
        audio: _concatBytes(chunks),
        mediaType: switch (type) {
          'audio/mp3' || 'audio/mpeg' => 'audio/mpeg',
          'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'audio/wav',
          _ => mimeType,
        },
      );
    }
    final pcm = _concatBytes(chunks);
    if (format != null && format != 'wav') {
      return SpeechModelV1GenerateResult(audio: pcm, mediaType: mimeType);
    }
    try {
      int parameter(String name, int fallback) {
        for (final segment in mimeType.split(';').skip(1)) {
          final eq = segment.indexOf('=');
          if (eq <= 0 ||
              segment.substring(0, eq).trim().toLowerCase() != name) {
            continue;
          }
          var value = segment.substring(eq + 1).trim();
          if (value.length >= 2 &&
              value.startsWith('"') &&
              value.endsWith('"')) {
            value = value.substring(1, value.length - 1);
          }
          return int.parse(value);
        }
        return fallback;
      }

      final sampleRate = parameter('rate', 24000);
      final channels = parameter('channels', 1);
      if (sampleRate < 1 ||
          channels < 1 ||
          channels > 0xFFFF ~/ 2 ||
          sampleRate > 0xFFFFFFFF ~/ (channels * 2) ||
          pcm.length > 0xFFFFFFFF - 36 ||
          pcm.length % (channels * 2) != 0) {
        throw FormatException('Invalid PCM audio format: $mimeType');
      }
      return SpeechModelV1GenerateResult(
        audio: _wavFromPcm16(pcm, sampleRate: sampleRate, channels: channels),
        mediaType: 'audio/wav',
      );
    } on Object catch (error) {
      throw _invalidResponse(response, error);
    }
  }
}

Uint8List _concatBytes(List<Uint8List> chunks) {
  if (chunks.length == 1) return chunks.single;
  var total = 0;
  for (final chunk in chunks) {
    total += chunk.length;
  }
  final out = Uint8List(total);
  var offset = 0;
  for (final chunk in chunks) {
    out.setRange(offset, offset + chunk.length, chunk);
    offset += chunk.length;
  }
  return out;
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

const _googleSchemaTypes = {
  'string',
  'number',
  'integer',
  'boolean',
  'array',
  'object',
};

/// Whether [schema] fits the API's own `Schema` type, a small OpenAPI subset.
/// The `parameters` field rejects anything else, such as
/// `additionalProperties`, `$ref`, `const` or a list of types.
bool _isGoogleSchema(Object? schema, {bool root = true}) {
  if (schema is! Map || !schema.keys.every(_googleSchemaKeys.contains)) {
    return false;
  }
  final rawType = schema['type'];
  if (rawType != null && rawType is! String) return false;
  final type = (rawType as String?)?.toLowerCase();
  if (type != null && !_googleSchemaTypes.contains(type)) return false;
  final values = schema['enum'];
  final properties = schema['properties'];
  final anyOf = schema['anyOf'];
  final items = schema['items'];
  if (type == null && (anyOf is! List || anyOf.isEmpty)) return false;
  if (values != null &&
      (type != 'string' ||
          values is! List ||
          !values.every((v) => v is String))) {
    return false;
  }
  if (type == 'array' && items == null) return false;
  if (type == 'object' && !root && (properties is! Map || properties.isEmpty)) {
    return false;
  }
  return (properties == null ||
          properties is Map &&
              properties.values.every(
                (value) => _isGoogleSchema(value, root: false),
              )) &&
      (anyOf == null ||
          anyOf is List &&
              anyOf.every((value) => _isGoogleSchema(value, root: false))) &&
      (items == null || _isGoogleSchema(items, root: false));
}

/// Marks tool calls of the current turn that carry no thought signature.
///
/// Gemini 3 and later reject such a call with HTTP 400, for example when the
/// history comes from another provider. Google documents this placeholder for
/// that case: https://aistudio.google.com/docs/thought-signatures#faqs.
void _signUnsignedToolCalls(
  List<LanguageModelV4Message> messages,
  List<Map<String, dynamic>> contents,
  List<LanguageModelV4Warning> warnings,
) {
  bool isCall(Map<String, dynamic> part) => part.containsKey('functionCall');
  // The current turn starts after the last user message that carries no
  // function responses.
  var turnStart = -1;
  for (var i = contents.length - 1; i >= 0; i--) {
    final parts = contents[i]['parts'] as List<Map<String, dynamic>>;
    if (messages[i].role != LanguageModelV4Role.tool &&
        contents[i]['role'] == 'user' &&
        !parts.any((part) => part.containsKey('functionResponse'))) {
      turnStart = i;
      break;
    }
  }
  var changed = false;
  for (final content in contents.skip(turnStart + 1)) {
    final calls = (content['parts'] as List<Map<String, dynamic>>).where(
      isCall,
    );
    if (calls.isEmpty || calls.first.containsKey('thoughtSignature')) {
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
        parts.add({
          'text': part.text,
          'thoughtSignature': ?_thoughtSignature(part.providerOptions),
        });
      } else if (part is LanguageModelV4ImagePart) {
        final imagePart = _toGoogleInlinePart(part.image, part.mediaType);
        if (imagePart != null) {
          parts.add({
            ...imagePart,
            'thoughtSignature': ?_thoughtSignature(part.providerOptions),
          });
        }
      } else if (part is LanguageModelV4FilePart) {
        final filePart = _toGoogleInlinePart(part.data, part.mediaType);
        if (filePart != null) {
          parts.add({
            ...filePart,
            'thoughtSignature': ?_thoughtSignature(part.providerOptions),
          });
        }
      } else if (part is LanguageModelV4ReasoningFilePart ||
          part is LanguageModelV4DocumentSourcePart) {
        throw UnsupportedError(
          'Google cannot serialize ${part.runtimeType} in a prompt.',
        );
      } else if (part is LanguageModelV4ToolCallPart) {
        parts.add({
          'functionCall': {
            if (part.toolCallId.isNotEmpty) 'id': part.toolCallId,
            'name': part.toolName,
            'args': part.input,
          },
          'thoughtSignature': ?_thoughtSignature(part.providerOptions),
        });
      } else if (part is LanguageModelV4ReasoningPart) {
        parts.add({
          'text': part.text,
          'thought': true,
          'thoughtSignature': ?_thoughtSignature(part.providerOptions),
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
    required this.hasExplicitId,
    required this.toolName,
    required this.input,
    required this.chunkIndex,
    this.providerOptions,
  });

  final String toolCallId;
  final bool hasExplicitId;
  final String toolName;
  Object input;
  int chunkIndex;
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

Object? _nonEmptySignature(Object? value) =>
    value is String && value.isEmpty ? null : value;

Object? _thoughtSignature(Map<String, dynamic>? providerOptions) {
  final thought = providerOptions?['google'];
  return thought is Map
      ? _nonEmptySignature(thought['thoughtSignature'])
      : null;
}

ProviderMetadata? _googleThoughtOptions(Map<String, dynamic> part) {
  final signature = _nonEmptySignature(part['thoughtSignature']);
  if (signature == null) return null;
  return {
    'google': {'thoughtSignature': signature},
  };
}
