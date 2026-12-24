import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../core/shared/common_helpers.dart' show stringifyToolOutput;
import '../utils/utils.dart';

/// Changes the calls to a language model. Use it with [wrapLanguageModel].
///
/// - [transformParams] changes the options, before either kind of call.
/// - [wrapGenerate] can replace the call of [generateText] or
///   [generateObject].
/// - [wrapStream] can replace the call of [streamText] or [streamObject].
///
/// Extend [LanguageModelMiddlewareBase] to write only the ones that you need.
abstract interface class LanguageModelMiddleware {
  /// Transform [LanguageModelV4CallOptions] before the call reaches the model.
  ///
  /// Return modified options (or the same instance if no change is needed).
  /// Runs before both [wrapGenerate] and [wrapStream].
  FutureOr<LanguageModelV4CallOptions> transformParams({
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  });

  /// Optionally wrap the doGenerate call.
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  });

  /// Optionally wrap the doStream call.
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  });
}

/// Wraps a [LanguageModelV4] with one or more [LanguageModelMiddleware] layers.
///
/// Mirrors the JS AI SDK v6 signature:
/// ```dart
/// final wrapped = wrapLanguageModel(
///   model: openai.responses('gpt-6-luna'),
///   middleware: extractReasoningMiddleware(),
/// );
/// // or with multiple middleware:
/// final wrapped = wrapLanguageModel(
///   model: openai.responses('gpt-6-luna'),
///   middleware: [mw1, mw2],
/// );
/// ```
///
/// When [middleware] is a single [LanguageModelMiddleware] it is treated as a
/// one-element list. When it is a `List<LanguageModelMiddleware>` middleware is
/// applied left-to-right (first entry is the outermost layer).
LanguageModelV4 wrapLanguageModel({
  required LanguageModelV4 model,
  required Object middleware,
}) {
  final List<LanguageModelMiddleware> mwList;
  if (middleware is LanguageModelMiddleware) {
    mwList = [middleware];
  } else if (middleware is List<LanguageModelMiddleware>) {
    mwList = middleware;
  } else {
    throw ArgumentError(
      'middleware must be a LanguageModelMiddleware or '
      'List<LanguageModelMiddleware>',
    );
  }
  var wrapped = model;
  for (final mw in mwList.reversed) {
    wrapped = _WrappedLanguageModel(inner: wrapped, middleware: mw);
  }
  return wrapped;
}

class _WrappedLanguageModel extends LanguageModelV4 {
  const _WrappedLanguageModel({required this.inner, required this.middleware});

  final LanguageModelV4 inner;
  final LanguageModelMiddleware middleware;

  @override
  String get provider => inner.provider;

  @override
  String get modelId => inner.modelId;

  @override
  String get specificationVersion => inner.specificationVersion;

  @override
  FutureOr<Map<String, List<RegExp>>> get supportedUrls => inner.supportedUrls;

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    final transformed = await middleware.transformParams(
      options: options,
      model: inner,
    );
    return middleware.wrapGenerate(
      doGenerate: inner.doGenerate,
      options: transformed,
      model: inner,
    );
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final transformed = await middleware.transformParams(
      options: options,
      model: inner,
    );
    return middleware.wrapStream(
      doStream: inner.doStream,
      options: transformed,
      model: inner,
    );
  }
}

/// Base class providing pass-through defaults for middleware.
///
/// Extend this and override only the methods you need.
abstract class LanguageModelMiddlewareBase implements LanguageModelMiddleware {
  /// For the subclasses.
  const LanguageModelMiddlewareBase();

