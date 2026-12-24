import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:meta/meta.dart';

import '../tools/tool.dart';

/// The form of the answer that [generateText] and [streamText] ask for.
///
/// With a form other than [text], the SDK tells the model about it and parses
/// the text of the last step. An answer that does not fit fails with an
/// [AiNoObjectGeneratedError].
sealed class Output<T> {
  /// For the subclasses.
  const Output();

  /// Any text. This is the default.
  static Output<String> text() => const TextOutput();

  /// One JSON object, converted to a [T] with [schema].
  ///
  /// ```dart
  /// final result = await generateText(
  ///   model: model,
  ///   output: Output.object(schema: recipeSchema),
  ///   prompt: 'Write a vegetarian lasagna recipe for 4 people.',
  /// );
  /// print(result.output.name);
  /// ```
  ///
  /// The model can still leave the schema. The answer is checked by
  /// `Schema.fromJson` only, so give the schema a validator to have it checked
  /// in full. [name] and [description] are hints for the provider.
  static Output<T> object<T>({
    required Schema<T> schema,
    String? name,
    String? description,
  }) {
    return ObjectOutput<T>(
      schema: schema,
      name: name,
      description: description,
    );
  }

  /// A JSON list. Each element has to be an object, and is converted to a [T]
  /// with [element].
  ///
  /// With [streamText], the elements arrive one by one in
  /// [StreamTextResult.elementStream].
  static Output<List<T>> array<T>({
    required Schema<T> element,
    String? name,
    String? description,
  }) {
    return ArrayOutput<T>(
      element: element,
      name: name,
      description: description,
    );
  }

  /// One of [options], for example to sort a text into a class. Any other
  /// answer fails.
  static Output<String> choice({
    required List<String> options,
    String? name,
    String? description,
  }) {
    return ChoiceOutput(options: options, name: name, description: description);
  }

  /// Any valid JSON, without a schema. The value is what `jsonDecode` returns.
  static Output<Object?> json({String? name, String? description}) {
    return JsonOutput(name: name, description: description);
  }
}

/// The form that [Output.text] makes.
class TextOutput extends Output<String> {
  /// Creates the form. [Output.text] does the same.
  const TextOutput();
}

/// The form that [Output.object] makes.
class ObjectOutput<T> extends Output<T> {
  /// Creates the form. [Output.object] does the same.
  const ObjectOutput({required this.schema, this.name, this.description});

  /// Describes the object to the model and converts the answer.
  final Schema<T> schema;

  /// A name for the object, as a hint for the provider.
  final String? name;

  /// What the object is, as a hint for the provider.
  final String? description;
}

/// The form that [Output.array] makes.
class ArrayOutput<T> extends Output<List<T>> {
  /// Creates the form. [Output.array] does the same.
  const ArrayOutput({required this.element, this.name, this.description});

  /// Describes one element to the model and converts it.
  final Schema<T> element;

  /// A name for the list, as a hint for the provider.
  final String? name;

  /// What the list is, as a hint for the provider.
  final String? description;

  /// Converts a decoded list. For the SDK itself.
  ///
  /// Throws an [AiInvalidToolInputError] when [jsonValue] is not a list, or an
  /// element is not an object.
  @internal
  List<T> parseElements(Object? jsonValue) {
    if (jsonValue is! List) {
      throw AiInvalidToolInputError(
        'Model did not return a JSON array: $jsonValue',
      );
    }
    final values = <T>[];
    for (final item in jsonValue) {
      if (item is! Map<String, dynamic>) {
        throw AiInvalidToolInputError(
          'Array element is not a JSON object: $item',
        );
      }
      values.add(element.fromJson(item));
    }
    return values;
  }
}

/// The form that [Output.choice] makes.
class ChoiceOutput extends Output<String> {
  /// Creates the form. [Output.choice] does the same.
  const ChoiceOutput({required this.options, this.name, this.description});

  /// The answers that are allowed. Case counts.
  final List<String> options;

  /// A name for the choice, as a hint for the provider.
  final String? name;

  /// What the choice is, as a hint for the provider.
  final String? description;
}

/// The form that [Output.json] makes.
class JsonOutput extends Output<Object?> {
  /// Creates the form. [Output.json] does the same.
  const JsonOutput({this.name, this.description});

  /// A name for the value, as a hint for the provider.
  final String? name;

  /// What the value is, as a hint for the provider.
  final String? description;
}
