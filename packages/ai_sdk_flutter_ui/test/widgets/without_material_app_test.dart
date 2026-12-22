import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// An app with no MaterialApp or Scaffold, only what docs/material-ui.md tells
/// material_ui apps to add: a theme, the Material localizations and a
/// transparent [Material].
Widget _host(ThemeData theme, Widget child) => WidgetsApp(
  color: theme.colorScheme.primary,
  localizationsDelegates: const [
    DefaultMaterialLocalizations.delegate,
    DefaultWidgetsLocalizations.delegate,
  ],
  builder: (context, navigator) => Theme(data: theme, child: navigator!),
  onGenerateRoute: (_) => PageRouteBuilder<void>(
    pageBuilder: (_, _, _) =>
        Material(type: MaterialType.transparency, child: child),
  ),
);

void main() {
  final theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF00695C),
      brightness: Brightness.dark,
    ),
    textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 19)),
  );

  testWidgets('a chat works and takes its colors and text from the theme', (
    tester,
  ) async {
    final chat = ChatController();
    addTearDown(chat.dispose);
    final agent = textAgent('Sunny today');
    await tester.pumpWidget(
      _host(theme, AiChatScaffold(controller: chat, agent: agent)),
    );

    await tester.runAsync(() async {
      await chat.sendMessage(agent: agent, text: 'Weather?');
      await pumpUntil(() => chat.status == ChatStatus.ready);
    });
    await tester.pump();

    final answer = tester.widget<Text>(find.text('Sunny today')).style!;
    expect(answer.fontSize, 19);
    expect(answer.color, theme.colorScheme.onSurface);

    // The selection menu opens in the overlay, outside the chat's subtree.
    await tester.enterText(
      find.byKey(const ValueKey('chat-composer-field')),
      'Again',
    );
    await tester.longPress(find.text('Again'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
  });

  testWidgets('tool calls, sources, approvals, errors and suggestions work', (
    tester,
  ) async {
    const call = LanguageModelV4ToolCallPart(
      toolCallId: 'call',
      toolName: 'weather',
      input: {'city': 'Pune'},
    );
    await tester.pumpWidget(
      _host(
        theme,
        SingleChildScrollView(
          child: Column(
            children: [
              AssistantMessageView(
                message: const ModelMessage.parts(
                  role: ModelMessageRole.assistant,
                  parts: [
                    LanguageModelV4ReasoningPart(text: 'Thinking'),
                    call,
                    LanguageModelV4SourcePart(
                      id: 'source',
                      url: 'https://example.com',
                      title: 'Example',
                    ),
                  ],
                ),
                onSourceTap: (_) {},
              ),
              ToolApprovalCard(
                request: const LanguageModelV4ToolApprovalRequestPart(
                  approvalId: 'approval',
                  toolCall: call,
                ),
                onApprove: (_) {},
                onDeny: (_) {},
              ),
              ChatErrorView(error: 'Offline', onRetry: () {}, onDismiss: () {}),
              PromptSuggestions(suggestions: const ['Hi'], onSelected: (_) {}),
              const MessageActionsBar(copyText: 'Copy me'),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Hi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
