## 4.0.0

- **Breaking:** needs Flutter 3.44 and Dart 3.12 or later. It was Flutter 3.41.3 and Dart 3.11.1. On
  an older Flutter, stay on 3.x.
- **Breaking:** the components use the `material_ui` package instead of
  `package:flutter/material.dart`. An app that uses `material_ui` has nothing to do. An app on the
  old library keeps working, with Flutter's own texts in English and without typing in the date
  picker, until you add the wrapper from
  [Moving to 4.0.0 and `material_ui`](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
  A test that finds a part of our components by its type, such as `TextField`, has to import that
  type from `material_ui`.
- **Breaking:** `OpenUiTheme.fromMaterial` and `OpenUiTheme.fromColorScheme` take the `ThemeData`
  and `ColorScheme` of `material_ui`. What to do: import them from `material_ui`.
- **Breaking:** `OpenUiTheme` is a `ThemeExtension` of `material_ui`. What to do: put it in the
  `extensions` of that `ThemeData`, and no longer in those of the old one, or use an
  `OpenUiThemeScope`, which works in both kinds of app.
- **Fixed: a page with many rows, grids or tables inside each other could take very long to draw.**
  This affects apps that show programs from a model or a user. You only need to update. After six
  levels, a container now shows its children below each other.
- **Fixed: very large numbers and wrong sizes could replace a part of a page with an error**, in a
  `Chart`, a `Slider` and an `Svg`. A `Slider` also stored a wrong number above 9 * 10^18.
- **Fixed: a photo was requested while its address was still being written**, and also when a limit
  left out a part of the address or of the search. It now waits for the whole one.
- **Fixed: a choice could be stored without a part of its value.** This closes the known gap of
  3.3.1, on pages over a limit of `ai_sdk_openui`. A control now stores nothing while a limit left
  out a part of one of its props. An `Input` or a `TextArea` then takes no text, a `Timer` does not
  start, a `Pressable` does not send its text, and a link does not open. Your own controls get this
  from `node.field`. A `$variable` that itself misses a part still takes a new value.
- **Fixed: a short amount beside a long text broke inside the number.** On a phone, "€640" in a
  `Row` stood as "€6" over "40". A row now gives no child less room than its longest word. Only when
  the words themselves don't fit do the longest ones break.
- Fixed: badges and buttons in a narrow `Row` could take the whole width, and the text beside them
  got a few pixels or none, mostly on a phone with large text. When they fill more than half of the
  row and the text has no room for its longest word, what does not fit now starts a new line.
- **Fixed: `Select`, `SegmentedControl` and `RadioGroup` dropped choices with a number as their
  value.** A tap stores a number, so a program can calculate with it.
- **Fixed: a `List` dropped every component but text and `ListItem`**, such as a `Checkbox`.
- **Fixed: a photo without a photo search was a large gray box.** Without `searchImages`, a
  `SearchImage` takes no space, and neither does a container that holds nothing else.
- **Fixed: an `Icon` that stands alone in a card, a box, a column or a grid cell was stretched to
  the full width.**
- **Fixed: content in a box that the model painted could not be read.** A dark box in the light
  theme had a white label on a white button, and white text in white fields, cards and calendars. A
  light box in the dark theme had the same with black.
- **Fixed: times and numbers in a `List` were cut off with large text.** Their column, the circles
  of numbers and the line of a timeline grow with the text.
- **Fixed: a card in a `Carousel`, a `Grid` or a stretched `Row` overflowed when its content grew**,
  while an answer streamed or after a tap.
- **Fixed: pickers and menus failed when a wrapper was around one page and not the whole app**, with
  "No MaterialLocalizations found". In 3.3.1, that wrapper was `MaterialUiCompatibilityBridge`. They
  open now, and in the language of the page.
- Fixed: the date picker of iOS could be empty for one frame while the keyboard closed
  ([flutter/flutter#193343](https://github.com/flutter/flutter/issues/193343)).
- Fixed: a screen reader read the label of a `RadioGroup`, a `Checkbox`, a `Timer` and an
  `IconButton`, and the date of a `DatePicker`, twice. It could not open a `DatePicker` without a
  label. What to do: a test that finds an `IconButton` with `find.byTooltip` can use
  `find.bySemanticsLabel`.
- Fixed: a `Select` without a value showed a choice whose value is an empty text.
- Fixed: from right to left, the middle marks of a `Slider` stood beside their place.
- Fixed: bold text inside italic text, and italic inside bold, showed asterisks.
- **Fixed: some very long Markdown texts could freeze the page.** This affects apps that show text
  from a model or a user. You only need to update. The label of a link can no longer have a `[`.
- Added `OpenUiTheme.accent` and `onAccent`: the color of buttons, selected options, checks, the
  thumb of a slider and the picked day. Without them nothing changes. On a box that the model
  painted in a color too close to the accent, the readable ink takes its place. `accentHover` is
  the color under a mouse, and follows the accent.
- Added `MapTiles.userAgent` and `MapTiles.attributionUrl`.
- A `ListItem` marker that is exactly the name of an icon draws the icon.
- A word as the unit of a `Slider` gets a space: "2 people". The value moves below the label when
  large text needs the room.
- A table with columns out of sight shows a thin bar at its lower edge.
- The shade behind an open date picker is lighter with `material_ui` 1.12.0 or later.
- New dependencies: `material_ui` and `cupertino_ui`.

---

## 3.3.1

- Fixed: a field of a form no longer stores a default that misses a part because of a limit of
  `ai_sdk_openui` 3.3.1.

---

## 3.3.0

- **Fixed: answers showed errors in new Flutter apps**, which use `material_ui`. This affected
  text fields, sliders, select menus and the date picker. To use your app's colors and
  language too, add one wrapper: see
  [the guide](https://github.com/codenameakshay/ai_sdk_dart/blob/main/docs/material-ui.md).
- Fixed: a `Box` with a percent width starts at the leading edge instead of the center. In a
  `Row` it gets the width you ask for: 50% was drawn as 25%.
- Fixed: a `Box` with a height in px keeps it in a `Grid` cell and in a stretched `Row`.
- Fixed: a `Row` whose children wrap reports the right intrinsic height.
- Added `OpenUiTheme.chartColor(index)`. A theme with fewer than six chart colors repeats them,
  and one without any uses the defaults. Both could throw before.
- Docs: a clearer README.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and screenshots.

---

## 3.1.0

- Markdown code fences can draw host widgets. The first word of a fence's info string is its tag;
  `OpenUiServices(markdownFences: {'chart': ...})` maps tags to a `MarkdownFenceBuilder`, which gets a
  `MarkdownFence` (`tag`, `info`, `body`, `isComplete`). A fence that is still streaming reaches its builder with
  `isComplete` false; returning null, or a tag with no builder, keeps the plain code block. `MarkdownBlocks` is
  now exported from `components.dart` and takes `fences:`, which win over the scope's.
- A Markdown heading that holds U+2028 or U+2029 no longer hangs the renderer.
- An app can depend on `ai_sdk_openui` and this package from git at one commit, with no
  `dependency_overrides`: unreleased siblings are path dependencies (see `docs/git-dependencies.md`).
- A component with no builder reports a `render-error` to the session's `onError` instead of rendering
  nothing silently. `OpenUiView(fallback:)` shows a widget when the settled answer has errors and no root, as
  when a `ValidationPolicy` fails it. `intelligentUiFor(builders, library:)` takes a host library and throws
  an `ArgumentError` naming each host-added component the lookup cannot build.
- Theming without Material: `OpenUiThemeScope` gives a subtree its own `OpenUiTheme` (a dark view in a
  light app) with no Material `Theme` needed, and reaches the date picker and menus. The default
  `fontFamily` is now null (the platform font); `OpenUiServices.fontFamily` sets a fallback. Every colour
  comes from a token: new `onTone`, `checkInk`, `chevron`, `floatShadow`, `inkOnLight` and `inkOnDark`, and
  `copyWith` takes `brightness`. `OpenUiComponentStyle` takes `fontSize` and `size` per component (for
  example `Button`, `Checkbox`, `Input`, `Carousel.arrow`), and `OpenUiTypography(tabularNums: true)` sets
  tabular figures on all text. The iOS date popup in a dark view is now legible in a light app.
- Button, IconButton and Pressable show a handled action's pending, done and failed states, ask for an inline
  confirmation when the action has `confirm`, and stay disabled after success with `disableAfterSuccess`.
  `OpenUiNode` gains `actionStatus(prop)` and `run(confirmed:)`.
- A handled action in the unknown phase (cut off by a restore, being checked by the host) shows a spinner and a
  "Checking…" note (`OpenUiLocalizations.checkingAction`), and takes no tap: it reads as neither failed nor retryable.
- Every rendered element has a stable key from its statement id (inline elements: parent id and
  position). `OpenUiView(semanticsIdentifiers: true)` also sets Semantics identifiers for UI tests.
- An unnamed field or Form is named after that element id, not a process-wide `field-N` counter, so what
  the user typed or picked survives a remount, a restore from `initialState` and other views rendered first.
  Two controls with the same label in one form keep separate values: the later one is named `<label>~<id>`.
- Elements are keyed by statement id, so a statement that is renamed or moved inline mounts a new
  widget and drops its local widget state (an expanded map, a scroll position).
- Chart values, tooltips and axis ticks follow the session's locale: `OpenUiSession(locale: 'en_IN')` writes
  `₹2,34,567` and compacts to `₹12.35L`. With no locale they stay en-US. `OpenUiNode.locale` exposes it.
- All user-visible text comes from `OpenUiLocalizations` (English by default). Register
  `OpenUiLocalizationsDelegate({'fr': MyFrenchStrings()})` in `localizationsDelegates` to translate.
- Right-to-left: layout, padding and positioned controls follow `Directionality`. Charts, drawings
  and the map canvas stay left-to-right.
- The engine's clock and random seams are public as `Impure` (`Impure.now`, `Impure.random`);
  DatePicker's today uses them.
- The golden tests (light and dark, every component) run on Linux only; regenerate with
  `fvm flutter test --update-goldens test/goldens` on Linux.
- Theme tokens: `OpenUiTheme` takes `radii`, `spacing`, `typography` (scale, Text and Title sizes, weights,
  tabular figures) and `components` (per-component styles for Card, Button, Badge and Table), and builds from a
  host theme with `OpenUiTheme.fromColorScheme` or `fromMaterial`. Defaults are the reference's values, so nothing
  changes until you set them. The static radius, spacing and weight constants stay as the reference values.
- Stock builders (`buildCard`, `buildButton`, ...) are exported from `components.dart` so a host can wrap one.
- First release: the core renderer (`OpenUiView`, layout, text, controls, charts, tables, SVG, Markdown,
  code), the 13 built-in icons and the lucide icon library (`package:open_intelligent_ui_core/lucide.dart`),
  split from open_intelligent_ui.
- `allowImageHosts(hosts, maxBytes:, timeout:)`: an allow-listed image larger than `maxBytes` (10 MiB by
  default) or slower than `timeout` (30 seconds by default) fails instead of downloading without limit.
- `OpenUiServices` and `MapTiles` compare by value, so an `OpenUiScope` rebuilt with equal services (the same
  tear-offs and values) no longer rebuilds every component that reads them.
- Form validation errors come from `OpenUiLocalizations`, which now extends `ValidationMessages`: override
  `fieldRequired`, `invalidEmail`, `atLeastCharacters` and the rest to translate them.
  `OpenUiFormValidation.messages` holds the words a Form validates with.
- Behaviour change: no network by default. Map tiles and images no longer load until you allow them:
  `OpenUiServices(mapTiles: esriStreetTiles, imageLoader: networkImages)`, or allow a few hosts with
  `imageLoader: allowImageHosts(['upload.wikimedia.org'])`. A blocked image shows the photo placeholder.
  The README's Network section lists every place that can reach the network.
- DatePicker opens on today in its session's clock and time zone. `OpenUiNode` gains `localNow`.