  /// Default implementation: returns [options] unchanged.
  @override
  FutureOr<LanguageModelV4CallOptions> transformParams({
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => options;

  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doGenerate(options);

  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doStream(options);
}

/// Moves the reasoning that a model writes between tags out of its text. With
/// the default [tagName], the tags are `<think>` and `</think>`.
///
/// ```dart
/// final model = wrapLanguageModel(
///   model: thinkingModel,
///   middleware: extractReasoningMiddleware(),
/// );
/// ```
///
/// It moves every block, and keeps the order of text and reasoning. When you
/// stream, a tag can be split over two deltas.
///
/// Two things are different without streaming. When a text has a complete block,
/// the white space around the whole text goes away. A block that never ends
/// stays in the text. When you stream, that block is reasoning.
LanguageModelMiddleware extractReasoningMiddleware({String tagName = 'think'}) {
  return _ExtractReasoningMiddleware(tagName: tagName);
}

class _ExtractReasoningMiddleware extends LanguageModelMiddlewareBase {
  const _ExtractReasoningMiddleware({required this.tagName});

  final String tagName;

  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    final result = await doGenerate(options);
    final newContent = <LanguageModelV4ContentPart>[];
    for (final part in result.content) {
      if (part is LanguageModelV4TextPart) {
        newContent.addAll(_splitReasoning(part.text, tagName));
      } else {
        newContent.add(part);
      }
    }
    return LanguageModelV4GenerateResult(
      content: newContent,
      finishReason: result.finishReason,
      rawFinishReason: result.rawFinishReason,
      usage: result.usage,
      warnings: result.warnings,
      response: result.response,
      providerMetadata: result.providerMetadata,
    );
  }

  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    final result = await doStream(options);
    final transformedStream = _transformStream(result.stream);
    return LanguageModelV4StreamResult(stream: transformedStream);
  }

  Stream<LanguageModelV4StreamPart> _transformStream(
    Stream<LanguageModelV4StreamPart> source,
  ) async* {
    final openTag = '<$tagName>';
    final closeTag = '</$tagName>';
    final states = <String, _ReasoningTextState>{};
    // Native reasoning and nested extractors must not share our IDs.
    final reasoningPrefix = 'mw-reasoning-${generateId(size: 16)}';
    var nextId = 0;
    _ReasoningTextState createState(String id) => _ReasoningTextState(
      textId: id,
      reasoningId: '$reasoningPrefix-${nextId++}',
    );

    await for (final part in source) {
      switch (part) {
        case StreamPartTextStart(:final id):
          states.putIfAbsent(id, () => createState(id));
          yield part;
        case StreamPartTextDelta(:final id, :final delta):
          if (!states.containsKey(id)) {
            states[id] = createState(id);
            yield StreamPartTextStart(id: id);
          }
          yield* Stream.fromIterable(
            states[id]!.parse(delta, openTag, closeTag),
          );
        case StreamPartTextEnd(:final id):
          final state = states.remove(id);
          if (state != null) {
            yield* Stream.fromIterable(state.flush());
          }
          yield part;
        case StreamPartFinish() || StreamPartError():
          for (final state in states.values) {
            yield* Stream.fromIterable(state.flush());
          }
          for (final state in states.values) {
            yield StreamPartTextEnd(id: state.textId);
          }
          states.clear();
          yield part;
        default:
          yield part;
      }
    }
    for (final state in states.values) {
      yield* Stream.fromIterable(state.flush());
    }
    for (final state in states.values) {
      yield StreamPartTextEnd(id: state.textId);
    }
  }
}

class _ReasoningTextState {
  _ReasoningTextState({required this.textId, required this.reasoningId});

  final String textId;
  final String reasoningId;
  String pending = '';
  bool inReasoning = false;

  LanguageModelV4StreamPart delta(String text) => inReasoning
      ? StreamPartReasoningDelta(id: reasoningId, delta: text)
      : StreamPartTextDelta(id: textId, delta: text);

