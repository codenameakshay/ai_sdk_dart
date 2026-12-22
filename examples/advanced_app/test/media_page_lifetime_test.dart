import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:advanced_app/config.dart';
import 'package:advanced_app/media_error.dart';
import 'package:advanced_app/pages/multimodal_page.dart';
import 'package:advanced_app/pages/stt_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (speech, outcome) in [
    (false, 'removed'),
    (true, 'removed'),
    (true, 'model shut down'),
  ]) {
    testWidgets(
      outcome == 'removed'
          ? '${speech ? "transcription" : "multimodal"} closes its owned provider when removed'
          : 'transcription says so when its model was shut down',
      (tester) async {
        final client = _Client();
        await tester.runAsync(() async {
          final file = [
            File('docs/screenshots/adv_04_multimodal.png'),
            File('../../docs/screenshots/adv_04_multimodal.png'),
          ].firstWhere((file) => file.existsSync()).absolute;
          const picker = MethodChannel('plugins.flutter.io/image_picker');
          const recorder = MethodChannel('com.llfbandit.record/messages');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            picker,
            (_) async => file.path,
          );
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            recorder,
            (call) async {
              if (call.method == 'create') {
                final id = (call.arguments as Map)['recorderId'];
                tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                  MethodChannel('com.llfbandit.record/events/$id'),
                  (_) async => null,
                );
              }
              return switch (call.method) {
                'hasPermission' => true,
                'stop' => file.path,
                _ => null,
              };
            },
          );
          try {
            await HttpOverrides.runZoned(() async {
              await tester.pumpWidget(
                MaterialApp(
                  home: speech ? const SttPage() : const MultimodalPage(),
                ),
              );
              await tester.pump();
              if (speech) {
                await tester.tap(find.text('Start Recording'));
                for (
                  var i = 0;
                  i < 50 && find.text('Stop & Transcribe').evaluate().isEmpty;
                  i++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                  await tester.pump();
                }
                await tester.tap(find.text('Stop & Transcribe'));
              } else {
                await tester.tap(find.text('Gallery'));
                for (
                  var i = 0;
                  i < 50 &&
                      tester
                              .widget<FilledButton>(
                                find.widgetWithText(FilledButton, 'Analyze'),
                              )
                              .onPressed ==
                          null;
                  i++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                  await tester.pump();
                }
                await tester.enterText(
                  find.byType(TextField),
                  'What is shown?',
                );
                await tester.tap(find.text('Analyze'));
              }
              for (var i = 0; i < 50 && client.requests.isEmpty; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 20));
                await tester.pump();
              }
              expect(client.requests, hasLength(1));
              if (outcome == 'model shut down') {
                client.requests.single.replyModelNotFound();
                final message = find.textContaining('is not available');
                for (var i = 0; i < 50 && message.evaluate().isEmpty; i++) {
                  await Future<void>.delayed(const Duration(milliseconds: 20));
                  await tester.pump();
                }
                expect(
                  find.textContaining('The model "gpt-transcribe"'),
                  findsOneWidget,
                );
                expect(find.textContaining('AiApiCallError'), findsNothing);
                expect(find.byType(CircularProgressIndicator), findsNothing);
                expect(find.text('Start Recording'), findsOneWidget);
                await tester.pumpWidget(const SizedBox());
                await Future<void>.delayed(const Duration(milliseconds: 20));
                return;
              }
              await tester.pumpWidget(const SizedBox());
              await Future<void>.delayed(const Duration(milliseconds: 20));
              expect(client.closes, 1);
              expect(client.requests.single.aborted, isTrue);
            }, createHttpClient: (_) => client);
          } finally {
            client.close(force: true);
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              picker,
              null,
            );
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              recorder,
              null,
            );
          }
        });
        expect(tester.takeException(), isNull);
      },
      skip: openAiApiKey.isEmpty,
    );
  }

  testWidgets('transcription uploads recorded audio as m4a', (tester) async {
    final client = _Client();
    await tester.runAsync(() async {
      final file = [
        File('docs/screenshots/adv_04_multimodal.png'),
        File('../../docs/screenshots/adv_04_multimodal.png'),
      ].firstWhere((file) => file.existsSync()).absolute;
      const recorder = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(recorder, (
        call,
      ) async {
        if (call.method == 'create') {
          final id = (call.arguments as Map)['recorderId'];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel('com.llfbandit.record/events/$id'),
            (_) async => null,
          );
        }
        return switch (call.method) {
          'hasPermission' => true,
          'stop' => file.path,
          _ => null,
        };
      });
      try {
        await HttpOverrides.runZoned(() async {
          await tester.pumpWidget(const MaterialApp(home: SttPage()));
          await tester.pump();
          await tester.tap(find.text('Start Recording'));
          for (
            var i = 0;
            i < 50 && find.text('Stop & Transcribe').evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          await tester.tap(find.text('Stop & Transcribe'));
          for (
            var i = 0;
            i < 50 &&
                (client.requests.isEmpty || !client.requests.single.closed);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          final body = latin1.decode(client.requests.single.bodyBytes);
          expect(body, contains('filename="audio.m4a"'));
          expect(body, contains('audio/mp4'));
          await tester.pumpWidget(const SizedBox());
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }, createHttpClient: (_) => client);
      } finally {
        client.close(force: true);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        );
      }
    });
    expect(tester.takeException(), isNull);
  }, skip: openAiApiKey.isEmpty);

  testWidgets(
    'transcription resets recording when stop returns no file',
    (tester) async {
      await tester.runAsync(() async {
        const recorder = MethodChannel('com.llfbandit.record/messages');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          (call) async {
            if (call.method == 'create') {
              final id = (call.arguments as Map)['recorderId'];
              tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                MethodChannel('com.llfbandit.record/events/$id'),
                (_) async => null,
              );
            }
            return switch (call.method) {
              'hasPermission' => true,
              'stop' => null,
              _ => null,
            };
          },
        );
        try {
          await tester.pumpWidget(const MaterialApp(home: SttPage()));
          await tester.pump();
          await tester.tap(find.text('Start Recording'));
          for (
            var i = 0;
            i < 50 && find.text('Stop & Transcribe').evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          expect(find.text('Stop & Transcribe'), findsOneWidget);
          await tester.tap(find.text('Stop & Transcribe'));
          for (
            var i = 0;
            i < 50 && find.text('Start Recording').evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          expect(find.text('Start Recording'), findsOneWidget);
          expect(find.textContaining('No audio was recorded'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          await Future<void>.delayed(const Duration(milliseconds: 20));
        } finally {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            recorder,
            null,
          );
        }
      });
      expect(tester.takeException(), isNull);
    },
    skip: openAiApiKey.isEmpty,
  );

  testWidgets(
    'transcription stops waiting for a provider that never answers',
    (tester) async {
      final client = _Client();
      const recorder = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(recorder, (
        call,
      ) async {
        if (call.method == 'create') {
          final id = (call.arguments as Map)['recorderId'];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel('com.llfbandit.record/events/$id'),
            (_) async => null,
          );
        }
        return switch (call.method) {
          'hasPermission' => true,
          'stop' => '/fake/recording.m4a',
          _ => null,
        };
      });
      addTearDown(() {
        client.close(force: true);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        );
      });
      await IOOverrides.runZoned(
        () => HttpOverrides.runZoned(() async {
          await tester.pumpWidget(const MaterialApp(home: SttPage()));
          await tester.pump();
          await tester.tap(find.text('Start Recording'));
          await tester.pumpAndSettle();
          expect(find.text('Stop & Transcribe'), findsOneWidget);
          await tester.tap(find.text('Stop & Transcribe'));
          await tester.pump(const Duration(milliseconds: 1));
          expect(client.requests, hasLength(1));
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          await tester.pump(mediaRequestTimeout);
          await tester.pump();
          expect(find.textContaining('did not answer in time'), findsOneWidget);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }, createHttpClient: (_) => client),
        createFile: (path) => _FakeAudioFile(path),
      );
    },
    skip: openAiApiKey.isEmpty,
  );

  testWidgets(
    'transcription recovers when stopping the recorder fails',
    (tester) async {
      await tester.runAsync(() async {
        const recorder = MethodChannel('com.llfbandit.record/messages');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          (call) async {
            if (call.method == 'create') {
              final id = (call.arguments as Map)['recorderId'];
              tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                MethodChannel('com.llfbandit.record/events/$id'),
                (_) async => null,
              );
            }
            if (call.method == 'stop') {
              throw PlatformException(code: 'record', message: 'device busy');
            }
            return switch (call.method) {
              'hasPermission' => true,
              _ => null,
            };
          },
        );
        try {
          await tester.pumpWidget(const MaterialApp(home: SttPage()));
          await tester.pump();
          await tester.tap(find.text('Start Recording'));
          for (
            var i = 0;
            i < 50 && find.text('Stop & Transcribe').evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          expect(find.text('Stop & Transcribe'), findsOneWidget);
          await tester.tap(find.text('Stop & Transcribe'));
          for (
            var i = 0;
            i < 50 && find.text('Start Recording').evaluate().isEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
          expect(find.text('Start Recording'), findsOneWidget);
          expect(
            find.textContaining('Could not stop the recording'),
            findsOneWidget,
          );
          expect(find.textContaining('PlatformException'), findsNothing);
          await tester.pumpWidget(const SizedBox());
          await Future<void>.delayed(const Duration(milliseconds: 20));
        } finally {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            recorder,
            null,
          );
        }
      });
      expect(tester.takeException(), isNull);
    },
    skip: openAiApiKey.isEmpty,
  );
}

