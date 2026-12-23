import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';

/// What a model would answer to "How did my shop do?".
const answer = r'''
root = Card([head, chart, goal, total])
$goal = 40
head = Row([Title("Coffee shop sales"), Spacer(), Badge("Up 35%", "success")])
chart = Chart("bar", sales, "month", ["cups"])
sales = [{month: "Jan", cups: 820}, {month: "Feb", cups: 940}, {month: "Mar", cups: 1105}]
goal = Slider($goal, 10, 100, 5, "Daily goal", " cups")
total = Text("That is **" + $goal * 30 + " cups** in a month.")
''';

void main() => runApp(const ExampleApp());

/// Draws the answer as Flutter widgets. It needs no model, key or network.
class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  // While the model streams, call update with the full text so far.
  final _session = OpenUiSession(intelligentUiFor(openUiCoreBuilders))
    ..update(answer, streaming: false);

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Open Intelligent UI')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: OpenUiView(session: _session, builders: openUiCoreBuilders),
      ),
    ),
  );
}
