import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/readme_chat.dart';

/// The chat of "Build a Flutter chat" in the root README.
void main() {
  test('the README shows this program', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    final app = File(
      '${root}packages/ai_sdk_flutter_ui/test/support/readme_chat.dart',
    ).readAsStringSync();
    final page = File('${root}README.md').readAsStringSync();
    expect(plain(page), contains(plain('```dart\n$app```')));
  });

  testWidgets('asks before the tool runs, and keeps its card in the chat', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    expect(find.text('Ask for a table for two.'), findsOneWidget);
    Future<void> tapAndWait(Finder finder) async {
      await tester.runAsync(() async {
        await tester.tap(finder);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    Future<void> send(String text) async {
      await tester.enterText(find.byType(EditableText), text);
      await tester.pump();
      await tapAndWait(find.byTooltip('Send message'));
    }

    await send('A table, please');
    expect(find.text('Booked for 2.'), findsNothing);
    await tapAndWait(find.text('Approve'));
    expect(find.text('Booked for 2.'), findsOneWidget);
    await send('Another one');
    expect(find.text('Booked for 2.'), findsOneWidget);
    await tapAndWait(find.text('Approve'));
    expect(find.text('Booked for 2.'), findsNWidgets(2));
    expect(find.textContaining('I am a mock'), findsNWidgets(2));
  });
}
