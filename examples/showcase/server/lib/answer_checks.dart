import 'dart:math';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';

import 'prompt.dart';

/// What is wrong with the page [text] that answers [key], or nothing.
///
/// The model chooses the layout, so the checks look at what a page does: they
/// run the program, move its controls and press its button. They can't tell
/// whether a page is useful or its facts are right.
List<String> pageProblems(String key, String text) {
  final problems = <String>[];
  if (!RegExp(r'^\s*\$?\w+\s*=').hasMatch(text)) {
    problems.add('text before the program');
  }
  final report = tripLibrary.parse(text);
  // A name that is defined and never used does no harm.
  final errors = {
    ...report.errors.where((error) => !_isSlip(error)),
    ...report.unresolved.map((name) => '$name is missing'),
  };
  if (!report.hasRoot || errors.isNotEmpty) {
    problems.add('not a valid program: ${errors.join(', ')}');
  }
  if (copiedShare(languageExamples, text) > 0) {
    problems.add('repeats an example');
  }
  if (RegExp(r'\p{Extended_Pictographic}', unicode: true).hasMatch(text)) {
    problems.add('emoji');
  }
  if (!report.hasRoot) return problems;
  final page = _Page(text);
  if (_borrowedWords(page.texts) case final words?) {
    problems.add('words of the instructions: "$words"');
  }
  problems
    ..addAll(page.brokenTexts())
    ..addAll(_controlProblems(text, page));
  final parts = key.split('/');
  switch (parts.first) {
    case 'plan' || 'update':
      final plan = parts.elementAtOrNull(1) ?? 'relaxed-views';
      problems
        ..addAll(_positionProblems(text))
        ..addAll(page.formProblems(plan));
      final pins = page.elements
          .where((element) => element.typeName == 'MapMarker')
          .length;
      final (least, most) = plan.startsWith('full') ? (4, 7) : (2, 5);
      if (pins < least || pins > most) {
        problems.add('$pins pins on the first map');
      }
    case 'cost':
      problems.addAll(costProblems(text));
    case _ when parts.last == 'denied':
      final plan = parts[1] == 'first' ? 'relaxed-views' : parts[1];
      problems.addAll(page.formProblems(plan));
  }
  return problems;
}

/// Five or more words in a row that a reader sees and that the instructions have
/// too, or null. The app's fixed texts are shorter than that.
String? _borrowedWords(List<String> texts) {
  const run = 5;
  List<String> words(String text) => [
    for (final match in RegExp(
      r"[\p{L}\p{N}']+",
      unicode: true,
    ).allMatches(text.toLowerCase()))
      match[0]!,
  ];
  final known = ' ${words(tripInstructions).join(' ')} ';
  for (final text in texts) {
    final said = words(text);
    for (var i = 0; i + run <= said.length; i++) {
      final phrase = said.sublist(i, i + run).join(' ');
      if (known.contains(' $phrase ')) return phrase;
    }
  }
  return null;
}

