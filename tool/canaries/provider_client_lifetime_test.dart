import 'dart:io';

import 'package:test/test.dart';

import 'provider_canaries.dart';

void main() {
  for (final provider in ['openai', 'anthropic', 'google']) {
    test(
      '$provider canary closes its owned HTTP client after failures',
      () async {
        final client = _FailingClient();
        final result = await HttpOverrides.runZoned(
          () => runProviderCanary(
            ProviderCanaryConfig(name: provider, apiKey: 'test', model: 'test'),
            checks: ['text', 'tool-loop'],
            log: (_) {},
          ),
          createHttpClient: (_) => client,
        );
        expect(result, (passed: 0, failed: 2));
        expect(client.requests, 2);
        expect(client.closes, 1);
      },
    );
  }
}

class _FailingClient implements HttpClient {
  var requests = 0;
  var closes = 0;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    requests++;
    throw const SocketException('offline canary failure');
  }

  @override
  void close({bool force = false}) => closes++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
