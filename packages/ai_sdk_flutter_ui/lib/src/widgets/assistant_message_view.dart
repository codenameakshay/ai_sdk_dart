import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';

import 'material_host.dart';
import 'message_media.dart';
import 'reasoning_view.dart';
import 'scaffold_transcript.dart';
import 'source_citations.dart';
import 'tool_approval_card.dart';
import 'tool_call_card.dart';
import 'ui_strings.dart';
import 'content_direction.dart';

/// Signature for rendering a text segment of an assistant message. Use it to
/// plug in a markdown renderer of your choice — the package stays dependency
/// free and renders plain selectable text by default.
typedef AssistantTextBuilder =
    Widget Function(BuildContext context, String text);

/// Signature for the approve/deny callbacks of an inline tool-approval request.
typedef ToolApprovalCallback =
    void Function(
      LanguageModelV4ToolApprovalRequestPart request,
      String? reason,
    );

/// Renders a full assistant turn by walking a [ModelMessage]'s content parts
/// and dispatching each to the right widget:
///
/// - text → [textBuilder] (markdown slot) or selectable text
/// - reasoning → [ReasoningView]
/// - tool call → [ToolCallCard] (paired with a matching [toolResults] entry)
/// - tool-approval request → [ToolApprovalCard] (when approval callbacks are set)
/// - image → [MessageImage]
/// - file → [MessageAttachment]
/// - reasoning file → [MessageReasoningFileAttachment]
/// - source → collected into a single trailing [SourceCitations]
///
/// When the message has no `parts` (plain text path), its `content` is rendered
/// as a single text segment. Pure presentation: it themes via
/// `Theme.of(context)` and reads only its inputs.
class AssistantMessageView extends StatelessWidget {
  /// Creates a view of one [message].
  const AssistantMessageView({
    super.key,
    required this.message,
    this.textBuilder,
    this.toolResults = const [],
    this.onSourceTap,
    this.onFileTap,
    this.onToolApprove,
    this.onToolDeny,
    this.remoteImageProviderBuilder,
    this.spacing = 8,
  });

  /// The assistant message to render.
  final ModelMessage message;

  /// Optional renderer for text segments (e.g. a markdown widget). Defaults to
  /// selectable text.
  final AssistantTextBuilder? textBuilder;

  /// Tool results to pair with tool-call parts by `toolCallId`. The second call
  /// with an id has the second result with it.
  final List<LanguageModelV4ToolResultPart> toolResults;

  /// Called when a source citation chip is tapped.
  final void Function(LanguageModelV4SourcePart source)? onSourceTap;

  /// Called when a file attachment is tapped.
  final void Function(LanguageModelV4FilePart file)? onFileTap;

  /// Called when an inline tool-approval request is approved. When both this
  /// and [onToolDeny] are null, approval requests render as plain tool cards.
  final ToolApprovalCallback? onToolApprove;

  /// Called when an inline tool-approval request is denied.
  final ToolApprovalCallback? onToolDeny;

  /// Opts in to loading URL-backed images after host-side validation.
  /// Remote images are blocked by default.
  final RemoteImageProviderBuilder? remoteImageProviderBuilder;

  /// Vertical gap between rendered segments.
  final double spacing;

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    final children = <Widget>[];

