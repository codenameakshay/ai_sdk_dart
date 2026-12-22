import 'dart:io';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:ai_sdk_openui/intelligent_ui.dart';

/// What a model would answer to "Split a 120 dollar bill".
const answer = r'''
root = Card([title, share, add])
$people = 3
title = Title("Split the bill")
share = Text("Each of " + $people + " pays " + @Format(120 / $people, "currency"))
add = Button("Add a person", @Set($people, $people + 1))
''';

/// Checks and runs an OpenUI Lang program. It needs no model and no key:
///
/// ```sh
/// dart run example/example.dart
/// ```
Future<void> main() async {
  // Send this to the model as its instructions.
  final prompt = intelligentUi.systemPrompt(chatPrompt);
  stdout.writeln('The system prompt has ${prompt.length} characters.');

  final report = intelligentUi.parse(answer);
  stdout.writeln(report.isClean ? 'The program is valid.' : report.errors);

  // While the model streams, call update with the full text so far.
  final session = OpenUiSession(intelligentUi)
    ..update(answer, streaming: false);
  List<OpenUiElement> parts() => session.root!.props.elements('children');
  stdout.writeln(parts()[1].props.string('text'));

  // Tapping the button runs its action, and the text follows the new state.
  final button = parts()[2].props;
  await session.run(
    button.action('action'),
    label: button.string('label')!,
    emit: (event) {},
  );
  stdout.writeln(parts()[1].props.string('text'));
  session.dispose();
}
