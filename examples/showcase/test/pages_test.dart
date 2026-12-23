import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_chat/open_intelligent_ui_chat.dart';
import 'package:open_intelligent_ui_core/lucide.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/theme.dart';
import 'package:showcase/trips.dart';

import 'support.dart';

void main() {
  for (final (window, size) in [
    ('a small phone', const Size(320, 568)),
    ('a phone', const Size(390, 844)),
    ('a laptop', const Size(1280, 800)),
  ]) {
    for (final model in TripModel.values) {
      testWidgets('every recorded page of ${model.label} fits $window', (
        tester,
      ) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final broken = <String>[];
        for (final key in recordings[model]!.keys) {
          final text = recordedText(model, key);
          if (text.isEmpty) continue;
          final answers = OpenUiAnswers(library: intelligentUi)
            ..update(key, text, streaming: false);
          await tester.pumpWidget(
            MaterialApp(
              theme: lightTheme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: OpenUiAnswerView(
                    key: ValueKey(key),
                    answers: answers,
                    id: key,
                    builders: pageBuilders,
                    fallbackServices: pageServices,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          if (tester.takeException() case final error?) {
            broken.add('$key: ${'$error'.split('\n').first}');
          }
          // A model can write the name of an icon where the page shows text.
          for (final text in tester.widgetList<Text>(find.byType(Text))) {
            final word = text.data ?? '';
            if (word == word.toLowerCase() &&
                lucideIconResolver(word, 16, Colors.black, 2) != null) {
              broken.add('$key: shows the icon name "$word" as text');
            }
          }
          await tester.pumpWidget(const SizedBox());
          answers.dispose();
        }
        expect(broken, isEmpty);
      });
    }
  }
}
