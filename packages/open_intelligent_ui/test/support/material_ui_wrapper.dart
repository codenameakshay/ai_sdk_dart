// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' as material_ui;

/// Passes the colors, font and language of this app to widgets that use
/// `material_ui`.
class MaterialUiWrapper extends StatelessWidget {
  const MaterialUiWrapper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return material_ui.Theme(
      data: material_ui.ThemeData(
        platform: theme.platform,
        fontFamily: theme.textTheme.bodyMedium?.fontFamily,
        colorScheme: material_ui.ColorScheme.fromSeed(
          seedColor: colors.primary,
          brightness: colors.brightness,
          primary: colors.primary,
          onPrimary: colors.onPrimary,
          tertiary: colors.tertiary,
          surface: colors.surface,
          onSurface: colors.onSurface,
          onSurfaceVariant: colors.onSurfaceVariant,
          surfaceContainerHigh: colors.surfaceContainerHigh,
          surfaceContainerHighest: colors.surfaceContainerHighest,
          outlineVariant: colors.outlineVariant,
          error: colors.error,
          errorContainer: colors.errorContainer,
          onErrorContainer: colors.onErrorContainer,
        ),
      ),
      child: Localizations.override(
        context: context,
        delegates: material_ui.GlobalMaterialLocalizations.delegates,
        child: child,
      ),
    );
  }
}
