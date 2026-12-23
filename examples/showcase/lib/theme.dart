import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';

import 'named_icon.dart';

// The look of a trail map: green paper, dark green ink, one green accent.
const _light = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF1B6145),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFD5E9DC),
  onPrimaryContainer: Color(0xFF0B3423),
  secondary: Color(0xFF7A5700),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFD5E9DC),
  onSecondaryContainer: Color(0xFF0B3423),
  tertiary: Color(0xFF7A5700),
  onTertiary: Color(0xFFFFFFFF),
  error: Color(0xFFB3261E),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFF9DEDC),
  onErrorContainer: Color(0xFF410E0B),
  surface: Color(0xFFF8FAF6),
  onSurface: Color(0xFF17201A),
  onSurfaceVariant: Color(0xFF4B574E),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF1F5EE),
  surfaceContainer: Color(0xFFEBF0E7),
  surfaceContainerHigh: Color(0xFFE5EBE0),
  surfaceContainerHighest: Color(0xFFE0E7DB),
  outline: Color(0xFF6F7B72),
  outlineVariant: Color(0xFFD2DACE),
);

const _dark = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF8FD3AE),
  onPrimary: Color(0xFF06301D),
  primaryContainer: Color(0xFF1F4C37),
  onPrimaryContainer: Color(0xFFCDEBDA),
  secondary: Color(0xFFF2C94C),
  onSecondary: Color(0xFF3B2A00),
  secondaryContainer: Color(0xFF1F4C37),
  onSecondaryContainer: Color(0xFFCDEBDA),
  tertiary: Color(0xFFF2C94C),
  onTertiary: Color(0xFF3B2A00),
  error: Color(0xFFF2B8B5),
  onError: Color(0xFF601410),
  errorContainer: Color(0xFF5C1D18),
  onErrorContainer: Color(0xFFF9DEDC),
  surface: Color(0xFF111612),
  onSurface: Color(0xFFE6EBE4),
  onSurfaceVariant: Color(0xFFAEB9B0),
  surfaceContainerLowest: Color(0xFF0C100D),
  surfaceContainerLow: Color(0xFF171D18),
  surfaceContainer: Color(0xFF1C231E),
  surfaceContainerHigh: Color(0xFF232B25),
  surfaceContainerHighest: Color(0xFF2B342D),
  outline: Color(0xFF87938A),
  outlineVariant: Color(0xFF343E36),
);

/// Fonts for the few symbols of the stored answers that Figtree lacks. A browser
/// would fetch them from another server, or show boxes. Elsewhere the system has
/// them, and its emoji are the ones that people know.
const _symbolFonts = [
  'Noto Sans Symbols Subset',
  'Noto Sans Math Subset',
  'Noto Color Emoji Subset',
];

final lightTheme = _theme(_light);
final darkTheme = _theme(_dark);

ThemeData _theme(ColorScheme scheme) {
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'Figtree',
    fontFamilyFallback: kIsWeb ? _symbolFonts : null,
  );
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    actionIconTheme: hidesTooltips
        ? ActionIconThemeData(
            backButtonIconBuilder: (context) => namedIcon(
              Icons.arrow_back_ios_new_rounded,
              MaterialLocalizations.of(context).backButtonTooltip,
            ),
            drawerButtonIconBuilder: (context) => namedIcon(
              Icons.menu,
              MaterialLocalizations.of(context).openAppDrawerTooltip,
            ),
          )
        : null,
    drawerTheme: DrawerThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    extensions: [_answerTheme(base)],
  );
}

/// The app's colours and type for the widgets that the model writes.
OpenUiTheme _answerTheme(ThemeData theme) {
  final scheme = theme.colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  final host = OpenUiTheme.fromMaterial(theme);
  return host.copyWith(
    accent: scheme.primary,
    onAccent: scheme.onPrimary,
    muted: scheme.onSurfaceVariant,
    chart: dark
        ? const [
            Color(0xFF8FD3AE),
            Color(0xFFE0A92E),
            Color(0xFF6BAEDF),
            Color(0xFFE08A67),
            Color(0xFFB59ADB),
            Color(0xFF9AA79E),
          ]
        : const [
            Color(0xFF1B6145),
            Color(0xFFB87B00),
            Color(0xFF2F7FB8),
            Color(0xFFC4572F),
            Color(0xFF7B5AA6),
            Color(0xFF6F7B72),
          ],
    mapWater: scheme.surfaceContainer,
    radii: const OpenUiRadii(lg: 10, xl: 12, xxl: 12),
    spacing: const OpenUiSpacing(section: 20),
    components: {
      'Card.soft': OpenUiComponentStyle(background: scheme.surfaceContainerLow),
      // Compact, so that a plan and the form below it fit on a laptop.
      'Table': const OpenUiComponentStyle(
        fontSize: 13,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      ),
    },
  );
}

/// OpenStreetMap's own tiles, under the rules of
/// https://operations.osmfoundation.org/policies/tiles/ (read 2026-12-23).
const _openStreetMap = MapTiles(
  light: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  dark: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  // Only the web build can open a link, see `open_link_web.dart`. The native
  // apps write the address.
  attribution: kIsWeb
      ? '© OpenStreetMap contributors'
      : '© OpenStreetMap, openstreetmap.org/copyright',
  attributionUrl: kIsWeb ? 'https://www.openstreetmap.org/copyright' : null,
  userAgent: 'Weekender/1.0 (showcase app of AI SDK Dart)',
);

/// The map tiles to load, or null for a plain map with the pins and the route.
///
/// There is no dark version, and light tiles glare in a dark page.
MapTiles? mapTilesFor(Brightness brightness) =>
    brightness == Brightness.light ? _openStreetMap : null;
