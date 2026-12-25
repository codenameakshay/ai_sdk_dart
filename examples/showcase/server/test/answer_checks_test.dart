import 'package:showcase_server/answer_checks.dart';
import 'package:showcase_server/prompt.dart';
import 'package:test/test.dart';

import 'good_pages.dart';

/// The answer to a No, whose test adds a `note` and an `extra`.
const _deniedPage = r'''
root = Col([title, note, extra, form])
title = Title("Calendar unchanged")
$pace = "Relaxed"
$focus = "Views"
form = Form([SegmentedControl($pace, ["Relaxed", "Full"]), SegmentedControl($focus, ["Food", "Views"]), Button("Update my plan", @ToAssistant("Update my plan"))])''';

void main() {
  test('a cost page and a plan without mistakes pass', () {
    expect(pageProblems('cost/first', costPage), isEmpty);
    expect(pageProblems('plan', planPage), isEmpty);
  });

  final good = <String, (String, String)>{
    'a part that is free for two people': (
      'cost/first',
      costPage
          .replaceFirst(
            'bus =',
            r'bed = 25 * $nights * ($people > 2 ? $people - 2 : 0)'
                '\nbus =',
          )
          .replaceFirst(
            '["Bus",',
            '["Extra bed", @Format(bed, "currency", 0, "EUR")], ["Bus",',
          )
          .replaceFirst('food + bus', 'food + bus + bed'),
    ),
    'a total written as a state variable': (
      'cost/first',
      costPage.replaceFirst(
        'total = Text("Total " + @Format(room + food + bus, "currency", 0, "EUR"))',
        r'$sum = room + food + bus'
            '\n'
            r'total = Text("Total €" + $sum)',
      ),
    ),
    'the stops of the day in a state variable': (
      'plan',
      planPage
          .replaceFirst('shown = @Filter', r'$shown = @Filter')
          .replaceAll('@Each(shown', r'@Each($shown'),
    ),
    'a number calculated from a control': (
      'cost/first',
      costPage.replaceFirst(
        'total])',
        r'total, Text("For " + $n + " nights")])'
            '\n'
            r'$n = $nights',
      ),
    ),
    'checkboxes in a list': (
      'plan',
      planPage.replaceFirst('ListItem(s.name)', r'Checkbox($done, s.name)'),
    ),
    'plain numbers below a column head with euros': (
      'cost/first',
      costPage.replaceAllMapped(
        RegExp(r'@Format\((room|food|bus), "currency", 0, "EUR"\)'),
        (match) => '@Format(${match[1]}, "number", 0)',
      ),
    ),
    'a euro sign before a comma': (
      'cost/first',
      costPage.replaceFirst('My estimate', 'My estimate in €, for two'),
    ),
    'buttons in place of a slider': (
      'cost/first',
      costPage.replaceFirst(
        r'Slider($people, 1, 6, 1, "People")',
        r'Row([Button("Fewer", @Set($people, $people - 1)), Button("More", @Set($people, $people + 1))])',
      ),
    ),
    'a position without its last zero': (
      'plan',
      planPage.replaceFirst('41.1457, lng: -8.6146', '41.143, lng: -8.6147'),
    ),
    'the pace of its own plan': (
      'cost/relaxed-food',
      costPage.replaceFirst(
        'My estimate',
        'My estimate for the full weekend, for the Relaxed food plan',
      ),
    ),
    'the other pace word across a sentence boundary': (
      'cost/first',
      costPage.replaceFirst(
        'My estimate',
        'My estimate. Travel at your own pace. Full breakdown below',
      ),
    ),
    'relaxed before a new sentence about the plan': (
      'cost/full-views',
      costPage.replaceFirst(
        'My estimate',
        'My estimate. Keep meals relaxed. Your plan covers two nights',
      ),
    ),
    'a cost page that points to the cost of the plan below': (
      'cost/first',
      costPage.replaceFirst(
        'My estimate',
        'My estimate. See the estimated cost of your plan below. '
            'The cost of your plan is shown below. Here is your plan cost',
      ),
    ),
    'a denied page that points to the form or plan options below': (
      'calendar/first/denied',
      '$_deniedPage\nnote = Text("See the form to update your plan below. '
          'The form for your plan is below. Review your plan options below.")\n'
          'extra = Text("Here are your plan options. Your plan is not shown below.")',
    ),
    'a plan below that is there': (
      'calendar/first/denied',
      planPage.replaceFirst('"Porto"', '"You can review your plan below"'),
    ),
    'a plan below as a list without a map': (
      'calendar/first/denied',
      '$_deniedPage\nnote = Text("You can review your plan below")\n'
          'extra = List([ListItem("Ribeira Square"), ListItem("Bolhão Market"), '
          'ListItem("Dom Luís I Bridge")])',
    ),
    'a change of the plan with the form below': (
      'calendar/first/denied',
      '$_deniedPage\nnote = Text("You can change the plan below.")\n'
          'extra = Text("Here is the form for your plan")',
    ),
    'buttons in place of the choices': (
      'plan',
      planPage
          .replaceFirst(
            r'RadioGroup($pace, ["Relaxed", "Full"])',
            r'Button("Relaxed", @Set($pace, "Relaxed")), Button("Full", @Set($pace, "Full"))',
          )
          .replaceFirst(
            r'SegmentedControl($day, ["Saturday", "Sunday"])',
            r'Button("Sunday", @Set($day, "Sunday"))',
          ),
    ),
    'ordinary words that the instructions have too': (
      'plan',
      planPage.replaceFirst('"Porto"', '"Do you want to change the plan?"'),
    ),
    'the question about the calendar': (
      'calendar/first/denied',
      planPage.replaceFirst('"Porto"', '"Later, use Add it to my calendar"'),
    ),
  };
  for (final MapEntry(key: what, value: (key, text)) in good.entries) {
    test('accepts $what', () => expect(pageProblems(key, text), isEmpty));
  }

  final broken = <String, (String, String, String)>{
    'a cost page that calls a full plan relaxed': (
      'cost/full-views',
      costPage.replaceFirst('My estimate', 'My estimate for the Relaxed plan'),
      'the pace of another plan: "Relaxed plan"',
    ),
    'a cost page that calls a full plan Relaxed Plan in title case': (
      'cost/full-views',
      costPage.replaceFirst('My estimate', 'My estimate: Relaxed Plan'),
      'the pace of another plan: "Relaxed Plan"',
    ),
    'a cost page that calls a full plan a relaxed itinerary': (
      'cost/full-views',
      costPage.replaceFirst(
        'My estimate',
        'My estimate for the relaxed itinerary',
      ),
      'the pace of another plan: "relaxed itinerary"',
    ),
    'a cost page that pairs Relaxed with views': (
      'cost/full-views',
      costPage.replaceFirst('My estimate', 'My estimate, Relaxed with views'),
      'the pace of another plan: "Relaxed with views"',
    ),
    'a cost page with a standalone Relaxed badge': (
      'cost/full-views',
      costPage.replaceFirst('total])', 'total, Badge("Relaxed")])'),
      'the pace of another plan: "Relaxed"',
    ),
    'a cost page that calls a relaxed plan full': (
      'cost/first',
      costPage.replaceFirst('My estimate', 'My estimate. Pace: Full'),
      'the pace of another plan: "Pace: Full"',
    ),
    'a cost page that calls a relaxed plan full pace in lowercase': (
      'cost/first',
      costPage.replaceFirst('My estimate', 'My estimate for the full pace'),
      'the pace of another plan: "full pace"',
    ),
    'a cost page that says Pace: full in lowercase': (
      'cost/first',
      costPage.replaceFirst('My estimate', 'My estimate. Pace: full'),
      'the pace of another plan: "Pace: full"',
    ),
    for (final (start, words) in [
      ('You can still ', 'review your weekend plan below'),
      ('You can ', 'review your weekend plan here'),
      ('', 'Here is your current food-focused itinerary'),
      ('', "Here's your current itinerary"),
      ('', 'Below is your weekend plan'),
      ('Your ', 'plan is shown below'),
      ('Your ', 'plan is still shown below'),
      ('Your ', 'stops are listed here'),
    ])
      'a page without stops that says "$words"': (
        'calendar/first/denied',
        '$_deniedPage\nnote = Text("Nothing was added. $start$words.")\n'
            'extra = Text("Porto")',
        'a plan that is not on the page: "$words"',
      ),
    'text before the program': (
      'cost/first',
      'Here is your estimate.\n\n$costPage',
      'text before the program',
    ),
    'a total that leaves a part out': (
      'cost/first',
      costPage.replaceFirst('room + food + bus', 'room + food'),
      'do not add up',
    ),
    'a total that ignores the nights': (
      'cost/first',
      costPage.replaceAll(r'70 * $nights', '70 * 2'),
      'does not grow',
    ),
    'prices that are not called estimates': (
      'cost/first',
      costPage.replaceFirst('My estimate', 'Price'),
      'estimates',
    ),
    'estimates that only the program mentions': (
      'cost/first',
      costPage
          .replaceFirst('My estimate', 'Price')
          .replaceAll('room', 'estimate'),
      'estimates',
    ),
    'a number of people that nobody can change': (
      'cost/first',
      costPage.replaceFirst('title, people,', 'title,'),
      'not two controls',
    ),
    'a cost page with the button of the plan': (
      'cost/first',
      costPage.replaceFirst('total])', 'total, Button("Update my plan")])'),
      'no form for the pace',
    ),
    'a part that costs nothing': (
      'cost/first',
      costPage.replaceFirst(r'9 * $people', r'0 * $people'),
      'costs nothing',
    ),
    'a number that is not rounded': (
      'cost/first',
      costPage.replaceFirst('"Total "', r'100 / 3 + "% " + "Total "'),
      'not rounded',
    ),
    'a box without room': (
      'cost/first',
      costPage.replaceFirst(
        r'Slider($people, 1, 6, 1, "People")',
        r'Box([Slider($people, 1, 6, 1, "People")], "col", 2, 0, null, null, false, 1)',
      ),
      '1 pixels wide',
    ),
    'a number said twice': (
      'cost/first',
      costPage.replaceFirst(
        '"Total "',
        r'$nights + " " + @Plural($nights, "night") + " "',
      ),
      'a number twice',
    ),
    'a switch that changes nothing': (
      'plan',
      planPage.replaceFirst(r'"==", $day', '"==", "Saturday"'),
      'changes nothing',
    ),
    'a position that nobody checked': (
      'plan',
      planPage.replaceFirst('41.1398', '41.1544'),
      'not in the list',
    ),
    'a position of the other day that nobody checked': (
      'plan',
      planPage.replaceFirst(
        'lat: 41.1376, lng: -8.6087',
        'lng: -8.7, lat: 41.2',
      ),
      'not in the list: 41.2, -8.7',
    ),
    'a day without stops': (
      'plan',
      planPage.replaceAll('day: "Sunday"', 'day: "Sun"'),
      'no way to a map of the other day',
    ),
    'a map that stays on the first day': (
      'plan',
      planPage.replaceFirst(
        '@Each(shown, "s", MapMarker',
        '@Each(@Filter(stops, "day", "==", "Saturday"), "s", MapMarker',
      ),
      'no way to a map of the other day',
    ),
    'a choice that the app does not know': (
      'plan',
      planPage.replaceFirst('["Relaxed", "Full"]', '["Relaxed", "Packed"]'),
      'does not offer both choices',
    ),
    'a pin without a position': (
      'plan',
      planPage.replaceFirst(', lat: 41.1398, lng: -8.6094', ''),
      'a pin without a position',
    ),
    'a list of pins, which draws nothing': (
      'plan',
      planPage.replaceFirst(
        'ListItem(s.name)',
        'MapMarker(s.name, s.lat, s.lng)',
      ),
      'does not show its MapMarker',
    ),
    'a form with another plan': (
      'plan',
      planPage.replaceFirst('"Views"\n', '"Food"\n'),
      'does not start with the plan',
    ),
    'a button that the app has no answer for': (
      'plan',
      planPage.replaceFirst(
        '@ToAssistant("Update',
        '@ToAssistant("Please update',
      ),
      'a button that sends',
    ),
    'a card that the app has no answer for': (
      'plan',
      planPage.replaceFirst(
        'list, form]',
        'list, form, Pressable([Text("More")], @ToAssistant("Tell me more"))]',
      ),
      'a button that sends "Tell me more"',
    ),
    'words of the instructions': (
      'plan',
      planPage.replaceFirst(
        '"Porto"',
        '"Many pins are hard to read, so one day at a time"',
      ),
      'words of the instructions',
    ),
    'a repeated example': (
      'plan',
      '$planPage\n${languageExamples.split('\n').lastWhere((l) => l.startsWith('lines = '))}\n'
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
    final page = costPage.replaceFirst(
      'table, total])',
      'table, total], "lg")',
    );
    expect(pageProblems('cost/first', page), isEmpty);
    expect(pageSlips(page), hasLength(1));
  });
}
