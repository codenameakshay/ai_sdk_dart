import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';

final controller = ChatController();
final model = MockLanguageModelV4(
  response: [
    mockText(
      'root = Col([Stars(4, "Old Town Inn"), Card([Row([Stars(9)])]), '
      'Stars("many"), Text("Good night")])',
    ),
  ],
);

/// The model reads this as `Stars(count: number, label?: string)`.
class Stars implements ComponentSpec {
  const Stars();

  @override
  String get typeName => 'Stars';

  @override
  String get description => 'A rating of 0 to 5 stars, for a hotel or a place';

  @override
  get props => {
    'count': S.number(),
    'label': S.string().optional(),
  };
}

final library = intelligentUi.extend(
  const LibraryExtension(addComponents: [ComponentAddition(Stars())]),
);
final instructions = library.systemPrompt(chatPromptFor(library));

final builders = composeBuilders([
  {
    'Stars': (context, node) {
      final count = (node.props.number('count') ?? 0).round().clamp(0, 5);
      final stars = '★' * count + '☆' * (5 - count);
      return Text(
        '$stars ${node.props.string('label') ?? ''}',
        semanticsLabel: '$count of 5 stars ${node.props.string('label') ?? ''}',
      );
    },
  },
], base: intelligentUiBuilders);

final answers = OpenUiChat(
  controller: controller,
  agent: ToolLoopAgent(model: model, instructions: instructions),
  library: library,
  builders: builders,
);
