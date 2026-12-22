/// Sends AI SDK Dart metrics to an OpenTelemetry endpoint over OTLP/HTTP.
///
/// See [OtlpHttpMetricSink]. It needs `dart:io`, so it does not run on the web.
library;

export 'src/otlp_http_metric_sink.dart';
