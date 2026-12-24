import 'dart:io';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/readme_chat.dart';

/// "Your own cards for tools" in the README, for the chat of the root README.
final screen = AiChatScaffold.conversation(
  conversationController: chat,
  toolCallBuilder: (context, call, result) {
    if (call.toolName != 'bookTable') return null; // the default card
    if (result == null) return const Text('Booking …');
    if (result.isError) return const Text('Not booked');
    return Text(switch (result.output) {
      ToolResultOutputText(:final text) => text, // "Booked for 2."
      ToolResultOutputJson(:final value) => '$value', // a map or a list
      _ => 'Booked',
    });
  },
  approvalBuilder: (context, controller, request) => ToolApprovalCard(
    request: request,
    title: 'Book this table?',
    inputBuilder: (context, input) =>
        Text('For ${(input as Map)['guests']} guests'),
    onApprove: (reason) => controller.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: true,
      reason: reason,
    ),
    onDeny: (reason) => controller.addToolApprovalResponse(
      approvalId: request.approvalId,
      approved: false,
      reason: reason,
    ),
  ),
);

void main() {
  test('the README shows this sample', () {
    final root = Directory('packages').existsSync() ? '' : '../../';
    String plain(String text) => text.replaceAll(RegExp(r'[\s,]'), '');
    final folder = '${root}packages/ai_sdk_flutter_ui';
    final code = File('$folder/test/own_cards_test.dart').readAsStringSync();
    final sample = code.substring(
      code.indexOf('final screen'),
      code.indexOf('void main'),
    );
    expect(
      plain(File('$folder/README.md').readAsStringSync()),
      contains(plain('```dart\n$sample```')),
    );
  });

  testWidgets('shows its own question and its own card for the tool', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
    Future<void> tapAndWait(Finder finder) async {
      await tester.runAsync(() async {
        await tester.tap(finder);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(EditableText), 'A table');
    await tester.pump();
    await tapAndWait(find.byTooltip('Send message'));
    expect(find.text('Book this table?'), findsOneWidget);
    expect(find.text('For 2 guests'), findsOneWidget);
    await tapAndWait(find.text('Approve'));
    expect(find.text('Booked for 2.'), findsOneWidget);
    expect(find.text('bookTable'), findsNothing);
  });
}
