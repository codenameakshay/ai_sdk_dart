import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../samples/draw_answer.dart' as sample;

/// How high each bar is, as a part of the chart.
List<double> _bars(WidgetTester tester) {
  final chart = find.byWidgetPredicate(
    (widget) =>
        widget is CustomPaint &&
        '${widget.painter.runtimeType}' == '_PlotPainter',
  );
  final box = tester.renderObject<RenderCustomPaint>(chart);
  final canvas = TestRecordingCanvas();
  box.painter!.paint(canvas, box.size);
  return [
    for (final call in canvas.invocations)
      if (call.invocation.memberName == #drawRRect)
        (call.invocation.positionalArguments.first as RRect).height /
            box.size.height,
  ];
}

void main() {
  testWidgets('the bars of the "Draw an answer" sample follow its slider', (
    tester,
  ) async {
    sample.main();
    await tester.pumpAndSettle();
    expect(find.text('Where to stay'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    final before = _bars(tester);
    expect(before, hasLength(2));

    final nights = tester.getCenter(find.text('Nights'));
    final left = tester.getBottomLeft(find.text('Where to stay')).dx;
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    await tester.dragFrom(
      Offset(left + width / 6, nights.dy + 30),
      Offset(width, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);
    expect(_bars(tester), isNot(before));
  });
}
