// Fails when a README, an example or a dartdoc comment uses a model id that its
// provider has shut down or will shut down.
//
//   dart tool/retired_models.dart
//
// tool/retired_models.json holds the ids. Each shutdown date comes from the
// provider page in `source`. An id with a future date fails too, so the docs
// move before the shutdown. Dates more than a year away are not listed yet.
// Two kinds of ids are left out: plain English words (Cohere's `command`,
// OpenAI's `ada`) and names that the provider never served as a model id.
//
// Text that names an old id on purpose needs a visible exception on the same
// line or on the line above it. Name each id:
//
//   // retired-model-ok: dall-e-2
//   <!-- retired-model-ok: gpt-4.1, gpt-4o -->
//   /// <!-- retired-model-ok: whisper-1 -->
import 'dart:convert';
import 'dart:io';

const _listPath = 'tool/retired_models.json';

/// Release history and copied upstream text. These keep the ids of their time.
final _history = RegExp(
  r'(^|/)CHANGELOG\.md$|^docs/migration|^docs/audits/|^plans/|^AI-SDK\.md$',
);

/// Folders that other open pull requests are fixing. Delete each entry when its
/// pull request merges, and delete the list when it is empty.
const pendingFolders = [
  'packages/ai_sdk_anthropic/lib/',
  'packages/ai_sdk_google/lib/',
  'packages/ai_sdk_openai/lib/',
];

const _skippedDirectories = {'build', 'node_modules', 'Pods', 'ephemeral'};
const _hiddenDirectories = {'.cursor', '.github'};
const _textExtensions = {
  'cjs',
  'dart',
  'js',
  'json',
  'md',
  'mjs',
  'sh',
  'ts',
  'yaml',
  'yml',
};

/// Every file here is example code or a guide, so all of its lines count.
final _examples = RegExp(r'^examples/|^packages/[^/]+/example/|^\.cursor/');
final _packageLibrary = RegExp(r'^packages/[^/]+/lib/.*\.dart$');
final _exception = RegExp(r'retired-model-ok:(.*?)(?=-->|\*/|$)');
final _commentPrefix = RegExp(r'^\s*(?:(?:///?|<!--|#|/\*+|\*)\s*)+$');
final _commentSuffix = RegExp(r'^(?:-->|\*/)?\s*$');

typedef RetiredModel = ({
  String id,
  String provider,
  String shutdownDate,
  String source,
  String replacement,
});

void main(List<String> args) {
  final models = readRetiredModels(File(_listPath));
  final problems = findRetiredModels(Directory.current, models);
  if (problems.isEmpty) {
    stdout.writeln('no retired model ids (${models.length} ids checked)');
    return;
  }
  problems.forEach(stderr.writeln);
  stderr.writeln('${problems.length} uses of retired model ids');
  exitCode = 1;
}

List<RetiredModel> readRetiredModels(File file) => [
  for (final entry in jsonDecode(file.readAsStringSync()) as List)
    (
      id: entry['id'] as String,
      provider: entry['provider'] as String,
      shutdownDate: entry['shutdownDate'] as String,
      source: entry['source'] as String,
      replacement: entry['replacement'] as String,
    ),
];

/// Returns one `file:line: message` for each use of a retired id under [root].
List<String> findRetiredModels(
  Directory root,
  List<RetiredModel> models, {
  List<String> pending = pendingFolders,
}) {
  final byId = {for (final model in models) model.id: model};
  // Longest first, so `gpt-4.1-mini` wins over `gpt-4.1`. The lookarounds match
  // whole ids: a letter, digit, `-` or `_` continues an id, and so does a dot
  // that a letter or digit follows. A dot that ends a sentence does not.
  final ids = byId.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
  final pattern = RegExp(
    '(?<![A-Za-z0-9_.-])(?:${ids.map(RegExp.escape).join('|')})'
    r'(?![A-Za-z0-9_-]|\.[A-Za-z0-9])',
  );

  final problems = <String>[];
  for (final (path, file) in _files(root)) {
    if (_history.hasMatch(path) || pending.any(path.startsWith)) continue;
    final dartdocOnly = _packageLibrary.hasMatch(path);
    if (!dartdocOnly && !path.endsWith('.md') && !_examples.hasMatch(path)) {
      continue;
    }
    final lines = const LineSplitter().convert(file.readAsStringSync());
    var allowedAbove = const <String>{};
    for (final (index, line) in lines.indexed) {
      final exceptionMatches = _exception.allMatches(line).toList();
      final allowedHere = {
        for (final match in exceptionMatches)
          for (final raw in match[1]!.split(RegExp(r'[,\s]+')))
            if (raw.replaceAll(RegExp(r'[.;]+$'), '') case final id
                when id.isNotEmpty)
              id,
      };
      final allowed = {...allowedAbove, ...allowedHere};
      final coversNextLine =
          exceptionMatches.length == 1 &&
          _commentPrefix.hasMatch(
            line.substring(0, exceptionMatches.first.start),
          ) &&
          _commentSuffix.hasMatch(line.substring(exceptionMatches.first.end));
      allowedAbove = coversNextLine ? allowedHere : const <String>{};
      if (dartdocOnly && !line.trimLeft().startsWith('///')) continue;
      for (final match in pattern.allMatches(line)) {
        final model = byId[match[0]]!;
        if (allowed.contains(model.id)) continue;
        problems.add(
          '$path:${index + 1}: ${model.id} (${model.provider}) shuts down on '
          '${model.shutdownDate}. Use: ${model.replacement}. '
          'See ${model.source}',
        );
      }
    }
  }
  return problems;
}

Iterable<(String, File)> _files(Directory root, [String prefix = '']) sync* {
  final entries = root.listSync(followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final entry in entries) {
    final name = entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
    if (entry is Directory) {
      final hidden = name.startsWith('.') && !_hiddenDirectories.contains(name);
      if (!hidden && !_skippedDirectories.contains(name)) {
        yield* _files(entry, '$prefix$name/');
      }
    } else if (entry is File &&
        _textExtensions.contains(name.split('.').last)) {
      yield ('$prefix$name', entry);
    }
  }
}
