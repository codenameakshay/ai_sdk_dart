import 'package:web/web.dart';

/// Opens [url] in a new tab.
Future<void> openLink(Uri url) async =>
    window.open('$url', '_blank', 'noopener');
