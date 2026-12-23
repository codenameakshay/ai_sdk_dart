import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_maps/open_intelligent_ui_maps.dart';

/// What a model would answer to "Plan a morning walk in Lisbon".
const answer = r'''
root = Card([Title("A morning in Lisbon"), Map(stops, true, $stop), Text("Next stop: **" + $stop + "**")])
$stop = "Castle"
stops = [MapMarker("Castle", 38.7139, -9.1335), MapMarker("Cathedral", 38.7098, -9.1326), MapMarker("Main square", 38.7075, -9.1364)]
''';

final builders = composeBuilders([mapBuilders]);

void main() => runApp(const ExampleApp());

/// Draws the answer with a map. It needs no model or key.
class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final _session = OpenUiSession(intelligentUiFor(builders))
    ..update(answer, streaming: false);

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Open Intelligent UI maps')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        // Loads street tiles from Esri. Remove the scope to draw only the
        // markers and the route, with no network.
        child: OpenUiScope(
          services: const OpenUiServices(mapTiles: esriStreetTiles),
          child: OpenUiView(session: _session, builders: builders),
        ),
      ),
    ),
  );
}
