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

  /// What is wrong, in words. When the value is a tool's input, the model does
  /// not see it.
  final String message;

  /// The place in the schema that the value broke, or null when the validator
  /// does not tell.
  final String? schemaPath;
}

/// Thrown by [Schema.fromJson] when the validator found faults.
///
/// Its text has only their number, and that is what the model reads when the
/// value is a tool's input. Read [issues] for the details.
class SchemaValidationException implements Exception {
  /// Creates an exception with a copy of the issues.
  SchemaValidationException(List<SchemaValidationIssue> issues)
    : issues = List.unmodifiable(issues);

  /// The faults that were found. The list cannot be changed.
  final List<SchemaValidationIssue> issues;

  @override
  String toString() => 'Schema validation failed (${issues.length} issues).';
}
