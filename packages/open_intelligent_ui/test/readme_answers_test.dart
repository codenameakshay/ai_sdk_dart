import 'dart:io';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/readme_answers.dart';

/// The chat of the root README after "Answers as widgets".
void main() {
  test('the README shows this program', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String path) =>
        File('$root$path').readAsStringSync().replaceAll(RegExp(r'[\s,]'), '');
    final app = plain(
      'packages/open_intelligent_ui/test/support/readme_answers.dart',
    );
    final page = File('${root}README.md').readAsStringSync();
    final sample = RegExp(r'```dart\n(.*?)```', dotAll: true)
        .allMatches(page.substring(page.indexOf('## Answers as widgets')))
        .first[1]!;
    for (final part in sample.split(RegExp(r'\n\n'))) {
      expect(app, contains(part.replaceAll(RegExp(r'[\s,]'), '')));
    }
    expect(app, contains('chatMessageBuilder:answers.buildMessage'));
  });

  testWidgets('a slider asks no model, and a button sends its label and the '
      'values of the page', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.enterText(find.byType(EditableText), 'A hotel, please');
    await tester.pump();
    Future<void> tapAndWait(Finder finder) async {
      await tester.runAsync(() async {
        await tester.tap(finder);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
    }

    await tapAndWait(find.byTooltip('Send message'));
    expect(find.text('Where to stay'), findsOneWidget);
    expect(model.streamCalls, hasLength(1));
    expect(
      model.streamCalls.single.prompt.system,
      contains('Slider'),
      reason: 'the instructions teach the language',
    );

    await tester.tapAt(tester.getCenter(find.byType(Slider)));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(model.streamCalls, hasLength(1));

    await tapAndWait(find.text('Book the hotel'));
    expect(model.streamCalls, hasLength(2));
    final sent = model.streamCalls.last.prompt.messages.last.content
        .whereType<LanguageModelV4TextPart>()
        .single
        .text;
    printOnFailure(sent);
    expect(sent, contains('Book the hotel'));
    expect(sent, contains(r'"$nights":4'));
  });
}
