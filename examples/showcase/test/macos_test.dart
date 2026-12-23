import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:showcase/demo.dart';

import 'support.dart';

void main() {
  testWidgets('buttons with only an icon have a name on macOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final semantics = tester.ensureSemantics();
    final trips = recordedTrips();
    await tester.pumpShowcase(trips);
    await tester.tapText('More questions');
    expect(tester.getSemantics(find.byTooltip('Back')).label, 'Back');
    await tester.tap(find.byTooltip('Back'));
    await tester.settle();
    await tester.tapText(planPrompt);
    for (final name in [
      'Open navigation menu',
      'What the model wrote',
      'New trip',
    ]) {
      expect(
        tester.getSemantics(find.byTooltip(name)).label,
        name,
        reason: 'macOS does not get the tooltip',
      );
    }
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.settle();
    final delete = find.byTooltip(RegExp('^Delete '));
    expect(tester.getSemantics(delete).label, startsWith('Delete '));
    await tester.closeShowcase(trips);
    semantics.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
