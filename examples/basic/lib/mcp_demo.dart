/// AI SDK Dart — MCP (Model Context Protocol) Example
///
/// Demonstrates using `ai_sdk_mcp` to:
///
///   1. Connect to an MCP server over HTTP (`StreamableHttpClientTransport`)
///      using the modern protocol strategy (`MCPProtocolMode.modern`)
///   2. Run the discovery handshake and discover the server's tools
///   3. Call a discovered tool directly
///   4. Hand the discovered `ToolSet` to `generateText` so the model can call
///      the MCP tools itself
///   5. Handle `MCPAmbiguousToolCompletionException` when a `tools/call`
///      response is lost in transit, and use `retryOnTransportFailure` only
///      for a call whose replay is safe
///
/// To keep the example self-contained and runnable with zero external setup, it
/// spins up a tiny in-process MCP server (a `dart:io` `HttpServer` speaking
/// MCP's JSON-RPC) and connects to it over loopback. In a real app you would
/// point the transport at a remote server URL instead — see [connectViaHttp]
/// below for the remote transport variant.
///
/// Note: stdio-based MCP servers (`StdioMCPTransport`) are desktop/native only;
/// this Streamable HTTP flow works everywhere `package:http` does, including
/// web.
///
/// Run:
///   dart run lib/mcp_demo.dart                          # discovery + tool call
///   dart run --define=OPENAI_API_KEY=sk-... lib/mcp_demo.dart    # also runs the LLM step
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_mcp/ai_sdk_mcp.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';

// ─── helpers ──────────────────────────────────────────────────────────────

void header(String title) {
  final bar = '─' * (title.length + 4);
  print('\n┌$bar┐');
  print('│  $title  │');
  print('└$bar┘');
}

// ─── entry point ────────────────────────────────────────────────────────────

Future<void> main() async {
  // 1. Start a local MCP server so the example runs with no external setup.
  final server = await _startMockMcpServer();
  final baseUrl = 'http://${server.address.address}:${server.port}/mcp';
  print('Mock MCP server listening at $baseUrl');

  // 2. Connect over HTTP using the modern stateless strategy: it probes
  //    `server/discover`, adds per-request protocol metadata, and skips MCP
  //    sessions and the GET/DELETE lifecycle requests legacy mode uses.
  final client = MCPClient(
    transport: StreamableHttpClientTransport(url: Uri.parse(baseUrl)),
    protocolMode: MCPProtocolMode.modern,
  );

  try {
    await client.initialize();
    print('✓ Connected and initialized.');

    // 3. Discover tools. `tools()` returns a `ToolSet` (Map<String, Tool>)
    //    ready to pass straight to generateText / streamText.
    final tools = await client.tools();
    header('Discovered MCP tools');
    for (final name in tools.keys) {
      print('  • $name');
    }

    // 4. Call a discovered tool directly — no LLM / API key required.
    header('Direct tool call');
    final weather = await client.callTool('getWeather', {'city': 'Tokyo'});
    print('getWeather(Tokyo) -> $weather');
    final dice = await client.callTool('rollDice', {'sides': 20});
    print('rollDice(20)      -> $dice');

    // 5. A lost `tools/call` response is ambiguous — the server may have
    //    already run it. The client does not auto-retry; it surfaces
    //    `MCPAmbiguousToolCompletionException` so the app can reconcile.
    header('Replay-unsafe failure (no automatic retry)');
    final unsafeClient = MCPClient(
      transport: ResponseLossTransport(),
      protocolMode: MCPProtocolMode.modern,
    );
    try {
      await unsafeClient.initialize();
      await unsafeClient.callTool('rollDice', {'sides': 6});
      print('unexpected: no ambiguity was raised');
    } on MCPAmbiguousToolCompletionException catch (e) {
      print(
        'Ambiguous completion for "${e.toolName}": the die may already have '
        'been rolled server-side. Reconcile before deciding whether to retry.',
      );
    } finally {
      await unsafeClient.close();
    }

    // Set `retryOnTransportFailure` only for a call whose replay is safe —
    // here a read-only lookup with no side effects.
    header('Replay-safe retry (idempotent read)');
    final safeClient = MCPClient(
      transport: ResponseLossTransport(),
      protocolMode: MCPProtocolMode.modern,
      reconnectPolicy: const MCPReconnectPolicy(
        maxAttempts: 1,
        initialDelayMs: 10,
        maxDelayMs: 10,
      ),
    );
    try {
      await safeClient.initialize();
      final recovered = await safeClient.callTool('getWeather', {
        'city': 'Paris',
      }, retryOnTransportFailure: true);
      print('getWeather(Paris) -> $recovered (recovered after retry)');
    } finally {
      await safeClient.close();
    }

    // 6. Hand the discovered tools to the model so it can call them itself.
    //    Requires an OpenAI key; the MCP steps above work without one.
    const apiKey = String.fromEnvironment('OPENAI_API_KEY');
    if (apiKey.isEmpty) {
      header('LLM step skipped');
      print(
        'Pass the key to let the model call the MCP tools via '
        'generateText:\n  make run-mcp OPENAI_API_KEY=sk-...',
      );
    } else {
      header('generateText with MCP tools');
      final result = await generateText(
        model: openai.responses('gpt-6-luna'),
        prompt: 'What is the weather in Paris, and roll a 6-sided die for me?',
        tools: tools,
        maxSteps: 5,
        onStepFinish: (step) {
          for (final call in step.toolCalls) {
            print('  → called ${call.toolName}(${jsonEncode(call.input)})');
          }
        },
      );
      print('\nAnswer: ${result.text}');
    }
  } on MCPException catch (e) {
    print('MCP error: ${e.message}');
  } finally {
    openai.dispose();
    await client.close();
    await server.close(force: true);
    print('\nDone.');
  }
}