  Iterable<LanguageModelV4StreamPart> parse(
    String text,
    String openTag,
    String closeTag,
  ) sync* {
    pending += text;
    // A delta can contain several complete blocks, followed by a partial tag.
    while (true) {
      final tag = inReasoning ? closeTag : openTag;
      final index = pending.indexOf(tag);
      if (index >= 0) {
        if (index > 0) yield delta(pending.substring(0, index));
        pending = pending.substring(index + tag.length);
        inReasoning = !inReasoning;
        yield inReasoning
            ? StreamPartReasoningStart(id: reasoningId)
            : StreamPartReasoningEnd(id: reasoningId);
        continue;
      }
      final safeEnd = pending.length - (tag.length - 1);
      if (safeEnd > 0) {
        yield delta(pending.substring(0, safeEnd));
        pending = pending.substring(safeEnd);
      }
      break;
    }
  }

  Iterable<LanguageModelV4StreamPart> flush() sync* {
    if (pending.isNotEmpty) {
      yield delta(pending);
      pending = '';
    }
    if (inReasoning) {
      yield StreamPartReasoningEnd(id: reasoningId);
      inReasoning = false;
    }
  }
}

/// Splits [text] at its complete reasoning blocks and keeps the order.
///
/// With a block, the white space around the whole remaining text goes away. A
/// block that never ends stays in the text.
List<LanguageModelV4ContentPart> _splitReasoning(String text, String tagName) {
  final openTag = '<$tagName>';
  final closeTag = '</$tagName>';
  final texts = <String>[];
  final blocks = <String>[];
  var position = 0;
  while (true) {
    final open = text.indexOf(openTag, position);
    final close = open < 0 ? -1 : text.indexOf(closeTag, open + openTag.length);
    if (close < 0) break;
    texts.add(text.substring(position, open));
    blocks.add(text.substring(open + openTag.length, close));
    position = close + closeTag.length;
  }
  texts.add(text.substring(position));
  if (blocks.isNotEmpty) {
    for (var i = 0; i < texts.length; i++) {
      texts[i] = texts[i].trimLeft();
      if (texts[i].isNotEmpty) break;
    }
    for (var i = texts.length - 1; i >= 0; i--) {
      texts[i] = texts[i].trimRight();
      if (texts[i].isNotEmpty) break;
    }
  }
  return [
    for (var i = 0; i < texts.length; i++) ...[
      if (texts[i].isNotEmpty) LanguageModelV4TextPart(text: texts[i]),
      if (i < blocks.length) LanguageModelV4ReasoningPart(text: blocks[i]),
    ],
  ];
}

/// Removes the Markdown fence when a whole answer is one fenced block, such as
/// JSON between three backticks.
///
/// It works for [generateText] and [generateObject]. A streamed answer does not
/// change.
/// [Output.object], [Output.array] and [Output.json] read a fenced answer
/// without it.
LanguageModelMiddleware extractJsonMiddleware() => _ExtractJsonMiddleware();

class _ExtractJsonMiddleware extends LanguageModelMiddlewareBase {
  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    final result = await doGenerate(options);
    return LanguageModelV4GenerateResult(
      content: result.content.map((part) {
        if (part is LanguageModelV4TextPart) {
          return LanguageModelV4TextPart(text: _stripCodeFences(part.text));
        }
        return part;
      }).toList(),
      finishReason: result.finishReason,
      rawFinishReason: result.rawFinishReason,
      usage: result.usage,
      warnings: result.warnings,
      response: result.response,
      providerMetadata: result.providerMetadata,
    );
  }

  String _stripCodeFences(String text) {
    final trimmed = text.trim();
    final fencePattern = RegExp(
      r'^```(?:json|[a-zA-Z]*)?\s*\n?([\s\S]*?)\n?```$',
      multiLine: false,
    );
    final match = fencePattern.firstMatch(trimmed);
    return match != null ? match.group(1)!.trim() : trimmed;
  }
}

/// Lets [streamText] use a model that can only answer in one piece.
///
/// It waits for the whole answer and then gives it as one stream, so nothing
/// appears earlier.
LanguageModelMiddleware simulateStreamingMiddleware() =>
    _SimulateStreamingMiddleware();

