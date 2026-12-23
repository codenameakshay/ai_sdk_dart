import 'package:showcase_server/answer_checks.dart';
import 'package:showcase_server/prompt.dart';
import 'package:test/test.dart';

const _cost = r'''root = Col([title, people, nights, table, total])
$people = 2
$nights = 2
title = Title("My estimate", "xl")
people = Slider($people, 1, 6, 1, "People")
nights = Slider($nights, 1, 5, 1, "Nights")
room = 70 * $nights * $people
food = 70 * $nights * $people
bus = 9 * $people
table = Table(["Part", "Euros"], [["Room", @Format(room, "currency", 0, "EUR")], ["Food", @Format(food, "currency", 0, "EUR")], ["Bus", @Format(bus, "currency", 0, "EUR")]])
total = Text("Total " + @Format(room + food + bus, "currency", 0, "EUR"))''';

const _plan = r'''root = Col([title, day, map, list, form])
$day = "Saturday"
$pace = "Relaxed"
$focus = "Views"
title = Title("Porto", "xl")
day = SegmentedControl($day, ["Saturday", "Sunday"])
shown = @Filter(stops, "day", "==", $day)
map = Map(@Each(shown, "s", MapMarker(s.name, s.lat, s.lng)))
list = List(@Each(shown, "s", ListItem(s.name)))
form = Form([RadioGroup($pace, ["Relaxed", "Full"]), RadioGroup($focus, ["Food", "Views"]), Button("Update my plan", @ToAssistant("Update my plan"))])
stops = [{day: "Saturday", name: "Bridge", lat: 41.1398, lng: -8.6094}, {day: "Saturday", name: "Tower", lat: 41.1457, lng: -8.6146}, {day: "Sunday", name: "Lawn", lat: 41.1376, lng: -8.6087}]''';

void main() {
  test('a cost page and a plan without mistakes pass', () {
    expect(pageProblems('cost/first', _cost), isEmpty);
    expect(pageProblems('plan', _plan), isEmpty);
  });

  final broken = <String, (String, String, String)>{
    'text before the program': (
      'cost/first',
      'Here is your estimate.\n\n$_cost',
      'text before the program',
    ),
    'a total that leaves a part out': (
      'cost/first',
      _cost.replaceFirst('room + food + bus', 'room + food'),
      'do not add up',
    ),
    'a total that ignores the nights': (
      'cost/first',
      _cost.replaceAll(r'70 * $nights', '70 * 2'),
      'does not grow',
    ),
    'prices that are not called estimates': (
      'cost/first',
      _cost.replaceFirst('My estimate', 'Price'),
      'estimates',
    ),
    'a computed value written as state': (
      'cost/first',
      _cost.replaceFirst(
        'total = Text("Total " + @Format(room + food + bus, "currency", 0, "EUR"))',
        r'$sum = room + food + bus'
            '\n'
            r'total = Text("Total €" + $sum)',
      ),
      'shows',
    ),
    'a part that costs nothing': (
      'cost/first',
      _cost.replaceFirst(r'9 * $people', r'9 * @Max($people, 1)'),
      'costs nothing',
    ),
    'a number that is not rounded': (
      'cost/first',
      _cost.replaceFirst('"Total "', r'100 / 3 + "% " + "Total "'),
      'not rounded',
    ),
    'a box without room': (
      'cost/first',
      _cost.replaceFirst(
        r'Slider($people, 1, 6, 1, "People")',
        r'Box([Slider($people, 1, 6, 1, "People")], "col", 2, 0, null, null, false, 1)',
      ),
      '1 pixels wide',
    ),
    'a number said twice': (
      'cost/first',
      _cost.replaceFirst(
        '"Total "',
        r'$nights + " " + @Plural($nights, "night") + " "',
      ),
      'a number twice',
    ),
    'a switch that changes nothing': (
      'plan',
      _plan.replaceFirst(r'"==", $day', '"==", "Saturday"'),
      'changes nothing',
    ),
    'a position that nobody checked': (
      'plan',
      _plan.replaceFirst('41.1398', '41.1544'),
      'not in the list',
    ),
    'a pin without a position': (
      'plan',
      _plan.replaceFirst(', lat: 41.1398, lng: -8.6094', ''),
      'a pin without a position',
    ),
    'a list that drops its checkboxes': (
      'plan',
      _plan.replaceFirst('ListItem(s.name)', r'Checkbox($done, s.name)'),
      'does not show its Checkbox',
    ),
    'a form with another plan': (
      'plan',
      _plan.replaceFirst('"Views"\n', '"Food"\n'),
      'does not start with the plan',
    ),
    'a button that the app has no answer for': (
      'plan',
      _plan.replaceFirst('@ToAssistant("Update', '@ToAssistant("Please update'),
      'a button that sends',
    ),
    'words of the instructions': (
      'plan',
      _plan.replaceFirst(
        '"Porto"',
        '"Many pins are hard to read, so one day at a time"',
      ),
      'words of the instructions',
    ),
    'a repeated example': (
      'plan',
      '$_plan\n${languageExamples.split('\n').lastWhere((l) => l.startsWith('lines = '))}\n'
          '${languageExamples.split('\n').lastWhere((l) => l.startsWith('stepper = '))}',
      'repeats an example',
    ),
  };
  for (final MapEntry(key: what, value: (key, text, problem))
      in broken.entries) {
    test('refuses $what', () {
      expect(pageProblems(key, text).join('\n'), contains(problem));
    });
  }

  test('a dropped argument is a slip, not a problem', () {
    final page = _cost.replaceFirst('table, total])', 'table, total], "lg")');
    expect(pageProblems('cost/first', page), isEmpty);
    expect(pageSlips(page), hasLength(1));
  });
}
