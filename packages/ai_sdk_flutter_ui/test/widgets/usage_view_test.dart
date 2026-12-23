import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('UsageView', () {
    testWidgets('renders input and output token counts', (tester) async {
      // Build the usage at runtime so the UsageView construction is non-const.
      final usage = LanguageModelV4Usage(
        inputTokens: const LanguageModelV4InputTokenUsage(total: 10),
        outputTokens: const LanguageModelV4OutputTokenUsage(total: 20),
      );
      await tester.pumpWidget(_wrap(UsageView(usage: usage)));

      expect(find.textContaining('Input'), findsOneWidget);
      expect(find.textContaining('10'), findsOneWidget);
      expect(find.textContaining('Output'), findsOneWidget);
      expect(find.textContaining('20'), findsOneWidget);
      expect(find.textContaining('Total'), findsNothing);
    });

    testWidgets('omits fields whose token count is null', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const UsageView(
            usage: LanguageModelV4Usage(
              inputTokens: LanguageModelV4InputTokenUsage(total: 5),
            ),
          ),
        ),
      );

      expect(find.textContaining('Input'), findsOneWidget);
      expect(find.textContaining('Output'), findsNothing);
      expect(find.textContaining('Total'), findsNothing);
    });

    testWidgets('renders nothing when all token counts are null', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(const UsageView(usage: LanguageModelV4Usage())),
      );

      expect(find.byType(SizedBox), findsWidgets);
      expect(find.textContaining('Input'), findsNothing);
    });
  });
}