class _SimulateStreamingMiddleware extends LanguageModelMiddlewareBase {
  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) async {
    final generateResult = await model.doGenerate(options);
    final controller = StreamController<LanguageModelV4StreamPart>();

    controller.onListen = () {
      unawaited(() async {
        try {
          controller.add(
            StreamPartStreamStart(
              warnings: List.unmodifiable(generateResult.warnings),
            ),
          );
          for (final part in generateResult.content) {
            if (part is LanguageModelV4TextPart) {
              controller.add(StreamPartTextStart(id: 'sim-text'));
              controller.add(
                StreamPartTextDelta(id: 'sim-text', delta: part.text),
              );
              controller.add(StreamPartTextEnd(id: 'sim-text'));
            } else if (part is LanguageModelV4ReasoningPart) {
              controller.add(
                const StreamPartReasoningStart(id: 'sim-reasoning'),
              );
              controller.add(
                StreamPartReasoningDelta(id: 'sim-reasoning', delta: part.text),
              );
              controller.add(
                StreamPartReasoningEnd(
                  id: 'sim-reasoning',
                  signature: part.signature,
                  providerMetadata: _providerMetadataFromOptions(
                    part.providerOptions,
                  ),
                ),
              );
            } else if (part is LanguageModelV4ToolCallPart) {
              final argsJson = stringifyToolOutput(part.input);
              controller.add(
                StreamPartToolInputStart(
                  id: part.toolCallId,
                  toolName: part.toolName,
                ),
              );
              controller.add(
                StreamPartToolInputDelta(id: part.toolCallId, delta: argsJson),
              );
              controller.add(StreamPartToolInputEnd(id: part.toolCallId));
              controller.add(StreamPartToolCall(toolCall: part));
            } else if (part is LanguageModelV4SourcePart) {
              controller.add(StreamPartSource(source: part));
            } else if (part is LanguageModelV4DocumentSourcePart) {
              controller.add(StreamPartDocumentSource(source: part));
            } else if (part is LanguageModelV4FilePart) {
              controller.add(StreamPartFile(file: part));
            } else if (part is LanguageModelV4ReasoningFilePart) {
              controller.add(StreamPartReasoningFile(file: part));
            } else if (part is LanguageModelV4OpaquePart) {
              controller.add(StreamPartOpaque(opaque: part));
            }
          }
          if (generateResult.response != null) {
            controller.add(
              StreamPartResponseMetadata(metadata: generateResult.response!),
            );
          }
          controller.add(
            StreamPartFinish(
              finishReason: generateResult.finishReason,
              rawFinishReason: generateResult.rawFinishReason,
              usage: generateResult.usage,
              providerMetadata: generateResult.providerMetadata,
            ),
          );
          // Defensive: fanning out an already-resolved generate result over
          // the controller cannot throw (a doGenerate error surfaces earlier).
          // coverage:ignore-start
        } catch (e, st) {
          controller.addError(e, st);
          // coverage:ignore-end
        } finally {
          await controller.close();
        }
      }());
    };

    return LanguageModelV4StreamResult(stream: controller.stream);
  }
}

ProviderMetadata? _providerMetadataFromOptions(
  Map<String, dynamic>? providerOptions,
) {
  if (providerOptions == null) return null;
  final metadata = <String, JsonObject>{};
  for (final entry in providerOptions.entries) {
    if (entry.value is Map) {
      metadata[entry.key] = (entry.value as Map).cast<String, dynamic>();
    }
  }
  return metadata.isEmpty ? null : metadata;
}

/// Sets options for each call that does not set them itself.
///
/// [providerOptions] are not merged: a call that has its own gets none of
/// these.
LanguageModelMiddleware defaultSettingsMiddleware({
  int? maxOutputTokens,
  double? temperature,
  double? topP,
  int? seed,
  ProviderOptions? providerOptions,
}) {
  return _DefaultSettingsMiddleware(
    maxOutputTokens: maxOutputTokens,
    temperature: temperature,
    topP: topP,
    seed: seed,
    providerOptions: providerOptions,
  );
}

