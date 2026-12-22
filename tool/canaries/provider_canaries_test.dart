import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:test/test.dart';

import 'provider_canaries.dart';

void main() {
  test('configuration requires a key and explicit model as a pair', () {
    expect(
      () => ProviderCanaryConfiguration.fromEnvironment({
        'OPENAI_API_KEY': 'present',
      }).configuredProviders,
      throwsFormatException,
    );
    expect(
      () => ProviderCanaryConfiguration.fromEnvironment({
        'OPENAI_CANARY_MODEL': 'account-model',
      }).configuredProviders,
      throwsFormatException,
    );
  });

  test('configuration trims values and keeps only configured providers', () {
    final configured = ProviderCanaryConfiguration.fromEnvironment({
      'OPENAI_API_KEY': ' key ',
      'OPENAI_CANARY_MODEL': ' model ',
    }).configuredProviders;

    expect(configured.map((provider) => provider.name), ['openai']);
    expect(configured.single.model, 'model');
    expect(configured.single.apiKey, 'key');
  });

  group('command line', () {
    test('sends nothing without --live', () async {
      final run = await _run(_FakeProvider(), arguments: const []);

      expect(run.exitCode, 0);
      expect(run.connections, 0);
      expect(run.output, contains('google:model-1'));
    });

    test('fails a live run that has no key and model', () async {
      final run = await _run(_FakeProvider(), environment: const {});

      expect(run.exitCode, 1);
      expect(run.output, contains('NOT RUN'));
    });

    test('rejects an unknown check or argument before connecting', () async {
      for (final argument in ['--checks=txt', '--checks=', '--Live']) {
        final run = await _run(
          _FakeProvider(),
          arguments: ['--live', argument],
        );
        expect(run.exitCode, 1, reason: argument);
        expect(run.connections, 0, reason: argument);
        expect(run.output, contains('Unknown'), reason: argument);
      }
    });

    test('runs only the selected checks', () async {
      final run = await _run(
        _FakeProvider(),
        arguments: ['--live', '--checks=stream,tool-loop'],
      );

      expect(run.exitCode, 0);
      expect(run.passed, ['stream', 'tool-loop']);
    });

    test('fails when no check ran', () async {
      final run = await _run(
        _FakeProvider(),
        arguments: ['--live', '--checks=speech'],
        environment: const {
          'GOOGLE_API_KEY': _key,
          'GOOGLE_CANARY_MODEL': 'model-1',
        },
      );

      expect(run.exitCode, 1);
      expect(run.output, contains('NOT RUN check=speech'));
      expect(run.passed, isEmpty);
    });

    test(
      'rejects unknown check names and blank config in runProviderCanary',
      () async {
        await expectLater(
          runProviderCanary(
            const ProviderCanaryConfig(name: 'google', apiKey: ' ', model: 'm'),
            log: (_) {},
          ),
          throwsArgumentError,
        );
        await expectLater(
          runProviderCanary(
            const ProviderCanaryConfig(
              name: 'google',
              apiKey: _key,
              model: 'm',
            ),
            checks: const ['not-a-check'],
            log: (_) {},
            connect: (_) => fail('should not connect'),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  test(
    'a healthy provider passes every check and reports its tokens',
    () async {
      final provider = _FakeProvider();
      final run = await _run(provider);

      expect(run.output, isNot(contains('FAIL')));
      expect(run.passed, canaryChecks.keys);
      expect(run.exitCode, 0);
      expect(provider.disposals, 1);
      // text 1, stream 1, object 1, two loops of 3, no-argument tool 2, replay
      // 1 + 2 + 1. The
      // cancelled stream, the unknown model and the speech report no usage. The
      // embedding call reports 5 input tokens.
      expect(
        run.lines.last,
        allOf(
          contains('passed=11 failed=0'),
          contains('requests=19 requestsWithoutUsage=3'),
          contains('inputTokens=155 outputTokens=105 reasoningTokens=45'),
        ),
      );
    },
  );

  test('the text check sends no system prompt', () async {
    final provider = _FakeProvider();
    await _run(provider, arguments: ['--live', '--checks=text']);

    expect(provider.calls.single.prompt.system ?? '', isEmpty);
  });

  group('a check fails, and the others still run, when', () {
    final cases = <String, (String, _FakeProvider, String)>{
      'the text is empty': (
        'text',
        _FakeProvider(answer: (_, text) => text == 'READY' ? '' : text),
        'not READY',
      ),
      'the stream is empty': (
        'stream',
        _FakeProvider(answer: (_, text) => text.contains('60') ? '' : text),
        'the text stream was empty',
      ),
      'the system prompt had no effect': (
        'stream',
        _FakeProvider(answer: (_, text) => text.replaceAll('HERON', '')),
        'the streamed text was incomplete',
      ),
      'the object has a wrong value': (
        'structured-output',
        _FakeProvider(answer: (_, text) => text.replaceAll('4417', '4418')),
        '4418',
      ),
      'no text comes before the cancellation': (
        'cancel-stream',
        _FakeProvider(answer: (_, text) => text.startsWith('one') ? '' : text),
        'no text came before the cancellation',
      ),
      'an unknown model answers': (
        'unknown-model',
        _FakeProvider(unknownModel: null),
        'a model that does not exist gave an answer',
      ),
      'the unknown model error does not name the model': (
        'unknown-model',
        _FakeProvider(
          unknownModel: const AiApiCallError('Not found', statusCode: 404),
        ),
        'status=404 message="Not found"',
      ),
      'the vectors are all the same': (
        'embeddings',
        _FakeProvider(
          vectors: const [
            [1, 0],
            [1, 0],
            [1, 0],
          ],
        ),
        'similar texts scored',
      ),
      'the audio is not a WAV file': (
        'speech',
        _FakeProvider(audio: Uint8List(100000)),
        'was not a WAV file',
      ),
      'the audio is silent': (
        'speech',
        _FakeProvider(audio: _wav(silent: true)),
        'the audio was silent',
      ),
      'the provider returns no signature': (
        'reasoning-replay',
        _FakeProvider(signature: null),
        'the replay proves nothing',
      ),
      'the replayed request lost the signature': (
        'reasoning-replay',
        _FakeProvider(sendsSignatures: false),
        'did not have every signature',
      ),
    };
    for (final MapEntry(key: name, value: (check, provider, message))
        in cases.entries) {
      test(name, () async {
        final run = await _run(provider);

        expect(run.failures.keys, [check]);
        expect(run.failures[check], contains(message));
        expect(run.passed, hasLength(canaryChecks.length - 1));
        expect(run.exitCode, 1);
      });
    }

    final toolFaults = <String, (List<_Call> Function(int results), Pattern)>{
      'no tool is called': (
        (_) => const [],
        RegExp(r'the tool calls were \[\], .* and the text was .*14F-heron'),
      ),
      'the first tool runs twice': (
        (results) => results == 0
            ? const [('get_ticket', {}), ('get_ticket', {})]
            : _healthyCalls(results - 1),
        RegExp('get_ticket.*get_ticket.*, not'),
      ),
      'the second tool gets a wrong ticket': (
        (results) => results == 1
            ? const [
                ('find_seat', {'ticket': 'TK-0000'}),
              ]
            : _healthyCalls(results),
        'TK-0000',
      ),
      'the tool input is not an object': (
        (results) =>
            results == 0 ? const [('get_ticket', '')] : _healthyCalls(results),
        'the get_ticket call failed: ',
      ),
    };
    for (final MapEntry(key: name, value: (toolCalls, message))
        in toolFaults.entries) {
      test(name, () async {
        final run = await _run(
          _FakeProvider(toolCalls: toolCalls),
          arguments: ['--live', '--checks=tool-loop,stream-tool-loop,text'],
        );

        expect(run.failures.keys, ['tool-loop', 'stream-tool-loop']);
        expect(run.failures.values, everyElement(contains(message)));
        expect(run.passed, ['text']);
      });
    }

    test('a streamed call without arguments has no input object', () async {
      final run = await _run(
        _FakeProvider(
          toolCalls: (results) =>
              results == 0 ? const [('get_ticket', '')] : const [],
        ),
        arguments: ['--live', '--checks=stream-no-argument-tool,text'],
      );

      expect(run.failures.keys, ['stream-no-argument-tool']);
      expect(run.failures.values.single, contains('not a JSON object'));
      expect(run.passed, ['text']);
    });

    test('the first tool uses the wrong argument key', () async {
      final run = await _run(
        _FakeProvider(
          toolCalls: (results) => results == 0
              ? const [
                  ('get_ticket', {'wrong': 'Ada'}),
                ]
              : _healthyCalls(results),
          keepToolInputs: true,
        ),
        arguments: ['--live', '--checks=stream-tool-loop,text'],
      );

      expect(run.failures.keys, ['stream-tool-loop']);
      expect(run.failures.values.single, contains('get_ticket null'));
      expect(run.passed, ['text']);
    });

    test('the stream sends only one non-empty chunk', () async {
      final run = await _run(
        _FakeProvider(singleChunkWithLeadingEmpty: true),
        arguments: ['--live', '--checks=stream,text'],
      );

      expect(run.failures.keys, ['stream']);
      expect(run.failures.values.single, contains('came in one chunk'));
      expect(run.passed, ['text']);
    });

    test('the stream hangs after cancellation', () async {
      final run = await runZoned(
        () => _run(
          _FakeProvider(hangOnCancel: true),
          arguments: ['--live', '--checks=cancel-stream,text'],
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, f) => parent.createTimer(
            zone,
            duration >= const Duration(seconds: 9) &&
                    duration <= const Duration(seconds: 10)
                ? const Duration(milliseconds: 20)
                : duration,
            f,
          ),
        ),
      );

      expect(run.failures.keys, ['cancel-stream']);
      expect(
        run.failures.values.single,
        contains('did not end within 10 seconds'),
      );
      expect(run.passed, ['text']);
    });

    test('the follow-up request lost a signature', () async {
      final run = await _run(
        _FakeProvider(dropFollowUpSignatures: true),
        arguments: ['--live', '--checks=reasoning-replay,text'],
      );

      expect(run.failures.keys, ['reasoning-replay']);
      expect(
        run.failures.values.single,
        contains('follow-up request did not have every signature'),
      );
      expect(run.passed, ['text']);
    });
  });

  test('reasoning-replay reads streamed OpenAI reasoning metadata', () async {
    final run = await _run(
      _FakeProvider(
        signature: null,
        streamedReasoningMetadata: const {
          'openai': {
            'raw': {
              'id': 'rs_openai_1',
              'type': 'reasoning',
              'encrypted_content': 'enc_openai_1',
            },
          },
        },
      ),
      arguments: ['--live', '--checks=reasoning-replay'],
      environment: const {
        'OPENAI_API_KEY': _key,
        'OPENAI_CANARY_MODEL': 'model-1',
      },
    );

    expect(run.exitCode, 0);
    expect(run.passed, ['reasoning-replay']);
    expect(run.output, contains('signatures=2'));
  });

  test(
    'a request with no token counts stays in requestsWithoutUsage',
    () async {
      final run = await _run(
        _FakeProvider(usage: const LanguageModelV4Usage()),
        arguments: ['--live', '--checks=structured-output'],
      );

      expect(run.exitCode, 0);
      expect(run.output, contains('requests=1 requestsWithoutUsage=1'));
    },
  );

  group('failure output', () {
    test('has the check, status, error type, code and message', () async {
      final run = await _run(
        _FakeProvider(
          error: const AiApiCallError(
            'max_tokens:\n  must be lower',
            statusCode: 400,
            type: 'invalid_request_error',
            code: 'too_big',
          ),
        ),
        arguments: ['--live', '--checks=text'],
      );

      expect(
        run.failures['text'],
        allOf(
          contains('error=AiApiCallError status=400'),
          contains('type=invalid_request_error code=too_big'),
          contains('message="max_tokens: must be lower"'),
          contains('provider=google model=model-1'),
          contains('requests=1 requestsWithoutUsage=1'),
        ),
      );
    });

    test('shows the last error behind a retry error', () async {
      final run = await _run(
        _FakeProvider(
          error: const AiApiCallError(
            'Overloaded',
            statusCode: 529,
            isRetryable: true,
          ),
        ),
        arguments: ['--live', '--checks=text,stream'],
      );

      expect(
        run.failures.values,
        everyElement(contains('status=529 message="Overloaded"')),
      );
    });

    final encodings = {
      'as it is': _key,
      'in lower case': _key.toLowerCase(),
      'URL-encoded': Uri.encodeQueryComponent(_key),
      'JSON-encoded': jsonEncode(_key),
      'base64-encoded': base64Encode(utf8.encode(_key)),
    };
    for (final MapEntry(key: form, value: key) in encodings.entries) {
      test('never has the key $form, wherever the error holds it', () async {
        final everywhere = AiApiCallError(
          'Bad key $key in the request',
          statusCode: 401,
          url: 'https://example.test/v1?key=$key',
          responseBody: '{"key":"$key"}',
          responseHeaders: {'x-api-key': key},
          type: 'type-$key',
          code: 'code-$key',
          cause: StateError('cause $key'),
        );
        final errors = <Object>[
          everywhere,
          AiRetryError(message: key, attempts: 1, lastError: everywhere),
          StateError('GET https://example.test/v1?key=$key'),
          // The cut at 500 characters falls inside the key.
          StateError('${'x' * 460}$key'),
        ];
        for (final error in errors) {
          final run = await _run(_FakeProvider(error: error));

          expect(run.failures, contains('text'));
          expect(run.failures, contains('stream'));
          expect(run.output, contains('<redacted>'));
          for (var i = 0; i + 8 <= key.length; i += 4) {
            expect(run.output, isNot(contains(key.substring(i, i + 8))));
          }
        }
      });
    }

    test('hides the shortened key that a provider echoes', () {
      for (final echo in ['sk-ant-api03-ab***yz', 'AIzaSy...9xYz']) {
        expect(
          redactSecrets('Incorrect API key: $echo', const []),
          'Incorrect API key: <redacted>',
        );
      }
      expect(redactSecrets('a risk-free task', const []), 'a risk-free task');
    });

    test('never has the key of an error that no check caught', () async {
      final run = await _run(
        _FakeProvider(),
        connect: (_) {
          Timer.run(() => throw StateError('late failure with $_key'));
          return _FakeProvider(answerDelay: Duration.zero).models;
        },
        arguments: ['--live', '--checks=text'],
      );

      expect(run.exitCode, 1);
      expect(
        run.output,
        contains('FAIL uncaught error=StateError message="Bad state: late'),
      );
      expect(run.output, contains('late failure with <redacted>'));
      expect(run.output, isNot(contains(_key)));
    });

    test('never has the key of a provider that did not fail', () async {
      const otherKey = 'other-provider-secret';
      final run = await _run(
        _FakeProvider(error: StateError(otherKey)),
        arguments: ['--live', '--checks=text'],
        environment: {..._environment, 'OTHER_API_KEY': otherKey},
      );

      expect(run.failures, contains('text'));
      expect(run.output, isNot(contains(otherKey)));
    });

    test('never leaks a cut key of another provider', () async {
      const otherKey = 'other-provider-secret-0123456789';
      final run = await _run(
        _FakeProvider(error: StateError('${'x' * 475}$otherKey')),
        arguments: ['--live', '--checks=text'],
        environment: {..._environment, 'OTHER_API_KEY': otherKey},
      );

      expect(run.failures, contains('text'));
      expect(run.output, contains('<redacted>'));
      for (var i = 0; i + 8 <= otherKey.length; i += 4) {
        expect(run.output, isNot(contains(otherKey.substring(i, i + 8))));
      }
    });

    test(
      'never leaks a key on a PASS line, including nested JSON and direct runs',
      () async {
        final run = await _run(
          _FakeProvider(
            answer: (_, text) => text.contains('4417')
                ? jsonEncode({
                    'orderId': 4417,
                    'items': [
                      {'name': 'mug $_key', 'quantity': 3},
                      {'name': 'teapot', 'quantity': 1},
                    ],
                  })
                : text,
          ),
          arguments: ['--live', '--checks=structured-output'],
        );

        expect(run.exitCode, 0);
        expect(run.passed, ['structured-output']);
        expect(run.output, contains('<redacted>'));
        for (var i = 0; i + 8 <= _key.length; i += 4) {
          expect(run.output, isNot(contains(_key.substring(i, i + 8))));
        }

        final directLines = <String>[];
        final directResult = await runProviderCanary(
          const ProviderCanaryConfig(
            name: 'google',
            apiKey: _key,
            model: 'model-1',
          ),
          checks: const ['text'],
          log: directLines.add,
          connect: (_) =>
              _FakeProvider(answer: (_, text) => 'READY $_key').models,
        );
        expect(directResult, (passed: 1, failed: 0));
        expect(directLines.join('\n'), contains('<redacted>'));
        expect(directLines.join('\n'), isNot(contains(_key)));
      },
    );

    test(
      'redacts path-encoded, base64url, unpadded base64, escaped-slash JSON, '
      'and case-varied or bullet-masked echoed keys',
      () {
        final jsonInner = jsonEncode(_key);
        final escapedSlash = jsonInner
            .substring(1, jsonInner.length - 1)
            .replaceAll('/', r'\/');
        final b64 = base64Encode(utf8.encode(_key));
        final b64Url = base64UrlEncode(utf8.encode(_key));
        for (final encoded in [
          Uri.encodeFull(_key),
          escapedSlash,
          b64.replaceAll('=', ''),
          b64Url,
          b64Url.replaceAll('=', ''),
        ]) {
          final redacted = redactSecrets('leaked: $encoded', const [_key]);
          expect(redacted, 'leaked: <redacted>', reason: encoded);
        }
        for (final echo in [
          'SK-ANT-API03-AB***YZ',
          'aizasy...9xyz',
          'sk-ab\u2022\u2022\u2022yz',
        ]) {
          expect(
            redactSecrets('Incorrect API key: $echo', const []),
            'Incorrect API key: <redacted>',
            reason: echo,
          );
        }
      },
    );

    test(
      'unwraps nested retry errors and keeps failure type and code on one line',
      () {
        const inner = AiApiCallError(
          'Rate limited',
          statusCode: 429,
          type: 'rate\nlimit',
          code: 'too\tmany',
        );
        final nested = AiRetryError(
          message: 'outer',
          attempts: 2,
          lastError: AiRetryError(
            message: 'middle',
            attempts: 1,
            lastError: inner,
          ),
        );
        final line = describeFailure(nested, const []);

        expect(line, isNot(contains('\n')));
        expect(
          line,
          allOf(
            contains('error=AiApiCallError status=429'),
            contains('type=rate limit code=too many'),
            contains('message="Rate limited"'),
          ),
        );
      },
    );
  });
}

/// Has characters that change when a URL or JSON encodes them.
const _key = r'Fake+Canary/Key"0123\456789=tail';

const _environment = {
  'GOOGLE_API_KEY': _key,
  'GOOGLE_CANARY_MODEL': 'model-1',
  'GOOGLE_CANARY_EMBEDDING_MODEL': 'embedding-1',
  'GOOGLE_CANARY_SPEECH_MODEL': 'speech-1',
};

class _Run {
  _Run(this.exitCode, this.lines, this.connections);

  final int exitCode;
  final List<String> lines;
  final int connections;

  String get output => lines.join('\n');

  List<String> get passed => [
    for (final line in lines)
      if (line.startsWith('PASS')) _check(line),
  ];

  Map<String, String> get failures => {
    for (final line in lines)
      if (line.startsWith('FAIL check=')) _check(line): line,
  };

  static String _check(String line) =>
      RegExp('check=([a-z-]+)').firstMatch(line)!.group(1)!;
}

Future<_Run> _run(
  _FakeProvider provider, {
  List<String> arguments = const ['--live'],
  Map<String, String> environment = _environment,
  CanaryModels Function(ProviderCanaryConfig config)? connect,
}) async {
  final lines = <String>[];
  var connections = 0;
  final exitCode = await runCanaryCommand(
    arguments,
    environment,
    lines.add,
    connect: (config) {
      connections++;
      return connect?.call(config) ?? provider.models;
    },
  );
  return _Run(exitCode, lines, connections);
}

typedef _Call = (String tool, Object input);

/// The calls of a model that has [results] tool results in its prompt.
List<_Call> _healthyCalls(int results) => switch (results) {
  0 => const [('get_ticket', {})],
  1 => const [
    ('find_seat', {'ticket': 'TK-7319'}),
  ],
  _ => const [],
};

/// Answers every check as a working provider does, except for the faults that
/// its arguments set.
class _FakeProvider {
  _FakeProvider({
    this.answer = _sameText,
    this.toolCalls = _healthyCalls,
    this.keepToolInputs = false,
    this.signature = 'signature-1',
    this.streamedReasoningMetadata,
    this.sendsSignatures = true,
    this.dropFollowUpSignatures = false,
    this.singleChunkWithLeadingEmpty = false,
    this.hangOnCancel = false,
    this.usage = const LanguageModelV4Usage(
      inputTokens: LanguageModelV4InputTokenUsage(total: 10),
      outputTokens: LanguageModelV4OutputTokenUsage(total: 7, reasoning: 3),
    ),
    this.unknownModel = const AiApiCallError(
      'model: model-1-does-not-exist',
      statusCode: 404,
    ),
    this.error,
    this.answerDelay,
    this.vectors = const [
      [1, 0],
      [0.9, 0.1],
      [0, 1],
    ],
    Uint8List? audio,
  }) : audio = audio ?? _wav();

  final String Function(LanguageModelV4CallOptions options, String text) answer;
  final List<_Call> Function(int results) toolCalls;
  final bool keepToolInputs;
  final String? signature;
  final ProviderMetadata? streamedReasoningMetadata;
  final bool sendsSignatures;
  final bool dropFollowUpSignatures;
  final bool singleChunkWithLeadingEmpty;
  final bool hangOnCancel;
  final LanguageModelV4Usage usage;
  final AiApiCallError? unknownModel;
  final Object? error;
  final Duration? answerDelay;
  final List<List<double>> vectors;
  final Uint8List audio;

  final calls = <LanguageModelV4CallOptions>[];
  int disposals = 0;

  static String _sameText(LanguageModelV4CallOptions _, String text) => text;

  CanaryModels get models => CanaryModels(
    language: (id) => _FakeLanguageModel(this, id),
    embedding: (_) => _FakeEmbeddingModel(this),
    speech: (_) => _FakeSpeechModel(this),
    dispose: () => disposals++,
  );

  List<LanguageModelV4ContentPart> reply(LanguageModelV4CallOptions options) {
    final parts = options.prompt.messages.expand((message) => message.content);
    final question = parts.whereType<LanguageModelV4TextPart>().last.text;
    if (options.tools.isNotEmpty && !question.contains('from memory')) {
      final results = parts.whereType<LanguageModelV4ToolResultPart>().length;
      final next = [
        for (final (name, input) in toolCalls(results))
          if (options.tools.whereType<LanguageModelV4FunctionTool>().where(
                (tool) => tool.name == name,
              )
              case final found when found.isNotEmpty)
            (
              name,
              !keepToolInputs &&
                      input is Map &&
                      '${found.single.inputSchema}'.contains('passenger')
                  ? {'passenger': 'Ada'}
                  : input,
            ),
      ];
      if (next.isNotEmpty) {
        return [
          if (options.reasoning != LanguageModelV4Reasoning.providerDefault)
            LanguageModelV4ReasoningPart(
              text: '',
              signature: signature,
              providerOptions: streamedReasoningMetadata,
            ),
          for (final (index, (tool, input)) in next.indexed)
            LanguageModelV4ToolCallPart(
              toolCallId: 'call-$results-$index',
              toolName: tool,
              input: input,
            ),
        ];
      }
    }
    final text = switch (question) {
      _ when question.contains('from memory') => 'It was TK-7319.',
      _ when options.tools.length == 1 => 'It is TK-7319.',
      _ when options.tools.isNotEmpty => '14F-heron',
      _ when question.contains('400') => 'one two three',
      _ when question.contains('4417') =>
        '{"orderId":4417,"items":[{"name":"mug","quantity":3},'
            '{"name":"teapot","quantity":1}]}',
      _ when options.prompt.system?.isNotEmpty == true => '1, 2, 60 HERON',
      _ => 'READY',
    };
    return [LanguageModelV4TextPart(text: answer(options, text))];
  }
}

class _FakeLanguageModel extends LanguageModelV4 {
  _FakeLanguageModel(this.fake, this.modelId);

  final _FakeProvider fake;

  @override
  final String modelId;

  @override
  String get provider => 'fake';

  MockLanguageModelV4 _respond(LanguageModelV4CallOptions options) {
    fake.calls.add(options);
    if (fake.error case final error?) throw error;
    if (modelId != 'model-1') {
      if (fake.unknownModel case final error?) throw error;
    }
    final content = fake.reply(options);
    return MockLanguageModelV4(
      response: content,
      finishReason: content.any((part) => part is LanguageModelV4ToolCallPart)
          ? LanguageModelV4FinishReason.toolCalls
          : LanguageModelV4FinishReason.stop,
      usage: fake.usage,
    );
  }

  LanguageModelV4RequestMetadata _request(LanguageModelV4CallOptions options) {
    final isFollowUp = options.prompt.messages.any(
      (message) => message.content.any(
        (part) =>
            part is LanguageModelV4TextPart &&
            part.text.contains('from memory'),
      ),
    );
    return LanguageModelV4RequestMetadata(
      body: {
        if (fake.sendsSignatures &&
            !(fake.dropFollowUpSignatures && isFollowUp))
          'signatures': [
            for (final message in options.prompt.messages)
              for (final part in message.content)
                if (part is LanguageModelV4ReasoningPart) ...[
                  part.signature,
                  part.providerOptions,
                ],
          ],
      },
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    if (fake.answerDelay case final delay?) await Future<void>.delayed(delay);
    final result = await _respond(options).doGenerate(options);
    return LanguageModelV4GenerateResult(
      content: result.content,
      finishReason: result.finishReason,
      usage: result.usage,
      request: _request(options),
    );
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final result = await _respond(options).doStream(options);
    return LanguageModelV4StreamResult(
      stream: _inPieces(result.stream, options),
      request: _request(options),
    );
  }

  /// Splits each text delta in two. The answer that the caller cancels stops
  /// after its first half and stays open.
  Stream<LanguageModelV4StreamPart> _inPieces(
    Stream<LanguageModelV4StreamPart> parts,
    LanguageModelV4CallOptions options,
  ) {
    final pieces = parts.expand((part) {
      if (part is! StreamPartTextDelta) return [part];
      if (fake.singleChunkWithLeadingEmpty) {
        return [StreamPartTextDelta(id: part.id, delta: ''), part];
      }
      if (part.delta.length < 2) return [part];
      final middle = part.delta.length ~/ 2;
      return [
        for (final delta in [
          part.delta.substring(0, middle),
          part.delta.substring(middle),
        ])
          StreamPartTextDelta(id: part.id, delta: delta),
      ];
    });
    final cancelled = options.prompt.messages.last.content.any(
      (part) => part is LanguageModelV4TextPart && part.text.contains('400'),
    );
    if (!cancelled) return pieces;
    // A controller, like the real adapters: a generator that waits forever
    // could not be cancelled.
    final open = StreamController<LanguageModelV4StreamPart>();
    if (fake.hangOnCancel) {
      open.onCancel = () => Completer<void>().future;
    }
    pieces.take(3).listen(open.add);
    return open.stream;
  }
}

class _FakeEmbeddingModel extends MockEmbeddingModelV2<String> {
  _FakeEmbeddingModel(this.fake) : super(embedding: const []);

  final _FakeProvider fake;

  @override
  Future<EmbeddingModelV2GenerateResult<String>> doEmbed(
    EmbeddingModelV2CallOptions<String> options,
  ) async {
    if (fake.error case final error?) throw error;
    return EmbeddingModelV2GenerateResult(
      embeddings: [
        for (final (index, value) in options.values.indexed)
          EmbeddingModelV2Embedding(
            value: value,
            embedding: fake.vectors[index],
          ),
      ],
      usage: const EmbeddingModelV2Usage(tokens: 5),
    );
  }
}

class _FakeSpeechModel implements SpeechModelV1 {
  _FakeSpeechModel(this.fake);

  final _FakeProvider fake;

  @override
  String get specificationVersion => 'v1';

  @override
  String get provider => 'fake';

  @override
  String get modelId => 'speech-1';

  @override
  Future<SpeechModelV1GenerateResult> doGenerate(
    SpeechModelV1CallOptions options,
  ) async {
    if (fake.error case final error?) throw error;
    return SpeechModelV1GenerateResult(
      audio: fake.audio,
      mediaType: 'audio/wav',
    );
  }
}

/// Two seconds of 16-bit mono audio at 8 kHz.
Uint8List _wav({bool silent = false}) {
  final bytes = Uint8List(44 + 32000)
    ..setAll(0, ascii.encode('RIFF'))
    ..setAll(8, ascii.encode('WAVE'));
  ByteData.sublistView(bytes).setUint32(28, 16000, Endian.little);
  if (!silent) {
    for (var i = 44; i < bytes.length; i++) {
      bytes[i] = i % 251;
    }
  }
  return bytes;
}
