import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('ChatErrorView', () {
    testWidgets('renders the error message', (tester) async {
      await tester.pumpWidget(
        _wrap(ChatErrorView(error: Exception('network down'))),
      );

      expect(find.textContaining('network down'), findsOneWidget);
    });

    testWidgets('prefers an explicit message over the error toString', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          ChatErrorView(
            error: Exception('raw'),
            message: 'Something went wrong',
          ),
        ),
      );

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.textContaining('raw'), findsNothing);
    });

    testWidgets('shows a retry button only when onRetry is provided', (
      tester,
    ) async {
      var retried = false;
      await tester.pumpWidget(
        _wrap(ChatErrorView(error: 'boom', onRetry: () => retried = true)),
      );

      await tester.tap(find.byKey(const ValueKey('chat-error-retry')));
      expect(retried, isTrue);
    });

    testWidgets('shows a dismiss button only when onDismiss is provided', (
      tester,
    ) async {
      var dismissed = false;
      await tester.pumpWidget(
        _wrap(ChatErrorView(error: 'boom', onDismiss: () => dismissed = true)),
      );

      await tester.tap(find.byKey(const ValueKey('chat-error-dismiss')));
      expect(dismissed, isTrue);
    });

    testWidgets('leaves out what the text of an error has for a log', (
      tester,
    ) async {
      for (final (error, text) in <(Object, String)>[
        (
          const AiRetryError(
            message: 'Retry attempts exhausted.',
            attempts: 3,
            lastError: AiApiCallError('private', statusCode: 503),
          ),
          'AiRetryError: Retry attempts exhausted.',
        ),
        (
          const AiApiCallError('Overloaded', statusCode: 529),
          'AiApiCallError: Overloaded',
        ),
        (
          SchemaValidationException(const [
            SchemaValidationIssue(path: '/token', message: 'private'),
          ]),
          'Schema validation failed (1 issues).',
        ),
      ]) {
        await tester.pumpWidget(_wrap(ChatErrorView(error: error)));
        expect(find.text(text), findsOneWidget);
      }
    });

    testWidgets('a long text leaves room for the composer', (tester) async {
      tester.view.physicalSize = const Size(390, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _wrap(
          Column(
            children: [
              const Expanded(child: SizedBox()),
              ChatErrorView(error: 'x' * 500, onRetry: () {}, onDismiss: () {}),
              const SizedBox(height: 80, child: Text('Composer')),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('x' * 500), findsOneWidget);
    });

    testWidgets('a text has the direction of its language', (tester) async {
      await tester.pumpWidget(
        _wrap(const ChatErrorView(error: 'الخادم مشغول.')),
      );
      expect(
        tester.widget<Text>(find.text('الخادم مشغول.')).textDirection,
        TextDirection.rtl,
      );
    });

    testWidgets('omits both actions when no callbacks are given', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const ChatErrorView(error: 'boom')));

      expect(find.byKey(const ValueKey('chat-error-retry')), findsNothing);
      expect(find.byKey(const ValueKey('chat-error-dismiss')), findsNothing);
    });
  });
}