class _DefaultSettingsMiddleware extends LanguageModelMiddlewareBase {
  const _DefaultSettingsMiddleware({
    this.maxOutputTokens,
    this.temperature,
    this.topP,
    this.seed,
    this.providerOptions,
  });

  final int? maxOutputTokens;
  final double? temperature;
  final double? topP;
  final int? seed;
  final ProviderOptions? providerOptions;

  LanguageModelV4CallOptions _applyDefaults(LanguageModelV4CallOptions opts) {
    return LanguageModelV4CallOptions(
      prompt: opts.prompt,
      tools: opts.tools,
      toolChoice: opts.toolChoice,
      maxOutputTokens: opts.maxOutputTokens ?? maxOutputTokens,
      temperature: opts.temperature ?? temperature,
      topP: opts.topP ?? topP,
      topK: opts.topK,
      presencePenalty: opts.presencePenalty,
      frequencyPenalty: opts.frequencyPenalty,
      stopSequences: opts.stopSequences,
      seed: opts.seed ?? seed,
      headers: opts.headers,
      providerOptions: opts.providerOptions ?? providerOptions,
      responseFormat: opts.responseFormat,
      includeRawChunks: opts.includeRawChunks,
      abortSignal: opts.abortSignal,
      reasoning: opts.reasoning,
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doGenerate(_applyDefaults(options));

  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doStream(_applyDefaults(options));
}

/// Writes the input examples of each tool into its description, for a model
/// that does not read [ToolInputExample] itself.
LanguageModelMiddleware addToolInputExamplesMiddleware() =>
    _AddToolInputExamplesMiddleware();

class _AddToolInputExamplesMiddleware extends LanguageModelMiddlewareBase {
  LanguageModelV4CallOptions _enrich(LanguageModelV4CallOptions opts) {
    final enriched = opts.tools.map((tool) {
      if (tool is! LanguageModelV4FunctionTool) return tool;
      final examples = tool.inputExamples;
      if (examples == null || examples.isEmpty) return tool;
      final examplesText = examples.map((e) => jsonEncode(e)).join('\n');
      final baseDescription = tool.description ?? tool.name;
      return LanguageModelV4FunctionTool(
        name: tool.name,
        inputSchema: tool.inputSchema,
        description: '$baseDescription\n\nExamples:\n$examplesText',
        strict: tool.strict,
        inputExamples: tool.inputExamples,
        providerOptions: tool.providerOptions,
      );
    }).toList();

    return LanguageModelV4CallOptions(
      prompt: opts.prompt,
      tools: enriched,
      toolChoice: opts.toolChoice,
      maxOutputTokens: opts.maxOutputTokens,
      temperature: opts.temperature,
      topP: opts.topP,
      topK: opts.topK,
      presencePenalty: opts.presencePenalty,
      frequencyPenalty: opts.frequencyPenalty,
      stopSequences: opts.stopSequences,
      seed: opts.seed,
      headers: opts.headers,
      providerOptions: opts.providerOptions,
      responseFormat: opts.responseFormat,
      includeRawChunks: opts.includeRawChunks,
      abortSignal: opts.abortSignal,
      reasoning: opts.reasoning,
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> wrapGenerate({
    required Future<LanguageModelV4GenerateResult> Function(
      LanguageModelV4CallOptions options,
    )
    doGenerate,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doGenerate(_enrich(options));

  @override
  Future<LanguageModelV4StreamResult> wrapStream({
    required Future<LanguageModelV4StreamResult> Function(
      LanguageModelV4CallOptions options,
    )
    doStream,
    required LanguageModelV4CallOptions options,
    required LanguageModelV4 model,
  }) => doStream(_enrich(options));
}