    final parts = message.parts;
    if (parts == null) {
      final text = message.content ?? '';
      if (text.isNotEmpty) children.add(_text(context, text));
    } else {
      final sources = <LanguageModelV4SourcePart>[];
      final seenCalls = <String, int>{};
      for (final part in parts) {
        switch (part) {
          case LanguageModelV4TextPart(:final text):
            if (text.isNotEmpty) children.add(_text(context, text));
          case LanguageModelV4ReasoningPart(:final text):
            children.add(ReasoningView(text: text));
          case LanguageModelV4ToolCallPart():
            final nth = seenCalls[part.toolCallId] =
                (seenCalls[part.toolCallId] ?? -1) + 1;
            children.add(_toolCall(context, part, _resultFor(part, nth)));
          case LanguageModelV4ToolApprovalRequestPart():
            children.add(_approval(part));
          case LanguageModelV4ImagePart():
            children.add(
              MessageImage(
                image: part,
                remoteImageProviderBuilder: remoteImageProviderBuilder,
              ),
            );
          case LanguageModelV4ReasoningFilePart():
            // Reasoning files have a distinct provider contract from user
            // attachments. Keep that distinction in the UI instead of
            // adapting the part to LanguageModelV4FilePart.
            children.add(MessageReasoningFileAttachment(file: part));
          case LanguageModelV4FilePart():
            children.add(
              MessageAttachment(
                file: part,
                onTap: onFileTap == null ? null : () => onFileTap!(part),
              ),
            );
          case LanguageModelV4SourcePart():
            sources.add(part);
          case LanguageModelV4DocumentSourcePart():
            children.add(_documentSource(context, part));
          case LanguageModelV4RedactedReasoningPart():
          case LanguageModelV4ToolResultPart():
          case LanguageModelV4ToolApprovalResponse():
          case LanguageModelV4OpaquePart():
            break; // not rendered inline
        }
      }
      if (sources.isNotEmpty) {
        children.add(SourceCitations(sources: sources, onTap: onSourceTap));
      }
    }

    if (children.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          children[i],
        ],
      ],
    );
  }

  Widget _text(BuildContext context, String text) {
    final builder = textBuilder;
    if (builder != null) {
      return Directionality(
        textDirection: contentDirection(text) ?? Directionality.of(context),
        child: Builder(builder: (context) => builder(context, text)),
      );
    }
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: text,
      readOnly: true,
      child: SelectionArea(
        contextMenuBuilder: hostedAreaMenu,
        child: Text(text, textDirection: contentDirection(text), style: style),
      ),
    );
  }

  Widget _toolCall(
    BuildContext context,
    LanguageModelV4ToolCallPart call,
    LanguageModelV4ToolResultPart? result,
  ) {
    final builder = ToolCallBuilderScope.of(context);
    if (builder == null) return ToolCallCard(call: call, result: result);
    // In a widget of its own, so that an error in it leaves the text of the
    // message. An [AssistantMessageView] in the card has default cards, or a
    // builder that returns one for the same call would never end.
    return Builder(
      builder: (context) => switch (builder(context, call, result)) {
        final card? => ToolCallBuilderScope(builder: null, child: card),
        null => ToolCallCard(call: call, result: result),
      },
    );
  }

  Widget _approval(LanguageModelV4ToolApprovalRequestPart part) {
    if (onToolApprove == null && onToolDeny == null) {
      return ToolCallCard(call: part.toolCall);
    }
    return ToolApprovalCard(
      request: part,
      onApprove: (reason) => onToolApprove?.call(part, reason),
      onDeny: (reason) => onToolDeny?.call(part, reason),
    );
  }

  Widget _documentSource(
    BuildContext context,
    LanguageModelV4DocumentSourcePart source,
  ) {
    final strings = AiSdkUiStringsScope.of(context);
    final mediaType = source.mediaType;
    final detail = mediaType.isEmpty ? null : mediaType;
    return Semantics(
      container: true,
      label: strings.documentSource(source.title),
      value: detail,
      child: Tooltip(
        message: detail == null ? source.title : strings.document(detail),
        child: Chip(
          avatar: const Icon(Icons.description_outlined, size: 16),
          label: Text(source.title),
        ),
      ),
    );
  }

  /// Some providers use a call's id again, and then the second call with it has
  /// the second result.
  LanguageModelV4ToolResultPart? _resultFor(
    LanguageModelV4ToolCallPart call,
    int nth,
  ) => toolResults
      .where((result) => result.toolCallId == call.toolCallId)
      .elementAtOrNull(nth);
}