/// Controls that change nothing, and buttons that ask for something else.
List<String> _controlProblems(String text, _Page page) {
  String shown(_Page page) => [...page.texts, ...page.amounts].join('|');
  final problems = <String>[];
  for (final element in page.elements) {
    // The models take the place of the width for the one of flex.
    if (element.props.number('width') case final width?
        when element.typeName == 'Box' && width < 40) {
      problems.add('a box that is $width pixels wide');
    }
    // A widget drops what it can't show, without an error.
    if (element.typeName == 'MapMarker' &&
        (element.props.number('lat') == null ||
            element.props.number('lng') == null)) {
      problems.add('a pin without a position');
    }
    if (const {'items', 'rows', 'data', 'markers'}.any(
      (name) =>
          intelligentUi.components[element.typeName]!.props.containsKey(name) &&
          element.props.list(name).isEmpty,
    )) {
      problems.add('an empty ${element.typeName}');
    }
    if (element.typeName == 'List') {
      for (final item in element.props.list('items')) {
        if (item is OpenUiElement && item.typeName != 'ListItem') {
          problems.add('a List that does not show its ${item.typeName}');
        }
      }
    }
    if (element.typeName == 'Button') {
      final message = page.messageOf(element);
      if (message != null && message != 'Update my plan') {
        problems.add('a button that sends "$message"');
      }
    }
    final variable = element.props.binding('value')?.variable;
    if (variable == null) continue;
    final now = page.session.state[variable];
    // The form sends its two choices, so they need not change the page.
    if (const {'Relaxed', 'Full', 'Food', 'Views'}.contains(now)) continue;
    final others = [
      for (final option in element.props.list('options'))
        option is Map ? option['value'] : option,
      element.props.number('min'),
      element.props.number('max'),
    ].where((value) => value != null && value != now);
    if (others.isNotEmpty &&
        others.every(
          (value) => shown(_Page(text, {variable: value})) == shown(page),
        )) {
      problems.add('$variable changes nothing on the page');
    }
  }
  return problems.toSet().toList();
}

List<String> _positionProblems(String text) => {
  for (final match in RegExp(
    r'(\d{1,2}\.\d{3,})\D{1,12}?(-\d{1,2}\.\d{3,})',
  ).allMatches(text))
    if (!tripInstructions.contains(', ${match[1]}, ${match[2]},'))
      'a position that is not in the list: ${match[1]}, ${match[2]}',
}.toList();

/// What is wrong with the sums of a cost page.
///
/// It moves the two numbers through all 30 combinations. At each of them the
/// largest amount is the total. It has to grow with both numbers, and the parts
/// in a table or a chart have to add up to it. A page that lists its parts in
/// another way passes if some of its amounts, always the same ones, add up.
List<String> costProblems(String text) {
  final start = _Page(text);
  final numbers = [
    for (final MapEntry(:key, :value) in start.session.state.entries)
      if ('$value' == '2' || '$value' == '2.0') key,
  ];
  if (numbers.length != 2) {
    return ['not two numbers that start at 2, but $numbers'];
  }
  if (!RegExp('estimate', caseSensitive: false).hasMatch(text)) {
    return ['does not say that the prices are estimates'];
  }
  final asText = start.session.state[numbers.first] is String;
  final reasons = <String>{};
  // Which of the two is the travellers does not show, so try both ways.
  for (final names in [numbers, numbers.reversed.toList()]) {
    final pages = <_Page>[];
    for (var people = 1; people <= 6; people++) {
      for (var nights = 1; nights <= 5; nights++) {
        final page = _Page(text, {
          names[0]: asText ? '$people' : people,
          names[1]: asText ? '$nights' : nights,
        });
        if (page.brokenTexts() case [final broken, ...]) return [broken];
        pages.add(page);
      }
    }
    final reason = _sumProblem(pages);
    if (reason == null) return const [];
    reasons.add(reason);
  }
  return [reasons.first];
}

