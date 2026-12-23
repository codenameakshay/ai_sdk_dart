import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

const answer = r'''
root = Col([Title("Where to stay"), nights, chart])
$nights = 2
nights = Slider($nights, 1, 7, 1, "Nights")
chart = Chart("bar", rows, "place", ["cost"], "currency", "EUR")
rows = [
  {place: "Hostel", cost: 30 * $nights},
  {place: "Hotel", cost: 95 * $nights}
]
''';

final session = OpenUiSession(intelligentUi)..update(answer, streaming: false);

void main() => runApp(
  MaterialApp(
    home: Scaffold(
      body: OpenUiView(session: session, builders: intelligentUiBuilders),
    ),
  ),
);
