@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_intelligent_ui/open_intelligent_ui.dart';
import 'package:open_intelligent_ui_maps/src/map.dart' show tileHeaders;

/// In a browser, a User-Agent of our own makes some browsers ask the server
/// first, and one that does not expect that refuses the request.
void main() {
  test('routes and photo searches send no User-Agent', () async {
    final sent = <http.BaseRequest>[];
    final client = MockClient((request) async {
      sent.add(request);
      return http.Response('{}', 200);
    });
    await OsrmStreetRoute(
      client: client,
    ).call(const [(lat: 41.14, lng: -8.61), (lat: 41.15, lng: -8.62)]);
    await WikimediaImageSearch(client: client).call('Porto');
    expect(sent.length, greaterThan(2));
    for (final request in sent) {
      expect(request.headers, isEmpty, reason: '${request.url}');
    }
  });

  test('map tiles send no User-Agent', () {
    const tiles = MapTiles(
      light: 'l',
      dark: 'd',
      attribution: 'Tiles',
      userAgent: 'MyTownMaps/1.4',
    );
    expect(tileHeaders(tiles), isEmpty);
  });
}
