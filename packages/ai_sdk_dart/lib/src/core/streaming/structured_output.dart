import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../../output/output.dart';
import '../partial_json.dart';
import '../shared/strict_json.dart';

int emitTrackedArrayElements({
  required ArrayOutput<dynamic> output,
  required List<Object?> elements,
  required List<dynamic> partialValues,
  required void Function(Object? element) onElement,
}) {
  var acceptedCount = 0;
  for (final item in elements) {
    try {
      if (item is Map<String, dynamic>) {
        final value = output.element.fromJson(item);
        partialValues.add(value);
        onElement(value);
        acceptedCount++;
      }
    } catch (_) {}
  }
  return acceptedCount;
}

Object? tryParsePartialOutput<TOutput>(Output<TOutput> output, String text) {
  try {
    if (output is ObjectOutput || output is JsonOutput) {
      final raw = tryParsePartialJsonValue(
        text,
        phase: PartialJsonParsePhase.streamTextPartial,
        trigger: PartialJsonParseTrigger.candidateClosed,
        repairIncomplete: true,
      );
      if (output is ObjectOutput && raw is! Map<String, dynamic>) return null;
      return freezePartialJson(raw);
    }
    return parseOutput(output, text);
  } catch (_) {
    return null;
  }
}

TOutput parseOutput<TOutput>(
  Output<TOutput> output,
  String text, {
  bool strict = false,
}) {
  switch (output) {
    case TextOutput():
      return text as TOutput;
    case ObjectOutput<TOutput>(:final schema):
      final jsonMap = strict
          ? parseCompleteJsonObject(text)
          : extractJsonObject(text);
      return schema.fromJson(jsonMap);
    case final ArrayOutput<dynamic> arrayOutput:
      final jsonValue = strict
          ? parseCompleteJsonValue(text)
          : extractJsonValue(text);
      return arrayOutput.parseElements(jsonValue) as TOutput;
    case ChoiceOutput(:final options):
      var value = _readChoice(text);
      if (!options.contains(value)) {
        final fenced = RegExp(
          r'^```(?:[\w-]*[ \t]*\n)?([\s\S]*?)\s*```$',
        ).firstMatch(text.trim());
        if (fenced != null) value = _readChoice(fenced.group(1)!);
      }
      if (!options.contains(value)) {
        throw AiInvalidToolInputError(
          'Model did not return a valid choice: $value',
        );
      }
      return value as TOutput;
    case JsonOutput():
      return (strict ? parseCompleteJsonValue(text) : extractJsonValue(text))
          as TOutput;
  }
}

String _readChoice(String text) => switch (tryParsePartialJsonValue(
  text,
  phase: PartialJsonParsePhase.streamTextPartial,
  trigger: PartialJsonParseTrigger.candidateClosed,
)) {
  final String value => value,
  _ => text.trim(),
};

TOutput parseOutputWithNoObjectError<TOutput>({
  required Output<TOutput> output,
  required String text,
  required LanguageModelV4Usage? usage,
  required LanguageModelV4ResponseMetadata? response,
}) {
  try {
    return parseOutput(output, text, strict: true);
  } catch (error) {
    if (output is TextOutput) {
      rethrow;
    }
    throw AiNoObjectGeneratedError(
      message: 'Failed to generate a valid structured output.',
      text: text,
      response: response,
      usage: usage,
      cause: error,
    );
  }
}

Map<String, dynamic> extractJsonObject(String text) {
  final parsed = extractJsonValue(text);
  if (parsed is Map<String, dynamic>) {
    return parsed;
  }
  throw AiInvalidToolInputError('Model did not return a JSON object: $text');
}

Object? extractJsonValue(String text) {
  if (text.trim().isEmpty) {
    throw const AiNoContentGeneratedError('No content was generated.');
  }
  final trimmed = text.trim();
  final fenced = RegExp(
    r'^```(?:json)?\s*([\s\S]*?)\s*```$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  final decoded = _tryDecodeJson(fenced?.group(1) ?? trimmed);
  if (decoded.success) return decoded.value;
  final parsed = tryParsePartialJsonValue(
    text,
    phase: PartialJsonParsePhase.streamTextPartial,
    trigger: PartialJsonParseTrigger.candidateClosed,
  );
  if (parsed == null) {
    throw AiInvalidToolInputError('Model did not return valid JSON: $text');
  }
  return parsed;
}

({bool success, Object? value}) _tryDecodeJson(String text) {
  try {
    return (success: true, value: jsonDecode(text));
  } on FormatException {
    return (success: false, value: null);
  }
}
