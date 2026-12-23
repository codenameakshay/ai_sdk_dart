import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

import '../support/pump.dart';

/// Every node below [node] that says something, in reading order.
List<SemanticsData> _read(SemanticsNode node) => [
  if (node.getSemanticsData() case final data
      when '${data.label}${data.tooltip}'.isNotEmpty)
    data,
  for (final child in node.debugListChildrenInOrder(
    DebugSemanticsDumpOrder.traversalOrder,
  ))
    ..._read(child),
];

Future<List<SemanticsData>> _map(WidgetTester tester, String markers) async {
  await pumpProgram(
    tester,
    'root = Map([$markers], false, \$stop)\n\$stop = "Museum"',
    services: const OpenUiServices(mapTiles: null),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return _read(tester.getSemantics(find.bySemanticsLabel(RegExp('^Map'))));
}

void main() {
  testWidgets('a screen reader hears the pins of a map with their numbers, in '
      'the order of the day', (tester) async {
    final handle = tester.ensureSemantics();
    // From the south to the north of the map and back, with one emoji.
    final nodes = await _map(
      tester,
      'MapMarker("Tower", 48.8584, 2.2945), '
      'MapMarker("Museum", 48.8606, 2.3376), '
      'MapMarker("Church", 48.8530, 2.3499, "Sights", "⛪"), '
      'MapMarker("Hill", 48.8867, 2.3431), '
      'MapMarker("Garden", 48.8462, 2.3372)',
    );
    const pins = ['1, Tower', '2, Museum', 'Church', '4, Hill', '5, Garden'];
    final labels = nodes.map((node) => node.label).toList();
    expect(labels.where(pins.contains), pins);
    // One after the other, with no button of the map between them.
    final first = labels.indexOf(pins.first);
    expect(labels.sublist(first, first + pins.length), pins);
    for (final button in ['Show every place', 'About this map', 'Expand']) {
      expect(labels.where((label) => label == button), hasLength(1));
    }
    handle.dispose();
  });

  testWidgets('a screen reader reads the buttons at the top of a map with a '
      'filter from one side to the other', (tester) async {
    final handle = tester.ensureSemantics();
    final nodes = await _map(
      tester,
      'MapMarker("Tower", 48.8584, 2.2945, "Sights"), '
      'MapMarker("Museum", 48.8606, 2.3376, "Art")',
    );
    const buttons = [
      'Filter places',
      'Show every place',
      'About this map',
      'Expand',
    ];
    expect(nodes.map((node) => node.label).where(buttons.contains), buttons);
    handle.dispose();
  });

  testWidgets('no part of a map has the tooltip of one of its buttons', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final nodes = await _map(tester, 'MapMarker("Museum", 48.8606, 2.3376)');
    expect(nodes.first.label, 'Map');
    expect(nodes.map((node) => node.tooltip), everyElement(isEmpty));
    // It still shows for a mouse.
    expect(findTooltip('Show every place'), findsOneWidget);
    handle.dispose();
  });
}