/// Connect to a *remote* MCP server over Streamable HTTP (protocol 2025-06-18).
///
/// Shown for reference — `main` uses the same transport against the in-process
/// server.
///
/// ```dart
/// final client = await connectViaHttp(Uri.parse('https://example.com/mcp'));
/// final tools = await client.tools();
/// ```
Future<MCPClient> connectViaHttp(Uri endpoint) async {
  final client = MCPClient(
    transport: StreamableHttpClientTransport(url: endpoint),
  );
  try {
    await client.initialize();
    return client;
  } catch (_) {
    await client.close();
    rethrow;
  }
}

// ─── in-process mock MCP server (JSON-RPC over HTTP) ──────────────────────────

/// Tool descriptors advertised by `tools/list`. The descriptions document the
/// expected arguments so the model knows what to pass.
const _toolDescriptors = [
  {
    'name': 'getWeather',
    'description':
        'Get the current weather for a city. Argument: { "city": string }.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'city': {'type': 'string'},
      },
      'required': ['city'],
    },
  },
  {
    'name': 'rollDice',
    'description': 'Roll an N-sided die. Argument: { "sides": integer }.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'sides': {'type': 'integer'},
      },
      'required': ['sides'],
    },
  },
];

Future<HttpServer> _startMockMcpServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(_handleRequest);
  return server;
}

Future<void> _handleRequest(HttpRequest request) async {
  if (request.method == 'GET' || request.method == 'DELETE') {
    request.response.statusCode = HttpStatus.methodNotAllowed;
    await request.response.close();
    return;
  }
  if (request.method != 'POST') {
    request.response.statusCode = HttpStatus.methodNotAllowed;
    await request.response.close();
    return;
  }

  final body = await utf8.decoder.bind(request).join();
  Map<String, dynamic> rpc;
  try {
    rpc = (jsonDecode(body) as Map).cast<String, dynamic>();
  } catch (_) {
    request.response.statusCode = HttpStatus.badRequest;
    await request.response.close();
    return;
  }

  final method = rpc['method'] as String?;
  if (method == 'notifications/initialized') {
    request.response.statusCode = HttpStatus.accepted;
    await request.response.close();
    return;
  }

  final result = _dispatch(method, rpc['params']);
  final payload = jsonEncode({
    'jsonrpc': '2.0',
    'id': rpc['id'],
    'result': result,
  });

  request.response
    ..statusCode = HttpStatus.ok
    ..headers.contentType = ContentType.json
    ..write(payload);
  await request.response.close();
}

Object? _dispatch(String? method, Object? params) {
  switch (method) {
    case 'initialize':
      return {
        'protocolVersion': '2025-06-18',
        'capabilities': {'tools': <String, dynamic>{}},
        'serverInfo': {'name': 'mock-mcp-server', 'version': '1.0.0'},
      };
    case 'server/discover':
      return {
        'supportedVersions': [MCPClient.modernProtocolVersion],
        'serverInfo': {'name': 'mock-mcp-server', 'version': '1.0.0'},
      };
    case 'tools/list':
      return {'resultType': 'complete', 'tools': _toolDescriptors};
    case 'tools/call':
      final p = (params as Map?)?.cast<String, dynamic>() ?? const {};
      final args = (p['arguments'] as Map?)?.cast<String, dynamic>() ?? {};
      return {
        'resultType': 'complete',
        ..._callTool(p['name'] as String?, args),
      };
    default:
      return <String, dynamic>{'resultType': 'complete'};
  }
}

/// A transport that loses the response to the first `tools/call` it sees,
/// then answers normally. Simulates the "server may have already run the
/// tool" scenario that makes an unacknowledged `tools/call` ambiguous.
class ResponseLossTransport extends MCPTransport {
  var _toolCallAttempted = false;
  int executedToolCalls = 0;

  @override
  Future<JsonRpcResponse> send(JsonRpcRequest request) async {
    final result = _dispatch(request.method, request.params);
    if (request.method == 'tools/call') executedToolCalls++;
    if (request.method == 'tools/call' && !_toolCallAttempted) {
      _toolCallAttempted = true;
      throw MCPTransportException(
        method: request.method,
        uri: Uri.parse('mock://flaky-transport'),
        context: 'response lost',
      );
    }
    return JsonRpcResponse(result: result);
  }

  @override
  Future<void> sendNotification(JsonRpcNotification notification) async {}

  @override
  Future<void> close() async {}
}

Map<String, dynamic> _callTool(String? name, Map<String, dynamic> args) {
  final String text;
  switch (name) {
    case 'getWeather':
      final city = (args['city'] as String?) ?? 'Unknown';
      text = 'It is sunny and 24°C in $city.';
    case 'rollDice':
      final sides = ((args['sides'] as num?)?.toInt() ?? 6).clamp(1, 1000);
      final roll = Random().nextInt(sides) + 1;
      text = 'You rolled a $roll (1–$sides).';
    default:
      return {
        'content': [
          {'type': 'text', 'text': 'Unknown tool: $name'},
        ],
        'isError': true,
      };
  }
  return {
    'content': [
      {'type': 'text', 'text': text},
    ],
    'isError': false,
  };
}
