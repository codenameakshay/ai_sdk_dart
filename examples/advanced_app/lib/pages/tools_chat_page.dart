import 'dart:async';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../config.dart';

/// Tool-calling chat that renders the *whole* agentic turn with the prebuilt
/// widgets: [ChatMessageBubble] for text, [ToolCallCard] for each tool call +
/// its result, [ReasoningView] for the model's `<think>` reasoning,
/// [SourceCitations] for any sources, and [ToolApprovalCard] for tool calls
/// that require human-in-the-loop approval. Input is the prebuilt
/// [ChatComposer].
///
/// Unlike [ChatController] (which surfaces only the assistant's text), this
/// page drives [ToolLoopAgent] directly so it can read tool-call / tool-result
/// / reasoning / source events off the canonical `stream` and show them as
/// they arrive. It also demonstrates [toolWithContext] (a typed, bound
/// per-tool context), a request-level `approvalPolicyFor` selector, and
/// [ToolLoopAgent.maxToolConcurrency]. Canonical `onEnd`/`onStepEnd`
/// callbacks record aggregate usage (`result.usage`) alongside the final
/// step's own usage (`finalStep.usage`).
enum ToolsChatFixture { normal, approval, error, sourcesTool, longHistory }

typedef ToolsChatStreamRunner =
    Future<StreamTextResult> Function(
      List<ModelMessage> messages,
      ToolSet tools,
    );

class ToolsChatPage extends StatefulWidget {
  const ToolsChatPage({
    super.key,
    this.fixture,
    this.streamRunner,
    this.scrollController,
    this.testModel,
  });

  final ToolsChatFixture? fixture;
  final ToolsChatStreamRunner? streamRunner;
  final ScrollController? scrollController;

  /// When supplied, replaces the OpenAI-backed model so tests can drive the
  /// agent with no network access.
  final LanguageModelV4? testModel;

  @override
  State<ToolsChatPage> createState() => _ToolsChatPageState();
}

/// Application context bound to the `deleteFile` tool via [toolWithContext].
/// Kept out of provider messages and persistence — the executor receives it
/// directly, typed, without threading it through the model.
class _WorkspaceContext {
  const _WorkspaceContext(this.rootPath);
  final String rootPath;
}

/// Sensitive tools always require approval; everything else runs immediately.
ToolApprovalPolicy? _approvalPolicyFor(String toolName, Object input) =>
    toolName == 'deleteFile' ? ToolApprovalPolicy.always : null;

class _ToolsChatPageState extends State<ToolsChatPage> {
  late final _openAi = OpenAIProvider(apiKey: openAiApiKey);
  // extractReasoningMiddleware turns `<think>…</think>` spans into reasoning
  // parts, so the model's chain-of-thought shows up in the ReasoningView.
  late final LanguageModelV4 _model =
      widget.testModel ??
      wrapLanguageModel(
        model: _openAi.responses('gpt-6-luna'),
        middleware: [extractReasoningMiddleware(tagName: 'think')],
      );

  static const _instructions =
      'You are a helpful assistant. First think briefly inside '
      '<think></think> tags, then answer. Use the getWeather tool for weather '
      'questions, the calculate tool for arithmetic, and the deleteFile tool '
      'when asked to remove a file.';

  // Request-level approval policy (via approvalPolicyFor) + bounded tool
  // concurrency, both threaded through every call this agent makes.
  late final ToolLoopAgent _agent = ToolLoopAgent(
    model: _model,
    instructions: _instructions,
    tools: _tools,
    maxSteps: 5,
    maxToolConcurrency: 2,
    approvalPolicyFor: _approvalPolicyFor,
  );

  late ScrollController _scrollController;
  late bool _ownsScrollController;
  final List<ModelMessage> _history = [];
  final List<_Item> _items = [];
  final List<LanguageModelV4SourcePart> _pendingSources = [];
  final Map<String, LanguageModelV4ToolApprovalResponse> _approvalResponses =
      {};

  _TextItem? _currentAssistant;
  _ReasoningItem? _currentReasoning;
  CancellationToken? _cancellation;
  ToolApprovalReplay? _pendingReplay;
  List<LanguageModelV4ToolApprovalRequestPart> _pendingApprovals = const [];
  LanguageModelV4Usage? _aggregateUsage;
  LanguageModelV4Usage? _finalStepUsage;
  bool _streaming = false;
  bool _pinnedToBottom = true;
  bool _scrollScheduled = false;
  int _turn = 0;