class _Client extends Fake implements HttpClient {
  final requests = <_Request>[];
  var closes = 0;
  @override
  set idleTimeout(Duration value) {}
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Duration? get connectionTimeout => null;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    final request = _Request();
    requests.add(request);
    return request;
  }

  @override
  void close({bool force = false}) {
    closes++;
    for (final request in requests) {
      request.abort();
    }
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request() {
    _response.future.ignore();
  }

  final _response = Completer<HttpClientResponse>();
  final bodyBytes = <int>[];
  var aborted = false;
  var closed = false;
  @override
  HttpHeaders get headers => _Headers();
  @override
  set followRedirects(bool value) {}
  @override
  set maxRedirects(int value) {}
  @override
  set persistentConnection(bool value) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      bodyBytes.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() {
    closed = true;
    return _response.future;
  }

  void replyModelNotFound() => _response.complete(_ModelNotFound());
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    aborted = true;
    if (!_response.isCompleted) {
      _response.future.ignore();
      _response.completeError(const SocketException('closed'));
    }
  }
}

class _ModelNotFound extends StreamView<List<int>>
    implements HttpClientResponse {
  _ModelNotFound()
    : super(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'error': {'message': 'No such model.', 'code': 'model_not_found'},
            }),
          ),
        ),
      );

  @override
  int get statusCode => 404;
  @override
  String get reasonPhrase => 'Not Found';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  X509Certificate? get certificate => null;
  @override
  HttpHeaders get headers => _Headers();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) =>
      action('content-type', const ['application/json']);
}

class _FakeAudioFile extends Fake implements File {
  _FakeAudioFile(this.path);
  @override
  final String path;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(const [0, 1, 2]);
}
