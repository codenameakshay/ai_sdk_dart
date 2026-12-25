## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the widgets use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do. An app on the
  old library keeps working, and needs a small wrapper only for its own colors and language: see
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- **Fixed: a map asked for the tiles of the whole world while an answer streamed.** It loads its
  first tiles once the answer is complete and the camera has landed.
- **Fixed: pins overflowed at large text.**
- Fixed: a map with places on both sides of the date line failed with "Duplicate keys found".
- **Fixed: street routes could fail in a browser**, because the requests of `OsrmStreetRoute` set a
  User-Agent, which a server can refuse there.
- Fixed: an expanded map could jump for one frame while the iOS keyboard closed
  ([flutter/flutter#193343](https://github.com/flutter/flutter/issues/193343)).
- Fixed: a screen reader read the pins of a map without their numbers and out of order, and the
  whole map as "Show every place". What to do: a test that finds a pin by its exact name for screen
  readers has to add the number, as in "2, Museum".
- Fixed: a pin is not selected any more when a limit of `ai_sdk_openui` left out a part of its name,
  and has no pin when it left out a part of its position.
- Of two labels that overlap, the later one hides. The label of the selected pin always shows, and
  tooltips and screen readers have every name.
- Labels and the credit use the font of the theme. The credit is larger, and links to
  `MapTiles.attributionUrl`.
- Expand frames the places in the larger map, unless the user has moved it.
- New dependency: `material_ui`.

---

## 3.3.1

- No changes. Released with the other AI SDK Dart packages at 3.3.1; sibling
  constraints now require `^3.3.1`.

---

## 3.3.0

- **Fixed: a grid showed over the map background** with `flutter_map` 8.4.0.
- `latlong2` 0.10 is now allowed.
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and a screenshot.

---

## 3.1.0

- First release: Map, MapMarker and OsrmStreetRoute, split from open_intelligent_ui.
