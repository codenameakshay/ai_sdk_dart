import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

/// Runs the server of the root README, changed only as the texts say: with the
/// mock instead of a provider, and with `claimApproval` from the server guide.
void main() {
  final root = Directory('packages').existsSync()
      ? Directory.current
      : Directory('../..').absolute;
  List<String> samples(String path) => [
    for (final match in RegExp(
      r'```dart\n(.*?)```',
      dotAll: true,
    ).allMatches(File('${root.path}/$path').readAsStringSync()))
      match[1]!,
  ];

  /// The declaration of [name] in [code], up to the next empty line.
  String declaration(String code, String name) =>
      RegExp('final $name = .*?(?=\n\n)', dotAll: true).firstMatch(code)![0]!;

  final page = samples('README.md');
  final server = page.singleWhere((code) => code.contains('ChatHandler('));
  final app = page.singleWhere((code) => code.contains('runApp('));
  final claimApproval = samples(
    'packages/ai_sdk_server/README.md',
  ).singleWhere((code) => code.contains('Future<bool> claimApproval'));
  final secret = RegExp(
    r'CHAT_SECRET=(\S+)',
  ).firstMatch(File('${root.path}/README.md').readAsStringSync())![1]!;

  late Directory folder;
  late int port;
  Process? process;
  final log = StringBuffer();
  final output = StringBuffer();

  Future<void> start({
    bool claims = false,
    bool allowsOneQuestion = false,
    bool answersWithPages = false,
    bool speaksGerman = false,
    String? otherSecret,
  }) async {
    final file = File('${folder.path}/chat_server.dart');
    var code = server
        .replaceFirst(
          "import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';",
          "import 'package:ai_sdk_dart/test.dart';",
        )
        .replaceFirst(declaration(server, 'claude'), declaration(app, 'model'))
        .replaceAll('8080', '$port');
    if (claims) {
      code =
          '${code.replaceFirst('ChatHandler(', 'ChatHandler(claimApproval: claimApproval,')}\n$claimApproval';
    }
    if (speaksGerman) {
      final errorText = samples(
        'packages/ai_sdk_server/README.md',
      ).singleWhere((code) => code.contains('String? errorText'));
      code =
          '${code.replaceFirst('ChatHandler(', 'ChatHandler(errorText: errorText,')}\n$errorText';
    }
    if (answersWithPages) {
      // As "Answers as widgets" in the README says.
      final page = samples(
        'README.md',
      ).singleWhere((code) => code.contains('OpenUiChat('));
      code = code
          .replaceFirst(declaration(app, 'model'), declaration(page, 'model'))
          .replaceFirst(
            "import 'package:ai_sdk_server/io.dart';",
            "import 'package:ai_sdk_openui/intelligent_ui.dart';\n"
                "import 'package:ai_sdk_server/io.dart';",
          )
          .replaceFirst(
            'streamText(',
            'streamText(instructions: '
                'intelligentUi.systemPrompt(chatPrompt),',
          )
          // Shows what the model reads.
          .replaceFirst(
            'await chat.serve(request);',
            'await chat.serve(request); '
                'print(model.streamCalls.last.prompt.system);',
          );
    }
    if (allowsOneQuestion) {
      // As "Rate limits and spending" in the guide says.
      code = code.replaceFirst(
        'run: (turn) => streamText(',
        'run: (turn) => '
            'turn.messages.last.role == ModelMessageRole.user && ++asked > 1 '
            "? throw const ChatException('One question a day.') : streamText(",
      );
      code = '$code\nvar asked = 0;';
    }
    file.writeAsStringSync(code);
    final started = process = await Process.start(
      Platform.resolvedExecutable,
      ['--packages=${root.path}/.dart_tool/package_config.json', file.path],
      environment: {'CHAT_SECRET': otherSecret ?? secret},
      workingDirectory: folder.path,
    );
    started.stderr.transform(utf8.decoder).listen(log.write);
    final listening = Completer<void>();
    started.stdout.transform(utf8.decoder).listen((text) {
      output.write(text);
      if (text.contains('Listening') && !listening.isCompleted) {
        listening.complete();
      }
    });
    await listening.future;
  }

  Future<void> stop() async {
    process?.kill();
    await process?.exitCode;
    process = null;
  }

  setUp(() async {
    log.clear();
    output.clear();
    folder = Directory.systemTemp.createTempSync('readme-server-');
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = free.port;
    await free.close();
  });
  tearDown(() async {
    await stop();
    folder.deleteSync(recursive: true);
  });

  Uri url() => Uri.parse('http://127.0.0.1:$port/chat');
  Future<Conversation> send(Conversation chat, {String token = 'demo'}) =>
      RemoteConversationTransport(
        endpoint: url(),
        authHeaders: () => {'Authorization': 'Bearer $token'},
        body: (chat) => {'id': chat.id},
      ).send(chat).last;
  final question = Conversation(
    id: 'chat-1',
    messages: [
      ConversationMessage(
        id: 'm1',
        role: ConversationRole.user,
        parts: [TextPart(id: 'p1', text: 'A table for two')],
      ),
    ],
  );
  Conversation approve(Conversation asked) => Conversation(
    id: asked.id,
    messages: [
      for (final message in asked.messages)
        ConversationMessage(
          id: message.id,
          role: message.role,
          metadata: message.metadata,
          parts: [
            for (final part in message.parts)
              if (part is ApprovalPart)
                ApprovalPart(
                  id: part.id,
                  approvalId: part.approvalId,
                  callId: part.callId,
                  toolName: part.toolName,
                  status: ApprovalStatus.approved,
                  extra: part.extra,
                  metadata: part.metadata,
                )
              else
                part,
          ],
        ),
    ],
  );
  Object? resultOf(Conversation chat) =>
      chat.messages.last.parts.whereType<ToolResultPart>().single.output;

  test('it asks before it books, and then books', () async {
    await start();
    final asked = await send(question);
    expect(
      asked.messages.last.parts.whereType<ApprovalPart>().single.status,
      ApprovalStatus.pending,
    );
    final booked = await send(approve(asked));
    expect(resultOf(booked), contains('Booked for 2.'));
    expect(booked.messages.last.parts.whereType<TextPart>(), isNotEmpty);
    expect(log.toString(), isEmpty);
  });

  test('a web page of this computer may call it, and no other', () async {
    await start();
    Future<Map<String, String>> preflight(String origin) async {
      final request = http.Request('OPTIONS', url())
        ..headers['origin'] = origin
        ..headers['access-control-request-method'] = 'POST';
      final client = http.Client();
      addTearDown(client.close);
      return (await client.send(request)).headers;
    }

    final allowed = await preflight('http://localhost:54321');
    expect(allowed['access-control-allow-origin'], 'http://localhost:54321');
    expect(allowed['access-control-allow-headers'], contains('authorization'));
    expect(
      await preflight('https://example.com'),
      isNot(contains('access-control-allow-origin')),
    );
  });

  test('a request without the token is refused', () async {
    await start();
    await expectLater(send(question, token: 'other'), throwsA(anything));
  });

  test('with errorText of the guide, a user reads German', () async {
    await start(speaksGerman: true);
    await expectLater(
      send(question, token: 'other'),
      throwsA(
        isA<RemoteProtocolException>().having(
          (error) => error.serverText,
          'serverText',
          'Bitte melde dich an.',
        ),
      ),
    );
    final asked = await send(question);
    await stop();
    await start(speaksGerman: true);
    expect(
      resultOf(await send(approve(asked))),
      'Da ist etwas schiefgegangen.',
    );
  });

  test('after a restart, a question that waited books nothing', () async {
    await start();
    final asked = await send(question);
    await stop();
    await start();
    expect(resultOf(await send(approve(asked))), isNot(contains('Booked')));
    expect(log.toString(), contains('claimApproval'));
  });

  test('with claimApproval of the guide, it is answered once', () async {
    await start(claims: true);
    final asked = await send(question);
    await stop();
    await start(claims: true);
    final answered = approve(asked);
    expect(resultOf(await send(answered)), contains('Booked for 2.'));
    expect(resultOf(await send(answered)), contains('already used'));
  });

  test(
    'a chat from before the server goes on without its tool calls',
    () async {
      await start();
      Conversation local({required bool withCall}) => Conversation(
        id: 'chat-1',
        messages: [
          ...question.messages,
          ConversationMessage(
            id: 'm2',
            role: ConversationRole.assistant,
            parts: [
              if (withCall) ...[
                ToolCallPart(
                  id: 'c',
                  callId: 'call-1',
                  name: 'bookTable',
                  arguments: const {'guests': 2},
                ),
                ToolResultPart(id: 'r', callId: 'call-1', output: 'Booked.'),
              ],
              TextPart(id: 'p2', text: 'Your table is booked.'),
            ],
          ),
          ConversationMessage(
            id: 'm3',
            role: ConversationRole.user,
            parts: [TextPart(id: 'p3', text: 'Another one')],
          ),
        ],
      );
      await expectLater(
        send(local(withCall: true)),
        throwsA(isA<RemoteProtocolException>()),
      );
      final answer = await send(local(withCall: false));
      expect(answer.messages.last.parts.whereType<ApprovalPart>(), isNotEmpty);
    },
  );

  test('it can teach the model the language of the pages', () async {
    await start(answersWithPages: true);
    final answer = await send(question);
    expect(
      answer.messages.last.parts.whereType<TextPart>().single.text,
      contains('root = Col([Title("Where to stay")'),
    );
    for (var i = 0; i < 50 && !'$output'.contains('Slider('); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect('$output', contains('Slider('), reason: 'the instructions');
    expect(log.toString(), isEmpty);
  });

  test('run can count questions, and an approval is not one', () async {
    await start(allowsOneQuestion: true);
    final asked = await send(question);
    expect(resultOf(await send(approve(asked))), contains('Booked for 2.'));
    final refused = await send(question);
    expect(refused.messages.last.metadata['error'], 'One question a day.');
    expect(log.toString(), isEmpty, reason: 'onError does not get it');
  });

  test('with another secret, a chat with tool calls is refused', () async {
    await start();
    final asked = await send(question);
    await stop();
    await start(otherSecret: 'another-secret-with-32-characters-in-it');
    await expectLater(send(approve(asked)), throwsA(anything));
  });

  test('the without-a-key server edit leaves no unused import', () {
    final readme = File('${root.path}/README.md').readAsStringSync();
    final note = RegExp(
      r'\*\*To try it without a key,\*\*[^\n]+',
    ).firstMatch(readme)![0]!;
    expect(note, contains('ai_sdk_anthropic'));
    expect(note, contains('package:ai_sdk_dart/test.dart'));
  });

  test('ai_sdk_remote keeps a server error on a denied call in the next '
      'request and notes it in its changelog', () async {
    await start();
    final asked = await send(question);
    await stop();
    await start();
    final denied = Conversation(
      id: asked.id,
      messages: [
        for (final message in asked.messages)
          ConversationMessage(
            id: message.id,
            role: message.role,
            metadata: message.metadata,
            parts: [
              for (final part in message.parts)
                if (part is ApprovalPart)
                  ApprovalPart(
                    id: part.id,
                    approvalId: part.approvalId,
                    callId: part.callId,
                    toolName: part.toolName,
                    status: ApprovalStatus.rejected,
                    extra: part.extra,
                    metadata: part.metadata,
                  )
                else
                  part,
            ],
          ),
      ],
    );
    final settled = await send(denied);
    expect(resultOf(settled), contains('question was no longer open'));
    // Sending a follow-up must preserve the server's signed error result, not
    // rewrite it as output-denied (which would fail verification).
    final followUp = Conversation(
      id: settled.id,
      messages: [
        ...settled.messages,
        ConversationMessage(
          id: 'm-next',
          role: ConversationRole.user,
          parts: [TextPart(id: 'p-next', text: 'Next')],
        ),
      ],
    );
    final nextAnswer = await send(followUp);
    expect(
      nextAnswer.messages.last.parts.whereType<ApprovalPart>(),
      isNotEmpty,
    );

    final changelog = File(
      '${root.path}/packages/ai_sdk_remote/CHANGELOG.md',
    ).readAsStringSync().split('\n## 3.3.1').first;
    expect(changelog, contains('denied'));
  });
}
