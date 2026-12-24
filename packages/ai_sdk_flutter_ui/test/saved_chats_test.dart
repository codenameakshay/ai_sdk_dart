import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/saved_chats.dart';

/// The program of "Save and restore chats" in the README.
void main() {
  setUp(saved.clear);

  test('the README shows this program', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    final folder = '${root}packages/ai_sdk_flutter_ui';
    final app = File('$folder/test/support/saved_chats.dart');
    expect(
      plain(File('$folder/README.md').readAsStringSync()),
      contains(plain('```dart\n${app.readAsStringSync()}```')),
    );
  });

  testWidgets('keeps several chats, also after the page is opened again', (
    tester,
  ) async {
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

    Future<void> choose(String title) async {
      await tapAndWait(find.byTooltip('Open navigation menu'));
      await tapAndWait(find.widgetWithText(ListTile, title));
    }

    await tester.pumpWidget(const MaterialApp(home: ChatsPage()));
    await send('First question');
    await choose('New chat');
    expect(find.text('First question'), findsNothing);
    await send('Second question');
    await choose('chat-1');
    expect(find.text('First question'), findsOneWidget);
    expect(find.text('Hello from a mock.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const MaterialApp(home: ChatsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Second question'), findsOneWidget);
    await send('Third question');
    expect(find.text('Third question'), findsOneWidget);
    expect(saved.keys, ['chat-1', 'chat-2']);
    expect(saved['chat-2'], contains('Third question'));
  });

  test('saves an answer that still runs as stopped', () async {
    final statuses = <String>[];
    final chat = open('chat-1');
    final done = chat.send('Question');
    final sub = chat.changes.listen((_) {
      statuses.add(chat.conversation.messages.last.status.name);
      expect(saved['chat-1'], isNot(contains('"status":"streaming"')));
    });
    await done;
    await sub.cancel();
    await chat.dispose();
    expect(statuses, contains('streaming'));
    expect(saved['chat-1'], contains('Hello from a mock.'));
  });
}
