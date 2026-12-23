import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Flutter gives the tooltip of a button to screen readers, but not on macOS.
/// There a button with only an icon would have no name:
/// https://github.com/flutter/flutter/issues/128915
final hidesTooltips = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// The icon of a button that has [name] as its tooltip. Only where the tooltip
/// is hidden, the icon has the name: elsewhere it would be read twice.
Icon namedIcon(IconData icon, String name, {double? size}) =>
    Icon(icon, size: size, semanticLabel: hidesTooltips ? name : null);