/// [pages] has the page at each of the 30 combinations.
String? _sumProblem(List<_Page> pages) {
  if (pages.any((page) => page.amounts.length < 3)) {
    return 'no total with parts';
  }
  // `@Max` and `@Min` take a list, and are 0 for two numbers.
  if (pages.any((page) => page.amounts.contains(0))) {
    return 'a part that costs nothing';
  }
  final totals = [for (final page in pages) page.amounts.reduce(max)];
  for (var i = 0; i < pages.length; i++) {
    final grows =
        (i % 5 == 0 || totals[i] > totals[i - 1]) &&
        (i < 5 || totals[i] > totals[i - 5]);
    if (!grows) return 'the total does not grow with both numbers';
  }
  // Each shown amount can be rounded to a whole euro.
  bool addsUp(List<num> parts, num total) =>
      (parts.fold<num>(0, _add) - total).abs() <= parts.length / 2 + 0.5;

  if (pages.first.partLists.isNotEmpty) {
    return pages.indexed.every(
          (entry) => entry.$2.partLists.any(
            (parts) => addsUp([
              for (final part in parts)
                if (part != totals[entry.$1]) part,
            ], totals[entry.$1]),
          ),
        )
        ? null
        : 'the listed parts do not add up to the total';
  }
  if ({for (final page in pages) page.amounts.length}.length != 1) {
    return 'the number of amounts changes with the controls';
  }
  final count = pages.first.amounts.length;
  if (count > 16) return 'too many amounts to check';
  for (var set = 1; set < 1 << count; set++) {
    final chosen = [
      for (var i = 0; i < count; i++)
        if (set & (1 << i) != 0) i,
    ];
    if (chosen.length < 2) continue;
    if (pages.indexed.every((entry) {
      final parts = [for (final i in chosen) entry.$2.amounts[i]];
      return !parts.contains(totals[entry.$1]) &&
          addsUp(parts, totals[entry.$1]);
    })) {
      return null;
    }
  }
  return 'no parts that add up to the total';
}

num _add(num a, num b) => a + b;

/// A program that runs, with its values in [state].
class _Page {
  _Page(String text, [Map<String, Object?> state = const {}])
    : session = OpenUiSession(intelligentUi, initialState: state)
        ..update(text, streaming: false) {
    void collect(Object? value) {
      switch (value) {
        case List():
          for (final item in value) {
            collect(item);
          }
        case OpenUiElement():
          elements.add(value);
          final names = intelligentUi.components[value.typeName]?.props.keys;
          for (final name in names ?? const <String>[]) {
            collect(value.props[name]);
          }
      }
    }

    collect(session.root);
  }

  final OpenUiSession session;
  final elements = <OpenUiElement>[];

  static const _textProps = {
    'text',
    'label',
    'title',
    'description',
    'rows',
    'columns',
    'items',
    'options',
    'children',
  };

  /// Everything a reader sees as text.
  late final List<String> texts = [
    for (final element in elements)
      for (final name
          in intelligentUi.components[element.typeName]?.props.keys ??
              const <String>[])
        if (_textProps.contains(name)) ..._strings(element.props[name]),
  ];

  static Iterable<String> _strings(Object? value) sync* {
    switch (value) {
      case String() || num():
        yield '$value';
      case List():
        yield* value.expand(_strings);
      case Map():
        yield* value.values.expand(_strings);
    }
  }

  static List<num> _euros(String text) => [
    for (final match in RegExp(
      r'(?:€|EUR)\s?([\d,]+(?:\.\d+)?)|([\d,]+(?:\.\d+)?)\s?(?:€|EUR|euros?\b)',
    ).allMatches(text))
      num.parse((match[1] ?? match[2])!.replaceAll(',', '')),
  ];

  /// The columns of tables and the series of charts that hold amounts.
  List<List<num>> get partLists {
    /// What a table cell shows: text, or an element with text in it.
    String cell(Object? value) => value is OpenUiElement
        ? '${value.props['text'] ?? value.props['label'] ?? ''}'
        : '$value';
    final lists = <List<num>>[];
    for (final element in elements) {
      if (element.typeName == 'Table') {
        final rows = element.props.list('rows').whereType<List<Object?>>();
        final columns = rows.fold(0, (most, row) => max(most, row.length));
        for (var i = 0; i < columns; i++) {
          final column = [
            for (final row in rows)
              if (i < row.length) _euros(cell(row[i])),
          ];
          if (column.every((euros) => euros.length == 1)) {
            lists.add([for (final euros in column) euros.single]);
          }
        }
      } else if (element.typeName == 'Chart') {
        final data = element.props.list('data').whereType<Map>();
        for (final key in {for (final row in data) ...row.keys}) {
          final series = [for (final row in data) row[key]];
          if (series.every((value) => value is num)) {
            lists.add([for (final value in series) value! as num]);
          }
        }
      }
    }
    return lists.where((list) => list.length > 1).toList();
  }

