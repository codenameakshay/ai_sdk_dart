/// A read-only record the host gives a session, such as a server tool result. A program reads it as
/// `$name`; writes to it are ignored, and `OpenUiSession.state` does not hold the record.
///
/// Single values can still get there. While a handled action is pending or unknown, its params are saved for
/// `OpenUiSession.resolveAction`, and they can hold a value read from a record. A program can also copy a
/// value into a `$variable` with `@Set` or a `$binding`. `OpenUiAnswers` writes the state into the message
/// text, which hosts usually send back to the model.
final class BoundRecord {
  BoundRecord(this.name, this.value, {this.description = '', this.schema}) {
    if (!_identifier.hasMatch(name)) {
      throw ArgumentError.value(
        name,
        'name',
        'Must be an identifier, without the \$',
      );
    }
  }

  static final _identifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  /// Without the `$`.
  final String name;

  /// JSON.
  final Object? value;

  final String description;

  /// JSON Schema for the prompt; null infers the type from [value].
  final Map<String, Object?>? schema;

  /// The program's spelling of this record, `$name`.
  String get variable => '\$$name';
}