  static final _weatherSchema = Schema<Map<String, dynamic>>(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'city': {'type': 'string'},
      },
      'required': ['city'],
    },
    fromJson: (j) => j,
  );

  static final _calcSchema = Schema<Map<String, dynamic>>(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'expression': {'type': 'string'},
      },
      'required': ['expression'],
    },
    fromJson: (j) => j,
  );

  static final _deleteFileSchema = Schema<Map<String, dynamic>>(
    jsonSchema: const {
      'type': 'object',
      'properties': {
        'path': {'type': 'string'},
      },
      'required': ['path'],
    },
    fromJson: (j) => j,
  );

  static final _tools = <String, Tool<dynamic, dynamic>>{
    'getWeather': tool<Map<String, dynamic>, String>(
      description: 'Get the current weather for a city.',
      inputSchema: _weatherSchema,
      execute: (input, _) async {
        final city = input['city']?.toString() ?? 'Unknown';
        return 'Sunny, 22°C in $city.';
      },
    ),
    'calculate': tool<Map<String, dynamic>, String>(
      description: 'Evaluate a simple math expression (e.g. 2+3*4).',
      inputSchema: _calcSchema,
      execute: (input, _) async {
        final expr = input['expression']?.toString() ?? '';
        try {
          return '$expr = ${_eval(expr)}';
        } catch (_) {
          return 'Could not evaluate: $expr';
        }
      },
    ),
    // A typed, bound context executor — the workspace root never appears in
    // provider messages, only the tool sees it. Always requires approval via
    // _approvalPolicyFor above.
    'deleteFile':
        toolWithContext<Map<String, dynamic>, String, _WorkspaceContext>(
          description: 'Delete a file from the workspace.',
          inputSchema: _deleteFileSchema,
          context: const _WorkspaceContext('/workspace'),
          execute: (input, workspace, _) async {
            final path = input['path']?.toString() ?? '';
            return 'Deleted ${workspace.rootPath}/$path';
          },
        ),
  };

  @override
  void initState() {
    super.initState();
    _ownsScrollController = widget.scrollController == null;
    _scrollController = widget.scrollController ?? ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pinnedToBottom = ScrollBottomPolicy.isNearBottomController(
        _scrollController,
      );
    });
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _openAi.dispose();
    if (_ownsScrollController) _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    if (_streaming || _pendingApprovals.isNotEmpty) return;
    setState(() {
      _history.add(ModelMessage(role: ModelMessageRole.user, content: text));
      _items.add(_TextItem(ModelMessageRole.user, text));
      _pendingSources.clear();
      _streaming = true;
      _currentAssistant = null;
      _currentReasoning = null;
    });
    _scheduleScrollToBottom();
    await _runTurn(() {
      if (widget.streamRunner != null) {
        return widget.streamRunner!(_history, _tools);
      }
      final cancellation = CancellationToken();
      _cancellation = cancellation;
      return _agent.stream(
        messages: _history,
        abortSignal: cancellation,
        // Canonical onEnd/onStepEnd: capture aggregate usage (all steps) vs.
        // the final step's own usage, and show both once the turn settles.
        onEnd: (event) => _aggregateUsage = event.usage,
        onStepEnd: (event) => _finalStepUsage = event.usage,
      );
    });
  }

  /// Runs one turn, draining [runner]'s canonical `stream` and then checking
  /// for pending tool approvals via `result.steps`. A stream error propagates
  /// out of the `await for` and is caught below.
  Future<void> _runTurn(
    Future<StreamTextResult> Function() runner, {
    ToolApprovalReplay? replayContext,
  }) async {
    final turn = ++_turn;
    try {
      final result = await runner();
      // The `text` future rejects on a streaming error; we surface errors via
      // the loop below, so swallow it to avoid an unhandled async error.
      result.text.then((_) {}, onError: (_) {});
      await for (final event in result.stream) {
        if (!mounted || turn != _turn) return;
        _onEvent(event);
      }
      final steps = await result.steps;
      if (!mounted || turn != _turn) return;
      final approvals = [
        for (final step in steps) ...step.toolApprovalRequests,
      ];
      if (approvals.isNotEmpty) {
        final response = await result.response;
        _pendingReplay = ToolApprovalReplay(
          messages: [
            if (replayContext != null) ...replayContext.messages,
            for (final message in response.messages)
              ModelMessage.fromProvider(
                LanguageModelV4Message(
                  role: message.role,
                  content: [
                    for (final part in message.content)
                      if (part is! LanguageModelV4ToolApprovalRequestPart) part,
                  ],
                ),
              ),
          ],
          requests: approvals,
        );
        if (!mounted) return;
        setState(() {
          _pendingApprovals = approvals;
          _currentAssistant = null;
          _currentReasoning = null;
          _streaming = false;
        });
        return;
      }
      final request = await result.request;
      final response = await result.response;
      if (!mounted || turn != _turn) return;
      if (replayContext == null) {
        _history
          ..clear()
          ..addAll([
            for (final message in [...request.messages, ...response.messages])
              ModelMessage.fromProvider(message),
          ]);
      } else {
        _history.addAll([
          ...replayContext.messages,
          for (final message in response.messages)
            ModelMessage.fromProvider(message),
        ]);
      }
      _finishTurn();
    } catch (err) {
      if (turn != _turn) return;
      _onError(err);
    }
  }

  void _respondToApproval(
    LanguageModelV4ToolApprovalRequestPart request, {
    required bool approved,
    String? reason,
  }) {
    if (!mounted ||
        !_pendingApprovals.contains(request) ||
        _approvalResponses.containsKey(request.approvalId)) {
      return;
    }
    _approvalResponses[request.approvalId] =
        LanguageModelV4ToolApprovalResponse(
          approvalId: request.approvalId,
          approved: approved,
          reason: reason,
          toolCallId: request.toolCall.toolCallId,
          toolName: request.toolCall.toolName,
          argumentsFingerprint: request.argumentsFingerprint,
          policyRevision: request.policyRevision,
        );
    if (_approvalResponses.length < _pendingApprovals.length) {
      setState(() {}); // Reflect the answered card while others remain.
      return;
    }
    final replay = _pendingReplay;
    final responses = [
      for (final pending in _pendingApprovals)
        _approvalResponses[pending.approvalId]!,
    ];
    _approvalResponses.clear();
    if (replay == null) return;
    setState(() {
      _pendingApprovals = const [];
      _streaming = true;
    });
    _scheduleScrollToBottom();
    unawaited(
      _runTurn(
        () => _agent.resume(
          messages: _history,
          replay: replay,
          toolApprovalResponses: responses,
          abortSignal: _cancellation,
          onEnd: (event) => _aggregateUsage = event.usage,
          onStepEnd: (event) => _finalStepUsage = event.usage,
        ),
        replayContext: replay,
      ),
    );
  }

  void _onEvent(StreamTextEvent event) {
    switch (event) {
      // Each new step starts a fresh assistant bubble / reasoning panel.
      case StreamTextStartStepEvent():
        _currentAssistant = null;
        _currentReasoning = null;
      case StreamTextTextDeltaEvent(:final delta):
        final item = _currentAssistant ??= _push(
          _TextItem(ModelMessageRole.assistant, ''),
        );
        if (_pendingSources.isNotEmpty) {
          item.sources.addAll(_pendingSources);
          _pendingSources.clear();
        }
        item.text += delta;
        _bump();
      case StreamTextReasoningDeltaEvent(:final delta):
        final item = _currentReasoning ??= _push(_ReasoningItem(''));
        item.text += delta;
        _bump();
      case StreamTextToolInputEndEvent(
        :final toolCallId,
        :final toolName,
        :final input,
      ):
        _currentAssistant = null;
        _push(
          _ToolItem(
            LanguageModelV4ToolCallPart(
              toolCallId: toolCallId,
              toolName: toolName,
              input: input,
            ),
          ),
        );
        _bump();
      case StreamTextToolResultEvent(:final toolResult):
        for (final item in _items) {
          if (item is _ToolItem &&
              item.call.toolCallId == toolResult.toolCallId) {
            item.result = toolResult;
          }
        }
        _bump();
      case StreamTextSourceEvent(:final source):
        final item = _currentAssistant;
        if (item == null) {
          _pendingSources.add(source);
        } else {
          item.sources.add(source);
        }
        _bump();
      case StreamTextErrorEvent(:final error):
        throw error;
      default:
        break;
    }
  }

  void _onError(Object err) {
    _cancellation = null;
    if (!mounted) return;
    setState(() {
      _streaming = false;
      _pendingApprovals = const [];
      _pendingReplay = null;
    });
    _showSnackBar('Error: $err');
  }

  void _finishTurn() {
    _cancellation = null;
    if (!mounted) return;
    setState(() {
      if (_currentAssistant != null && _pendingSources.isNotEmpty) {
        _currentAssistant!.sources.addAll(_pendingSources);
      } else if (_pendingSources.isNotEmpty) {
        _items.add(
          _SourcesItem(List<LanguageModelV4SourcePart>.from(_pendingSources)),
        );
      }
      _pendingSources.clear();
      _streaming = false;
      _currentAssistant = null;
      _currentReasoning = null;
      _pendingApprovals = const [];
      _pendingReplay = null;
    });
  }

  Future<void> _stop() async {
    _turn++;
    _cancellation?.cancel();
    _cancellation = null;
    if (!mounted) return;
    setState(() => _streaming = false);
  }

  void _clear() {
    _turn++;
    _cancellation?.cancel();
    _cancellation = null;
    _pendingReplay = null;
    _approvalResponses.clear();
    setState(() {
      _history.clear();
      _items.clear();
      _pendingSources.clear();
      _currentAssistant = null;
      _currentReasoning = null;
      _streaming = false;
      _pendingApprovals = const [];
      _aggregateUsage = null;
      _finalStepUsage = null;
    });
  }

  /// Add [item] to the transcript and return it (so callers can keep a handle).
  T _push<T extends _Item>(T item) {
    _items.add(item);
    return item;
  }

  void _bump() {
    if (mounted) setState(() {});
    _scheduleScrollToBottom();
  }

  void _scheduleScrollToBottom() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_pinnedToBottom || !_scrollController.hasClients) {
        return;
      }
      if (!_scrollController.position.hasContentDimensions) return;
      // An animation would take the list out of the user's hand.
      final direction = _scrollController.position.userScrollDirection;
      if (direction != ScrollDirection.idle) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.position.pixels).abs() <= 0.5) return;
      if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification.metrics.extentAfter <= 1) {
      _pinnedToBottom = true;
    } else if (notification is ScrollUpdateNotification &&
        (notification.scrollDelta ?? 0) < 0) {
      // However little: the user wants to read what is above.
      _pinnedToBottom = false;
    }
    if (notification is ScrollEndNotification) _scheduleScrollToBottom();
    return false;
  }

  void _onFixtureAction(String label) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(label), duration: const Duration(seconds: 1)),
    );
  }

  Widget _buildFixture(ToolsChatFixture fixture) {
    return switch (fixture) {
      ToolsChatFixture.normal => _FixtureScaffold(
        items: const [
          _FixtureBubble(
            role: ModelMessageRole.user,
            text: 'What can this page do?',
          ),
          _FixtureBubble(
            role: ModelMessageRole.assistant,
            text: 'Offline fixture reply',
          ),
        ],
        composer: ChatComposer(
          onSend: (_) {},
          hintText: 'Ask about weather or math…',
        ),
      ),
      ToolsChatFixture.approval => _FixtureScaffold(
        items: const [
          _FixtureBubble(
            role: ModelMessageRole.user,
            text: 'Delete q3.pdf from reports.',
          ),
        ],
        panels: [
          ToolApprovalCard(
            request: const LanguageModelV4ToolApprovalRequestPart(
              approvalId: 'approval-delete',
              toolCall: LanguageModelV4ToolCallPart(
                toolCallId: 'call-delete',
                toolName: 'deleteFile',
                input: {'path': '/Users/me/reports/q3.pdf'},
              ),
            ),
            onApprove: (_) => _onFixtureAction('Approved fixture action'),
            onDeny: (_) => _onFixtureAction('Denied fixture action'),
          ),
        ],
        composer: ChatComposer(
          onSend: (_) {},
          enabled: false,
          hintText: 'Approval pending…',
        ),
      ),
      ToolsChatFixture.error => _FixtureScaffold(
        items: const [
          _FixtureBubble(
            role: ModelMessageRole.user,
            text: 'Summarise my deploy notes.',
          ),
        ],
        panels: [
          ChatErrorView(
            error: StateError('Fixture request failed'),
            onRetry: () => _onFixtureAction('Retry'),
            onDismiss: () => _onFixtureAction('Dismissed fixture error'),
          ),
        ],
        composer: ChatComposer(
          onSend: (_) {},
          hintText: 'Ask about weather or math…',
        ),
      ),
      ToolsChatFixture.sourcesTool => _FixtureScaffold(
        items: const [
          _FixtureBubble(
            role: ModelMessageRole.user,
            text: 'What is the weather in Tokyo?',
          ),
          _FixtureReasoning(text: 'Use the weather tool and cite the source.'),
          _FixtureTool(
            call: LanguageModelV4ToolCallPart(
              toolCallId: 'call-weather',
              toolName: 'getWeather',
              input: {'city': 'Tokyo'},
            ),
            result: LanguageModelV4ToolResultPart(
              toolCallId: 'call-weather',
              toolName: 'getWeather',
              output: ToolResultOutputText('Sunny, 22°C in Tokyo.'),
            ),
          ),
          _FixtureBubble(
            role: ModelMessageRole.assistant,
            text: 'It is currently 22°C and sunny in Tokyo.',
          ),
        ],
        sources: const [
          LanguageModelV4SourcePart(
            id: 'source-weather',
            url: 'https://weather.example.com/tokyo',
            title: 'Example Weather Feed',
          ),
        ],
        composer: ChatComposer(
          onSend: (_) {},
          hintText: 'Ask about weather or math…',
        ),
      ),
      ToolsChatFixture.longHistory => _FixtureScaffold(
        items: List<_FixtureItem>.generate(
          12,
          (i) => _FixtureBubble(
            role: i.isEven ? ModelMessageRole.user : ModelMessageRole.assistant,
            text: 'Conversation history ${i + 1}',
          ),
        ),
        composer: ChatComposer(
          onSend: (_) {},
          hintText: 'Ask about weather or math…',
        ),
      ),
    };
  }

  void _showSnackBar(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final fixture = widget.fixture;
    if (fixture != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Tools Chat')),
        body: _buildFixture(fixture),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tools Chat'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Clear chat',
            onPressed: _clear,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _items.isEmpty
                ? const _EmptyState()
                : NotificationListener<ScrollNotification>(
                    onNotification: _handleScrollNotification,
                    child: ListView(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      children: [
                        for (final item in _items) _buildItem(item),
                        if (_aggregateUsage != null || _finalStepUsage != null)
                          _UsageComparisonRow(
                            aggregate: _aggregateUsage,
                            finalStep: _finalStepUsage,
                          ),
                      ],
                    ),
                  ),
          ),
          if (_pendingApprovals.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final request in _pendingApprovals)
                    ToolApprovalCard(
                      request: request,
                      onApprove: (reason) => _respondToApproval(
                        request,
                        approved: true,
                        reason: reason,
                      ),
                      onDeny: (reason) => _respondToApproval(
                        request,
                        approved: false,
                        reason: reason,
                      ),
                    ),
                ],
              ),
            ),
          ChatComposer(
            onSend: _send,
            isLoading: _streaming,
            enabled: _pendingApprovals.isEmpty,
            onStop: _stop,
            hintText: 'Ask about weather or math…',
          ),
        ],
      ),
    );
  }

  Widget _buildItem(_Item item) {
    return switch (item) {
      _TextItem() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChatMessageBubble(
            message: ModelMessage(role: item.role, content: item.text),
            isStreaming: _streaming && identical(item, _currentAssistant),
          ),
          if (item.role == ModelMessageRole.assistant &&
              item.sources.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: SourceCitations(sources: item.sources),
            ),
        ],
      ),
      _ReasoningItem() => Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.85,
          ),
          child: ReasoningView(text: item.text, initiallyExpanded: true),
        ),
      ),
      _ToolItem() => ToolCallCard(call: item.call, result: item.result),
      _SourcesItem() => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 6),
        child: SourceCitations(sources: item.sources),
      ),
    };
  }

  // ── tiny arithmetic evaluator (supports + - * / and parentheses) ──────────

  static num _eval(String expr) {
    expr = expr.replaceAll(' ', '');
    if (expr.isEmpty) return 0;
    return _parseAdd(expr).$1;
  }

  static (num, int) _parseAdd(String s) {
    var n = _parseMul(s);
    var i = n.$2;
    while (i < s.length) {
      final c = s[i];
      if (c == '+') {
        final r = _parseMul(s.substring(i + 1));
        n = (n.$1 + r.$1, n.$2 + 1 + r.$2);
        i = n.$2;
      } else if (c == '-') {
        final r = _parseMul(s.substring(i + 1));
        n = (n.$1 - r.$1, n.$2 + 1 + r.$2);
        i = n.$2;
      } else {
        break;
      }
    }
    return n;
  }

  static (num, int) _parseMul(String s) {
    var n = _parsePrimary(s);
    var i = n.$2;
    while (i < s.length) {
      final c = s[i];
      if (c == '*') {
        final r = _parsePrimary(s.substring(i + 1));
        n = (n.$1 * r.$1, n.$2 + 1 + r.$2);
        i = n.$2;
      } else if (c == '/') {
        final r = _parsePrimary(s.substring(i + 1));
        n = (n.$1 / r.$1, n.$2 + 1 + r.$2);
        i = n.$2;
      } else {
        break;
      }
    }
    return n;
  }

  static (num, int) _parsePrimary(String s) {
    s = s.trimLeft();
    if (s.isEmpty) return (0, 0);
    if (s[0] == '(') {
      final r = _parseAdd(s.substring(1));
      return (r.$1, r.$2 + 2);
    }
    var i = 0;
    while (i < s.length &&
        (s[i].codeUnitAt(0) >= 48 && s[i].codeUnitAt(0) <= 57 || s[i] == '.')) {
      i++;
    }
    if (i == 0) return (0, 0);
    return (num.tryParse(s.substring(0, i)) ?? 0, i);
  }
}

