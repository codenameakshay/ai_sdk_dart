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
    ..addAll({
      for (final view in [page, ...page.views]) ...[
        ...view.brokenTexts(),
        ..._elementProblems(view),
      ],
    })
    ..addAll(_controlProblems(page));
  final parts = key.split('/');
  final plan = switch (parts.elementAtOrNull(1)) {
    null || 'first' => 'relaxed-views',
    final name => name,
  };
  final isPlan = parts.first == 'plan' || parts.first == 'update';
  // The app can answer the button only with both choices beside it.
  if (isPlan ||
      parts.last == 'denied' ||
      page.messages.contains(_updateMessage)) {
    problems.addAll(page.formProblems(plan));
  }
  if (isPlan) {
    final (least, most) = plan.startsWith('full') ? (4, 7) : (2, 5);
    bool fits(_Page view) =>
        view.pins.length >= least && view.pins.length <= most;
    if (!fits(page)) {
      problems.add('${page.pins.length} pins on the first map');
    }
    if (!page.views.any(
      (view) => fits(view) && '${view.pins}' != '${page.pins}',
    )) {
      problems.add('no way to a map of the other day');
    }
  }
  if (parts.first == 'cost') {
    if (_otherPace(page, plan) case final words?) {
      problems.add('names the pace of another plan: "$words"');
    }
    problems.addAll(costProblems(text));
  }
  if (_missingPlan(page) case final words?) {
    problems.add('points to a plan that is not on the page: "$words"');
  }
  return problems;
}

/// The words of [page] that call [plan], such as `full-views`, by the other
/// pace, or null.
String? _otherPace(_Page page, String plan) {
  // "The full plan" is also the whole plan, so that needs the capital letter,
  // except next to "pace", which only names a setting.
  final isFull = plan.startsWith('full');
  final other = isFull ? '[Rr]elaxed' : 'Full';
  final pace = isFull ? '[Rr]elaxed' : '[Ff]ull';
  const sep = r'[^\w.!?\n]+';
  return _firstMatch(
    page.texts,
    RegExp(
      '^\\s*$other\\s*\$|'
      '\\b$other\\b(?:$sep[\\w-]+)?$sep(?:[Pp]lan|[Pp]ace|[Ii]tinerary)\\b|'
      '\\b$pace$sep[Pp]ace\\b|'
      '\\b$other$sep(?:(?:and|with)$sep)?(?:[Ff]ood|[Vv]iews)\\b|'
      '\\b[Pp]ace$sep(?:is$sep)?$pace\\b',
    ),
  );
}

/// The words of [page] that send a reader to a plan, when it shows no stops, or
/// null. "Change the plan below" is about the form, which is there.
String? _missingPlan(_Page page) {
  for (final view in [page, ...page.views]) {
    if (view.pins.isNotEmpty) return null;
    final shown = view.texts.join('|');
    if (_placeNames.where(shown.contains).length >= 3) return null;
  }
  const plan =
      r'(?:plan|itinerary|schedule|stops)\b'
      r"(?!(?:'s|’s)?\s+(?:cost|costs|price|prices|estimate|estimates|"
      r'budget|breakdown|form|options|settings|preferences|controls)\b)';
  const modifier =
      r'(?: (?!for\b|of\b|to\b|and\b|or\b|change\b|update\b|adjust\b|edit\b|'
      r'modify\b)[\w-]+)';
  return _firstMatch(
    page.texts,
    RegExp(
      r'\b(?:review|see|view|check|browse|explore|read|find|look at)'
      '$modifier{0,4} $plan[^.!?\\n]*\\b(?:below|here|on this page)\\b|'
      r'(?<!\b(?:for|of|to|change|update|adjust|edit|modify)'
      r' (?:[\w-]+ ){0,3})'
      '\\b$plan (?:is|are) (?:'
      r'(?:(?!not\b|no\b|never\b)[a-z]+ ){0,2}below|'
      r'(?:(?:still|already|currently) )?'
      r'(?:shown|listed|displayed|included|outlined|available|visible) here)\b|'
      r"\b(?:here(?:'s|’s| is| are)|below (?:is|are)) (?:your|the)"
      '$modifier{0,4} $plan',
      caseSensitive: false,
    ),
  );
}

String? _firstMatch(List<String> texts, RegExp words) =>
    texts.map((text) => words.firstMatch(text)?[0]).nonNulls.firstOrNull;

/// What the button of the form sends. The app has no answer to other messages.
const _updateMessage = 'Update my plan';

/// The app's own question, and words that anyone would write on such a page.
const _allowedWords = {'add it to my calendar', 'want to change the plan'};

/// Five or more words in a row that a reader sees and that the instructions have
/// too, or null.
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
      if (!_allowedWords.contains(phrase) && known.contains(' $phrase ')) {
        return phrase;
      }
    }
  }
  return null;
}

