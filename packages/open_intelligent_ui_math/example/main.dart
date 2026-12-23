import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_math/open_intelligent_ui_math.dart';

/// What a model would answer to "How do I solve a quadratic equation?".
const answer = r'''
root = Card([Title("The quadratic formula"), intro, formula, note])
intro = Text(["It solves ", Math("ax^2 + bx + c = 0", true), " for any ", Math("a \\neq 0", true), "."])
formula = Math("x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}")
note = Text("Two answers come from the plus and the minus sign.", "sm", "muted")
''';

final builders = composeBuilders([mathBuilders]);

void main() => runApp(const ExampleApp());

/// Draws the answer with its formulas. It needs no model, key or network.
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
      appBar: AppBar(title: const Text('Open Intelligent UI math')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: OpenUiView(session: _session, builders: builders),
      ),
    ),
  );
}