// ── transcript item types ───────────────────────────────────────────────────

sealed class _Item {}

class _TextItem extends _Item {
  _TextItem(this.role, this.text);
  final ModelMessageRole role;
  String text;
  final List<LanguageModelV4SourcePart> sources = [];
}

class _ReasoningItem extends _Item {
  _ReasoningItem(this.text);
  String text;
}

class _ToolItem extends _Item {
  _ToolItem(this.call);
  final LanguageModelV4ToolCallPart call;
  LanguageModelV4ToolResultPart? result;
}

class _SourcesItem extends _Item {
  _SourcesItem(this.sources);
  final List<LanguageModelV4SourcePart> sources;
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.build_circle_outlined, size: 48, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            'Try "What\'s the weather in Tokyo?"\nor "What is 12 * (3 + 4)?"',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Shows the v3 usage split: [finalStep] is the last step's own token count,
/// while [aggregate] (`result.usage`) sums every step of the turn — they
/// differ once a turn used more than one step (e.g. a tool call + a reply).
class _UsageComparisonRow extends StatelessWidget {
  const _UsageComparisonRow({required this.aggregate, required this.finalStep});

  final LanguageModelV4Usage? aggregate;
  final LanguageModelV4Usage? finalStep;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (finalStep != null) ...[
            Text('Final step usage', style: labelStyle),
            const SizedBox(height: 2),
            UsageView(usage: finalStep!),
            const SizedBox(height: 8),
          ],
          if (aggregate != null) ...[
            Text('Aggregate usage (all steps)', style: labelStyle),
            const SizedBox(height: 2),
            UsageView(usage: aggregate!),
          ],
        ],
      ),
    );
  }
}