  /// Every amount in euros, also those that a chart draws.
  late final List<num> amounts = [
    for (final text in texts) ..._euros(text),
    for (final element in elements)
      if (element.typeName == 'Chart')
        for (final row in element.props.list('data'))
          if (row is Map)
            for (final value in row.values)
              if (value is num) value,
  ];

  List<String> brokenTexts() => [
    for (final text in texts)
      if (RegExp(
        r'\[object|\bNaN\b|\bundefined\b|\bInfinity\b|\bnull\b',
      ).hasMatch(text))
        'shows "$text"'
      else if (RegExp(r'\b(\d+) \1 [a-z]').hasMatch(text))
        'says a number twice: "$text"'
      else if (RegExp(r'\d\.\d{4,}').hasMatch(text))
        'shows a number that is not rounded: "$text"',
  ];

  /// What is wrong with the form for [plan], such as `relaxed-views`.
  List<String> formProblems(String plan) {
    final [pace, focus] = plan.split('-');
    final state = session.state;
    String? variable(Set<String> values) => state.entries
        .where((entry) => values.contains(_plain(entry.value)))
        .map((entry) => entry.key)
        .firstOrNull;
    final paceName = variable(const {'Relaxed', 'Full'});
    final focusName = variable(const {'Food', 'Views'});
    if (paceName == null || focusName == null) {
      return ['no form for the pace and the focus'];
    }
    return [
      if ('${_plain(state[paceName])}'.toLowerCase() != pace ||
          '${_plain(state[focusName])}'.toLowerCase() != focus)
        'the form does not start with the plan on the page',
      if (!elements.any((element) => element.typeName == 'Form'))
        'the choices are not in a Form',
      if (!elements.any((element) => messageOf(element) == 'Update my plan'))
        'no button that sends "Update my plan"',
    ];
  }

  static Object? _plain(Object? value) =>
      value is Map && value.containsKey('value') ? value['value'] : value;

  /// What a press on [button] sends to the model, if anything.
  String? messageOf(OpenUiElement button) {
    if (button.typeName != 'Button') return null;
    String? sent;
    final action = button.props.action('action');
    session.run(
      action,
      label: button.props.string('label') ?? '',
      emit: (event) {
        if (event.type == ActionEvent.continueConversation) {
          sent ??= event.humanFriendlyMessage;
        }
      },
    );
    return sent;
  }
}

/// The small mistakes in the page [text] that a reader does not see: an
/// argument of the wrong kind or one too many. The app drops it and draws the
/// widget as if it was not there.
List<String> pageSlips(String text) =>
    {...tripLibrary.parse(text).errors.where(_isSlip)}.toList();

bool _isSlip(String error) =>
    !error.contains('required') &&
    RegExp(r'^field ".*" expects|excess dropped').hasMatch(error);

/// How much of [answer] sits in runs of 12 tokens that [source] also has.
///
/// A token is a word, a number or one symbol. Short patterns of the language
/// are the same everywhere; 12 tokens in a row are not a coincidence.
double copiedShare(String source, String answer) {
  const run = 12;
  List<String> tokens(String text) => [
    for (final match in RegExp(r'[@$]?\w+|[^\w\s]').allMatches(text)) match[0]!,
  ];
  final known = tokens(source);
  final runs = {
    for (var i = 0; i + run <= known.length; i++)
      known.sublist(i, i + run).join(' '),
  };
  final said = tokens(answer);
  final copied = List.filled(said.length, false);
  for (var i = 0; i + run <= said.length; i++) {
    if (runs.contains(said.sublist(i, i + run).join(' '))) {
      copied.fillRange(i, i + run, true);
    }
  }
  return copied.where((token) => token).length / max(said.length, 1);
}