/// Widgets that show less than the model meant.
List<String> _elementProblems(_Page page) {
  final problems = <String>[];
  for (final element in page.elements) {
    // The models take the place of the width for the one of flex.
    if (element.props.number('width') case final width?
        when element.typeName == 'Box' && width < 40) {
      problems.add('a box that is $width pixels wide');
    }
    // A widget drops what it can't show, without an error.
    if (const {'items', 'rows', 'data', 'markers'}.any(
      (name) =>
          intelligentUi.components[element.typeName]!.props.containsKey(name) &&
          element.props.list(name).isEmpty,
    )) {
      problems.add('an empty ${element.typeName}');
    }
    if (element.typeName == 'List' &&
        element.props
            .list('items')
            .whereType<OpenUiElement>()
            .any((item) => item.typeName == 'MapMarker')) {
      problems.add('a List that does not show its MapMarker');
    }
  }
  for (final (lat, lng) in page.pins) {
    if (lat == null || lng == null) {
      problems.add('a pin without a position');
    } else if (!_places.contains((lat, lng))) {
      problems.add('a position that is not in the list: $lat, $lng');
    }
  }
  return problems;
}

/// The names in the list of places.
final _placeNames = [
  for (final match in RegExp(
    r'^(.+), \d+\.\d{4}, -\d+\.\d{4},',
    multiLine: true,
  ).allMatches(tripInstructions))
    match[1]!,
];

/// The positions in the list of places.
final _places = {
  for (final match in RegExp(
    r', (\d+\.\d{4}), (-\d+\.\d{4}),',
  ).allMatches(tripInstructions))
    (num.parse(match[1]!), num.parse(match[2]!)),
};

/// Controls that change nothing, and buttons that ask for something else.
List<String> _controlProblems(_Page page) {
  String shown(_Page page) => [...page.texts, ...page.amounts].join('|');
  final problems = {
    for (final message in page.messages)
      if (message != _updateMessage) 'a button that sends "$message"',
  };
  for (final element in page.elements) {
    final variable = element.props.binding('value')?.variable;
    if (variable == null) continue;
    final now = page.state[variable];
    // The form sends its two choices, so they need not change the page.
    if (const {'Relaxed', 'Full', 'Food', 'Views'}.contains(now)) continue;
    final others = page.choices(element);
    if (others.isNotEmpty &&
        others.every((other) => shown(other) == shown(page))) {
      problems.add('$variable changes nothing on the page');
    }
  }
  return problems.toList();
}

