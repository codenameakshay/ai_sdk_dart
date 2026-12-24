import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('ToolCallCard', () {
    testWidgets('shows the tool name and pretty-printed args', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const ToolCallCard(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'getWeather',
              input: {'city': 'Tokyo'},
            ),
          ),
        ),
      );

      expect(find.text('getWeather'), findsOneWidget);
      // Pretty-printed JSON includes the key/value.
      expect(find.textContaining('"city": "Tokyo"'), findsOneWidget);
    });

    testWidgets('renders a successful result', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const ToolCallCard(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'getWeather',
              input: {'city': 'Tokyo'},
            ),
            result: LanguageModelV4ToolResultPart(
              toolCallId: 'c1',
              toolName: 'getWeather',
              output: ToolResultOutputText('Sunny, 22C'),
            ),
          ),
        ),
      );

      expect(find.text('Result'), findsOneWidget);
      expect(find.text('Sunny, 22C'), findsOneWidget);
      expect(find.text('Error'), findsNothing);
    });

    testWidgets('renders an error result distinctly', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const ToolCallCard(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'getWeather',
              input: {'city': 'Tokyo'},
            ),
            result: LanguageModelV4ToolResultPart(
              toolCallId: 'c1',
              toolName: 'getWeather',
              isError: true,
              output: ToolResultOutputText('network failure'),
            ),
          ),
        ),
      );

      expect(find.text('Error'), findsOneWidget);
      expect(find.text('network failure'), findsOneWidget);
      expect(find.text('Result'), findsNothing);
    });

    testWidgets('falls back to toString when args are not JSON-encodable', (
      tester,
    ) async {
      // A non-JSON value makes JsonEncoder.convert throw, exercising the
      // _prettyJson catch branch that falls back to value.toString().
      final input = <String, dynamic>{'fn': const Unencodable()};
      await tester.pumpWidget(
        _wrap(
          ToolCallCard(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'runFn',
              input: input,
            ),
          ),
        ),
      );

      expect(find.text('runFn'), findsOneWidget);
      // The raw Map.toString() output is shown instead of pretty JSON.
      expect(find.textContaining('UNENCODABLE'), findsOneWidget);
    });

    for (final (output, text) in const [
      (ToolResultOutputJson({'deleted': 1}), '{\n  "deleted": 1\n}'),
      (ToolResultOutputJson('Booked for 2.'), 'Booked for 2.'),
      (ToolResultOutputErrorJson('No table left.'), 'No table left.'),
      (ToolResultOutputErrorJson(['gone']), '[\n  "gone"\n]'),
      (ToolResultOutputErrorText('no such file'), 'no such file'),
      (ToolResultOutputExecutionDenied('not allowed'), 'not allowed'),
    ]) {
      testWidgets('shows "$text" for a ${output.runtimeType}', (tester) async {
        await tester.pumpWidget(
          _wrap(
            ToolCallCard(
              call: const LanguageModelV4ToolCallPart(
                toolCallId: 'c1',
                toolName: 'delete',
                input: {},
              ),
              result: LanguageModelV4ToolResultPart(
                toolCallId: 'c1',
                toolName: 'delete',
                output: output,
              ),
            ),
          ),
        );
        expect(find.text(text), findsOneWidget);
      });
    }

    testWidgets('stringifies a multi-part content result', (tester) async {
      // ToolResultOutputContent goes through the parts.map(...).join branch,
      // joining the runtimeType of each content part.
      await tester.pumpWidget(
        _wrap(
          const ToolCallCard(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'c1',
              toolName: 'render',
              input: {},
            ),
            result: LanguageModelV4ToolResultPart(
              toolCallId: 'c1',
              toolName: 'render',
              output: ToolResultOutputContent([
                LanguageModelV4TextPart(text: 'hi'),
              ]),
            ),
          ),
        ),
      );

      expect(find.text('Result'), findsOneWidget);
      // The body lists the runtimeType of the single content part.
      expect(find.textContaining('LanguageModelV4TextPart'), findsOneWidget);
    });
  });
}
