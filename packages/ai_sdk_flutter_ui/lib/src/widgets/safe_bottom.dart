import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The bottom padding for a safe area: the device's, not a glitch's.
///
/// For one frame while the iOS keyboard closes, Flutter can report a hugely
/// negative keyboard inset (flutter/flutter#193343). It then computes a bottom
/// padding of the same size, and a SafeArea pushes everything off the screen.
/// Any other padding stays, such as the one a Scaffold adds for a bar that
/// floats over its body.
///
/// open_intelligent_ui_core has a copy, so change both.
double safeBottom(BuildContext context) {
  final bottom = MediaQuery.paddingOf(context).bottom;
  final view = View.maybeOf(context);
  return view != null && view.viewInsets.bottom < 0
      ? math.min(bottom, view.viewPadding.bottom / view.devicePixelRatio)
      : bottom;
}