/// What is wrong with the sums of a cost page.
///
/// It moves the two numbers through all 30 combinations. At each of them the
/// largest amount is the total. It has to grow with both numbers, and the parts
/// in a table or a chart have to add up to it. A page that lists its parts in
/// another way passes if some of its amounts, always the same ones, add up.
List<String> costProblems(String text) {
  final start = _Page(text);
  Object as(String name, int value) =>
      start.state[name] is String ? '$value' : value;
  final twos = [
    for (final MapEntry(:key, :value) in start.state.entries)
      if (num.tryParse('$value') == 2 &&
          start.views.any((view) => '${view.state[key]}' != '$value'))
        key,
  ];
  // Without those that are calculated from another one, as in `$n = $nights`.
  final numbers = [
    for (final name in twos)
      if (twos.every(
        (other) =>
            other == name ||
            '${_Page(text, {other: as(other, 3)}).state[name]}' == '2',
      ))
        name,
  ];
  if (numbers.length != 2) {
    return ['not two controls that start at 2, but $numbers'];
  }
  if (!start.texts.join('|').toLowerCase().contains('estimate')) {
    return ['does not say that the prices are estimates'];
  }
  final reasons = <String>{};
  // Which of the two is the travellers does not show, so try both ways.
  for (final names in [numbers, numbers.reversed.toList()]) {
    final pages = <_Page>[];
    for (var people = 1; people <= 6; people++) {
      for (var nights = 1; nights <= 5; nights++) {
        final page = _Page(text, {
          names[0]: as(names[0], people),
          names[1]: as(names[1], nights),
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
  // An extra bed may cost nothing until a third person comes. A part that never
  // costs anything is a mistake.
  if (pages.every((page) => page.amounts.contains(0))) {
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
  _Page(this.text, [Map<String, Object?> initial = const {}])
    : session = OpenUiSession(intelligentUi, initialState: initial)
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

  final String text;
  final OpenUiSession session;
  final elements = <OpenUiElement>[];

  late final Map<String, Object?> state = session.state;

  /// The page after each choice that one control offers.
  late final List<_Page> views = [
    for (final element in elements) ...choices(element),
    for (final (_, after) in _presses) after,
  ];

  /// What the buttons of the page send to the model.
  late final List<String> messages = [
    for (final (message, _) in _presses) ?message,
  ];

  /// The positions of the pins on its maps.
  late final List<(num?, num?)> pins = [
    for (final element in elements)
      if (element.typeName == 'MapMarker')
        (element.props.number('lat'), element.props.number('lng')),
  ];

  /// The page with each other value of [control], or with its ends if it is a
  /// slider.
  List<_Page> choices(OpenUiElement control) {
    final variable = control.props.binding('value')?.variable;
    if (variable == null) return const [];
    return [
      for (final value in [
        for (final option in control.props.list('options'))
          option is Map ? option['value'] : option,
        control.props.number('min'),
        control.props.number('max'),
      ])
        if (value != null && value != state[variable])
          _choose(elements.indexOf(control), value),
    ];
  }

  _Page _choose(int index, Object value) {
    // Through the control, so that calculated values follow.
    final copy = _Page(text, state);
    copy.session
        .field('', copy.elements[index].props.binding('value'))
        .set(value);
    return _Page(text, copy.session.state);
  }

  /// What a press on each button sends, if anything, and the page after it.
  late final List<(String?, _Page)> _presses = [
    for (final (index, element) in elements.indexed)
      // Without an action, a Button sends its label.
      if (element.typeName == 'Button' ||
          element.props.action('action') != null)
        _press(index),
  ];

  (String?, _Page) _press(int index) {
    // A press can change the state, so it happens on a copy.
    final copy = _Page(text, state);
    final button = copy.elements[index];
    String? sent;
    copy.session.run(
      button.props.action('action'),
      label: button.props.string('label') ?? '',
      emit: (event) {
        if (event.type == ActionEvent.continueConversation) {
          sent ??= event.humanFriendlyMessage;
        }
      },
    );
    return (sent, _Page(text, copy.session.state));
  }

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
      r'(?:€|EUR)\s?(\d[\d,]*(?:\.\d+)?)|(\d[\d,]*(?:\.\d+)?)\s?(?:€|EUR|euros?\b)',
    ).allMatches(text))
      num.parse((match[1] ?? match[2])!.replaceAll(',', '')),
  ];

  /// What [value] in column [i] of [table] shows: text, or an element with text
  /// in it. The head of a column can name the euros for plain numbers below it.
  static String _cell(OpenUiElement table, int i, Object? value) {
    final text = value is OpenUiElement
        ? '${value.props['text'] ?? value.props['label'] ?? ''}'
        : '$value';
    final head = '${table.props.list('columns').elementAtOrNull(i)}';
    return RegExp('€|EUR', caseSensitive: false).hasMatch(head) &&
            num.tryParse(text.replaceAll(',', '')) != null
        ? '€$text'
        : text;
  }

  /// The columns of tables and the series of charts that hold amounts.
  List<List<num>> get partLists {
    final lists = <List<num>>[];
    for (final element in elements) {
      if (element.typeName == 'Table') {
        final rows = element.props.list('rows').whereType<List<Object?>>();
        final columns = rows.fold(0, (most, row) => max(most, row.length));
        for (var i = 0; i < columns; i++) {
          final column = [
            for (final row in rows)
              if (i < row.length) _euros(_cell(element, i, row[i])),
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
      if (element.typeName == 'Table')
        for (final row in element.props.list('rows').whereType<List<Object?>>())
          for (final (i, value) in row.indexed)
            if (_euros('$value').isEmpty) ..._euros(_cell(element, i, value)),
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
    String? variable(Set<String> values) => state.entries
        .where((entry) => values.contains(_plain(entry.value)))
        .map((entry) => entry.key)
        .firstOrNull;
    final paceName = variable(const {'Relaxed', 'Full'});
    final focusName = variable(const {'Food', 'Views'});
    if (paceName == null || focusName == null) {
      return ['no form for the pace and the focus'];
    }
    bool offers(String name, Set<String> words) => words.every(
      (word) =>
          [this, ...views].any((view) => _plain(view.state[name]) == word),
    );
    return [
      if (!offers(paceName, const {'Relaxed', 'Full'}) ||
          !offers(focusName, const {'Food', 'Views'}))
        'the form does not offer both choices',
      if ('${_plain(state[paceName])}'.toLowerCase() != pace ||
          '${_plain(state[focusName])}'.toLowerCase() != focus)
        'the form does not start with the plan on the page',
      if (!elements.any((element) => element.typeName == 'Form'))
        'the choices are not in a Form',
      if (!messages.contains(_updateMessage))
        'no button that sends "$_updateMessage"',
    ];
  }

  static Object? _plain(Object? value) =>
      value is Map && value.containsKey('value') ? value['value'] : value;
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
