# open_intelligent_ui_maps

Map, MapMarker and OsrmStreetRoute components for Open Intelligent UI, drawn with flutter_map. It brings
flutter_map, latlong2 and http.

Install:

```sh
flutter pub add open_intelligent_ui_maps
```

> **Needs Flutter 3.44 or later.** The widgets use the [`material_ui`](https://pub.dev/packages/material_ui)
> package. An app that still uses `package:flutter/material.dart` works too, and needs a wrapper to pass on its
> colors: see [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).

## Use

```dart
import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_maps/open_intelligent_ui_maps.dart';

final builders = composeBuilders([mapBuilders]);
final library = intelligentUiFor(builders);
final session = OpenUiSession(library)..update(textSoFar, streaming: true);

OpenUiScope(
  services: OpenUiServices(
    mapTiles: esriStreetTiles, // optional: draws street tiles
    streetRoute: OsrmStreetRoute().call, // optional: follows streets
  ),
  child: OpenUiView(session: session, builders: builders),
);
```

Map tiles are off by default, so a map draws only its markers and route. Pass `mapTiles: esriStreetTiles`
to draw Esri's street tiles from server.arcgisonline.com. Check first that
[Esri's terms](https://www.esri.com/en-us/legal/terms/full-master-agreement) allow your use, or pass tiles of
your own. For example, a small app can use OpenStreetMap's:

```dart
const osmTiles = MapTiles(
  light: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  dark: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  attribution: '© OpenStreetMap contributors',
  attributionUrl: 'https://www.openstreetmap.org/copyright',
  userAgent: 'MyTownMaps/1.4 (+https://example.org)', // your app
);
```

[Their policy](https://operations.osmfoundation.org/policies/tiles/) asks for the credit, a User-Agent that
names your app, and no heavy use. The map keeps the tiles in its cache, and loads none while an answer
streams.

Without `streetRoute` a route draws straight segments; `OsrmStreetRoute` routes through
router.project-osrm.org.

The library from `intelligentUiFor` lists `Map` and `MapMarker`, so `library.systemPrompt(chatPromptFor(library))`
tells the model they exist.

Part of [open_intelligent_ui](https://pub.dev/packages/open_intelligent_ui); see its README.
