import 'dart:ui' show AppExitResponse;

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';

import 'home_page.dart';
import 'open_link_io.dart' if (dart.library.js_interop) 'open_link_web.dart';
import 'theme.dart';
import 'trips.dart';

/// Weekender: ask for a weekend, and get a page of working widgets.
class WeekenderApp extends StatefulWidget {
  const WeekenderApp({
    super.key,
    required this.trips,
    this.loadMapTiles = true,
  });

  final Trips trips;

  /// Off in tests: they must not load tiles from a public server.
  final bool loadMapTiles;

  @override
  State<WeekenderApp> createState() => _WeekenderAppState();
}

class _WeekenderAppState extends State<WeekenderApp> {
  late var _themeMode = switch (widget.trips.isDark) {
    null => ThemeMode.system,
    true => ThemeMode.dark,
    false => ThemeMode.light,
  };

  /// Saves a change of the last moment before the app can be closed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: widget.trips.saveChanges,
      onExitRequested: () async {
        await widget.trips.saveChanges();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Weekender',
    debugShowCheckedModeBanner: false,
    theme: lightTheme,
    darkTheme: darkTheme,
    themeMode: _themeMode,
    builder: (context, child) => OpenUiScope(
      services: OpenUiServices(
        openUrl: openLink,
        mapTiles: widget.loadMapTiles
            ? mapTilesFor(Theme.of(context).brightness)
            : null,
      ),
      child: AiSdkUiStringsScope(
        strings: const AiSdkUiStrings(
          sendMessage: 'Ask',
          stopResponse: 'Stop the answer',
          retry: 'Try again',
        ),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: Theme.of(context).brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: child!,
        ),
      ),
    ),
    home: HomePage(
      trips: widget.trips,
      onToggleTheme: (dark) {
        setState(() => _themeMode = dark ? ThemeMode.dark : ThemeMode.light);
        widget.trips.useDarkMode(dark);
      },
    ),
  );
}
