import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_web/open_intelligent_ui_web.dart';

/// What a model would answer to "Make me a tap counter".
const answer = r'''
root = Card([Title("Tap counter"), HtmlView(page, 140, "Tap counter")])
page = "<button id='b' style='font-size:20px;padding:12px 24px'>Tap me</button><p id='n'>0 taps</p><script>let n=0;b.onclick=()=>{document.getElementById('n').textContent=++n+' taps'}</script>"
''';

final builders = composeBuilders([webBuilders]);

void main() => runApp(const ExampleApp());

/// Draws the answer with its HTML page in a web view. Run it on Android, iOS,
/// macOS or the web. It needs no model or key.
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
      appBar: AppBar(title: const Text('Open Intelligent UI web views')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: OpenUiView(session: _session, builders: builders),
      ),
    ),
  );
}
