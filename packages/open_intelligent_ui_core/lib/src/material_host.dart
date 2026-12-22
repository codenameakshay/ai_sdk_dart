import 'package:flutter/cupertino.dart'
    show
        CupertinoLocalizations,
        DefaultCupertinoLocalizations,
        InheritedCupertinoTheme;
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';

/// Builds [builder] with what widgets of `package:flutter/material.dart` need
/// above them, and adds only what is missing.
///
/// An app that uses that library has it all, so there this only calls
/// [builder]. An app that uses the `material_ui` package has a theme,
/// localizations and a [Material] of other types, which these widgets can't
/// find. Such an app gets a transparent [Material], and without
/// `MaterialUiCompatibilityBridge` also English [MaterialLocalizations] and
/// Flutter's default theme, dark if the app's text is light.
///
/// ai_sdk_flutter_ui has a copy, so change both.
class MaterialHost extends StatelessWidget {
  const MaterialHost({super.key, this.material = true, required this.builder});

  /// Whether a missing [Material] is added. False for what goes in an overlay
  /// or a route, which has none in any app and brings its own.
  final bool material;

  /// Must use the context it gets: this widget's own has nothing added.
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    // LookupBoundary, because Material.of() stops there too.
    final addMaterial =
        material &&
        LookupBoundary.findAncestorWidgetOfExactType<Material>(context) == null;
    final addLocalizations =
        Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        ) ==
        null;
    // The old MaterialApp, CupertinoApp and Theme all provide this one.
    final addTheme =
        context.getInheritedWidgetOfExactType<InheritedCupertinoTheme>() ==
        null;
    if (!addMaterial && !addLocalizations && !addTheme) return builder(context);

    Widget child = Builder(builder: builder);
    if (addMaterial) {
      // The app's text style stays as it is: a Material would replace it.
      child = Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.of(context).wrap(context, child),
      );
    }
    if (addLocalizations) {
      child = _localized(context, _CarriedLocalizations(child: child));
    }
    if (addTheme) {
      // With its own icon style, not the app's: an IconButton would take the
      // color of that one for its icon, whatever its background.
      child = Theme(
        data: ThemeData(brightness: _brightness(context)),
        child: child,
      );
    }
    return child;
  }

  /// Dark if the app's text is light, as it then sits on a dark background.
  static Brightness _brightness(BuildContext context) {
    final text = DefaultTextStyle.of(context).style.color;
    return text != null &&
            ThemeData.estimateBrightnessForColor(text) == Brightness.light
        ? Brightness.dark
        : Brightness.light;
  }
}

/// Whether a text field in a dialog that Flutter builds, such as the date
/// picker's, can open its menu. That menu goes in the app's overlay, so the
/// app itself needs the localizations: a [MaterialHost] can't add them there.
bool dialogFieldsWork(BuildContext context) =>
    context.findAncestorWidgetOfExactType<_CarriedLocalizations>() == null;

/// Puts the localizations into the routes that the widgets below open, such as
/// menus and dialogs: Flutter wraps those in each [InheritedTheme] it finds.
/// It wraps the text magnifier too, which needs no localizations and has to be
/// a direct child of the overlay, so only a route gets them.
class _CarriedLocalizations extends InheritedTheme {
  const _CarriedLocalizations({required super.child});

  @override
  Widget wrap(BuildContext context, Widget child) =>
      ModalRoute.of(context) == null
      ? child
      : MaterialHost(material: false, builder: (_) => child);

  @override
  bool updateShouldNotify(_CarriedLocalizations old) => false;
}

/// [child] with English Material and Cupertino localizations next to those the
/// app has. Not Localizations.override: that loads the app's delegates again,
/// shows nothing until they are ready, and resets the text direction.
Widget _localized(BuildContext context, Widget child) {
  final app = context.findAncestorWidgetOfExactType<Localizations>();
  Object? loaded(Type type) => Localizations.of<Object>(context, type);
  return Localizations(
    locale: Localizations.maybeLocaleOf(context) ?? const Locale('en', 'US'),
    delegates: [
      for (final LocalizationsDelegate<dynamic> delegate
          in app?.delegates ?? const [])
        if (delegate.type != WidgetsLocalizations)
          if (loaded(delegate.type) case final value?)
            _Loaded<Object>(delegate.type, value),
      _Loaded<WidgetsLocalizations>(
        WidgetsLocalizations,
        Localizations.of<WidgetsLocalizations>(context, WidgetsLocalizations) ??
            const DefaultWidgetsLocalizations(),
      ),
      const _Loaded<Object>(
        MaterialLocalizations,
        DefaultMaterialLocalizations(),
      ),
      // Not used when the app has its own: the first of a type wins.
      const _Loaded<Object>(
        CupertinoLocalizations,
        DefaultCupertinoLocalizations(),
      ),
    ],
    child: Directionality(
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      child: child,
    ),
  );
}

/// Localizations that are loaded already.
class _Loaded<T> extends LocalizationsDelegate<T> {
  const _Loaded(this.type, this.value);

  @override
  final Type type;
  final T value;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<T> load(Locale locale) => SynchronousFuture(value);

  @override
  bool shouldReload(_Loaded<T> old) => type != old.type || value != old.value;
}

final _fieldMenu = const TextField().contextMenuBuilder!;
final _textMenu = const SelectableText('').contextMenuBuilder!;
final _areaMenu = const SelectionArea(
  child: SizedBox.shrink(),
).contextMenuBuilder!;

/// The default menu of a [TextField]. Like the two below, it opens in the
/// app's overlay, where a [MaterialHost] around the field doesn't reach.
Widget hostedFieldMenu(BuildContext context, EditableTextState state) =>
    MaterialHost(
      material: false,
      builder: (context) => _fieldMenu(context, state),
    );

/// The default menu of a [SelectableText].
Widget hostedTextMenu(BuildContext context, EditableTextState state) =>
    MaterialHost(
      material: false,
      builder: (context) => _textMenu(context, state),
    );

/// The default menu of a [SelectionArea].
Widget hostedAreaMenu(BuildContext context, SelectableRegionState state) =>
    MaterialHost(
      material: false,
      builder: (context) => _areaMenu(context, state),
    );
