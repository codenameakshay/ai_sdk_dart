/// HtmlView and YouTube components for Open Intelligent UI, drawn in a web view.
///
/// These use the network without `OpenUiServices.imageLoader`. An HtmlView
/// page's Content Security Policy lets it load scripts from cdn.jsdelivr.net,
/// unpkg.com, cdnjs.cloudflare.com and esm.sh, styles and fonts from Google
/// Fonts, and images from any https host. YouTube loads its player from
/// www.youtube-nocookie.com. To keep both off, do not add [webBuilders].
library;

import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';

import 'src/html_view.dart';

export 'src/html_view.dart' show buildHtmlView, buildYouTube;

/// The builders this package adds to an Open Intelligent UI renderer.
const Map<String, OpenUiBuilder> webBuilders = {
  'HtmlView': buildHtmlView,
  'YouTube': buildYouTube,
};