sealed class _FixtureItem {
  const _FixtureItem();
}

class _FixtureBubble extends _FixtureItem {
  const _FixtureBubble({required this.role, required this.text});

  final ModelMessageRole role;
  final String text;
}

class _FixtureReasoning extends _FixtureItem {
  const _FixtureReasoning({required this.text});

  final String text;
}

class _FixtureTool extends _FixtureItem {
  const _FixtureTool({required this.call, this.result});

  final LanguageModelV4ToolCallPart call;
  final LanguageModelV4ToolResultPart? result;
}

class _FixtureScaffold extends StatelessWidget {
  const _FixtureScaffold({
    required this.items,
    required this.composer,
    this.panels = const [],
    this.sources = const [],
  });

  final List<_FixtureItem> items;
  final Widget composer;
  final List<Widget> panels;
  final List<LanguageModelV4SourcePart> sources;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            children: [
              for (final panel in panels) ...[
                panel,
                const SizedBox(height: 12),
              ],
              for (final item in items) _buildFixtureItem(context, item),
              if (sources.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SourceCitations(sources: sources),
                ),
            ],
          ),
        ),
        composer,
      ],
    );
  }

  Widget _buildFixtureItem(BuildContext context, _FixtureItem item) {
    return switch (item) {
      _FixtureBubble() => ChatMessageBubble(
        message: ModelMessage(role: item.role, content: item.text),
      ),
      _FixtureReasoning() => Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.85,
          ),
          child: ReasoningView(text: item.text, initiallyExpanded: true),
        ),
      ),
      _FixtureTool() => ToolCallCard(call: item.call, result: item.result),
    };
  }
}
