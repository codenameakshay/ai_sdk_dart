import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui/chat.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart'
    show ValidationPolicy;

void main() {
  testWidgets('a button in a chat does nothing that the policy refuses', (
    tester,
  ) async {
    for (final (policy, sent) in [
      (const ValidationPolicy(allowedActions: {'Set'}), 0),
      (const ValidationPolicy(allowedActions: {'ToAssistant'}), 1),
      (const ValidationPolicy(), 1),
    ]) {
      final turns = <String>[];
      final controller = ChatController(
        initialMessages: const [
          ModelMessage(
            role: ModelMessageRole.assistant,
            content: 'root = Col([Button("Go", @ToAssistant("Hi"))])',
          ),
        ],
      );
      final chat = OpenUiChat(
        controller: controller,
        send: (text) async => turns.add(text),
        policy: policy,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatMessageList(
              key: UniqueKey(),
              controller: controller,
              chatMessageBuilder: chat.buildMessage,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(turns, hasLength(sent), reason: '${policy.allowedActions}');
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
      controller.dispose();
    }
  });
}
