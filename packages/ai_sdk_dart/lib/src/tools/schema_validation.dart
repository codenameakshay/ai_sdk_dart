import '../core/shared/short_line.dart';

/// Validates decoded JSON independently of its conversion to a Dart type.
abstract interface class SchemaValidator {
  /// Returns the faults of [value], or an empty list when it is valid.
  List<SchemaValidationIssue> validate(Map<String, dynamic> value);
}

/// One fault that a [SchemaValidator] found.
class SchemaValidationIssue {
  /// Creates an issue.
  const SchemaValidationIssue({
    required this.path,
    required this.message,
    this.schemaPath,
  });

  /// JSON Pointer to the invalid value; the empty string denotes the root.
  final String path;

  /// What is wrong, in words. When the value is a tool's input, the model reads
  /// it. It is also in the text of [SchemaValidationException], for a log.
  final String message;

  /// The place in the schema that the value broke, or null when the validator
  /// does not tell.
  final String? schemaPath;
}

/// Thrown by [Schema.fromJson] when the validator found faults.
///
/// Its text has the path and the message of the first 5 issues, for a log. The
/// text leaves out the values that the messages of `ai_sdk_json_schema` have.
/// A validator of your own must not put a private value in a message. Read
/// [issues] for all details.
///
/// When the validator refuses a tool's input, the model reads the path and the
/// message of the first 10 issues, so that it can correct the input. A long text
/// is cut. When your own conversion or the tool throws this, the model reads
/// only the number.
class SchemaValidationException implements Exception {
  /// Creates an exception with a copy of the issues.
  SchemaValidationException(List<SchemaValidationIssue> issues)
    : issues = List.unmodifiable(issues);

  /// The faults that were found. The list cannot be changed.
  final List<SchemaValidationIssue> issues;

  @override
  String toString() {
    final own = 'Schema validation failed (${issues.length} issues)';
    if (issues.isEmpty) return '$own.';
    return [
      '$own: ',
      issues
          .take(_maxIssues)
          .map((issue) {
            final path = shortLine(issue.path, 60);
            final message = shortLine(_withoutValue(issue.message), 80);
            return '${path.isEmpty ? '(root)' : path}: $message';
          })
          .join('; '),
      if (issues.length > _maxIssues)
        '; and ${issues.length - _maxIssues} more',
    ].join();
  }
}

const _maxIssues = 5;

/// [message] without the value that a message of `package:json_schema` has.
///
/// For example, `type: wanted [integer] got x` and `maxLength exceeded (x vs 3)`
/// end before `got` and before the bracket.
String _withoutValue(String message) => message
    // The place in the schema can name a file. Its last word is the keyword.
    .replaceFirstMapped(
      RegExp(r'^\S*#\S*?([^\s/]*): '),
      (match) => '${match[1]}: ',
    )
    .replaceFirstMapped(
      RegExp(
        r'\b(violated|exceeded)\b.*| got .*| from [{\[].*| Instance: .*',
        dotAll: true,
      ),
      (match) => match[1] ?? '',
    );
