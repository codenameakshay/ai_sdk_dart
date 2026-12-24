import 'package:flutter/widgets.dart';

/// Makes a label from a [value], such as a tool's name.
typedef AiSdkUiFormatter = String Function(String value);

String _toolApprovalRequired(String toolName) =>
    'Tool approval required for $toolName';
String _documentSource(String title) => 'Document source: $title';
String _document(String mediaType) => '$mediaType document';
String _toolCall(String toolName) => 'Tool call: $toolName';

/// The labels of the chat widgets. They are English unless you change them.
///
/// Put a translation in an [AiSdkUiStringsScope] above the widgets. A label
/// that you give to a widget itself, such as [ChatComposer.hintText], wins over
/// it.
///
/// These texts are not part of it: the default title of [ReasoningView], the
/// labels of [UsageView], and the tooltip and screen reader text of a chip of
/// [SourceCitations].
class AiSdkUiStrings {
  /// Creates labels. What you leave out stays English.
  const AiSdkUiStrings({
    this.messageHint = 'Message…',
    this.attachFile = 'Attach file',
    this.sendMessage = 'Send message',
    this.stopResponse = 'Stop response',
    this.retry = 'Retry',
    this.dismiss = 'Dismiss',
    this.assistantTyping = 'Assistant is typing',
    this.assistantResponding = 'Assistant is responding…',
    this.approveToolCall = 'Approve the tool call to continue.',
    this.toolApprovalTitle = 'Approve tool call?',
    this.approve = 'Approve',
    this.deny = 'Deny',
    this.approvalReasonHint = 'Reason (optional)',
    this.userMessage = 'User message',
    this.assistantMessage = 'Assistant message',
    this.systemMessage = 'System message',
    this.toolMessage = 'Tool message',
    this.sources = 'Sources',
    this.scrollToLatest = 'Scroll to latest message',
    this.remoteImageBlocked = 'Remote image blocked',
    this.attachedImage = 'Attached image',
    this.imageFailedToLoad = 'Image failed to load',
    this.attachment = 'Attachment',
    this.openAttachment = 'Open attachment',
    this.reasoningAttachment = 'Reasoning attachment',
    this.copyMessage = 'Copy message',
    this.regenerateResponse = 'Regenerate response',
    this.goodResponse = 'Good response',
    this.badResponse = 'Bad response',
    this.toolError = 'Tool error',
    this.toolResult = 'Tool result',
    this.error = 'Error',
    this.result = 'Result',
    this.toolApprovalRequired = _toolApprovalRequired,
    this.documentSource = _documentSource,
    this.document = _document,
    this.toolCall = _toolCall,
    this.connectionFailed =
        'No connection to the server. Check your internet connection and try '
        'again.',
    this.requestFailed = 'Something went wrong. Please try again.',
    this.denied = 'Denied',
    this.toolDenied = 'Tool call denied',
  });

  /// The hint in an empty [ChatComposer].
  final String messageHint;

  /// The tooltip of the attach button in [ChatComposer].
  final String attachFile;

  /// The tooltip of the send button in [ChatComposer].
  final String sendMessage;

  /// The tooltip of the stop button in [ChatComposer].
  final String stopResponse;

  /// The retry button of [ChatErrorView].
  final String retry;

  /// The tooltip of the close button of [ChatErrorView].
  final String dismiss;

  /// What a screen reader says for a [TypingIndicator] without a label.
  final String assistantTyping;

  /// The status line of [AiChatScaffold] while an answer is under way.
  final String assistantResponding;

  /// The status line of [AiChatScaffold] while a tool call waits for the user.
  final String approveToolCall;

  /// The title of [ToolApprovalCard].
  final String toolApprovalTitle;

  /// The approve button of [ToolApprovalCard].
  final String approve;

  /// The deny button of [ToolApprovalCard].
  final String deny;

  /// The label of the reason field of [ToolApprovalCard], which it shows with
  /// [ToolApprovalCard.showReasonField].
  final String approvalReasonHint;

  /// What a screen reader says for a message of the user.
  final String userMessage;

  /// What a screen reader says for a message of the model.
  final String assistantMessage;

  /// What a screen reader says for a system message.
  final String systemMessage;

  /// What a screen reader says for a tool message.
  final String toolMessage;

  /// The heading of [SourceCitations].
  final String sources;

  /// The tooltip of [ScrollToBottomButton].
  final String scrollToLatest;

  /// What a screen reader says for an image from the web that [MessageImage]
  /// does not load.
  final String remoteImageBlocked;

  /// What a screen reader says for an image. The media type follows it.
  final String attachedImage;

  /// What a screen reader says for an image whose data cannot be used, such as
  /// broken base64. An image that only fails to decode is still read as
  /// [attachedImage].
  final String imageFailedToLoad;

  /// What a screen reader says before the name of a file.
  final String attachment;

  /// What a screen reader says that a tap on a file does.
  final String openAttachment;

  /// What a screen reader says for a file of the model's reasoning.
  final String reasoningAttachment;

  /// The tooltip of the copy button in [MessageActionsBar].
  final String copyMessage;

  /// The tooltip of the regenerate button in [MessageActionsBar].
  final String regenerateResponse;

  /// The tooltip of the thumbs-up button in [MessageActionsBar].
  final String goodResponse;

  /// The tooltip of the thumbs-down button in [MessageActionsBar].
  final String badResponse;

  /// What a screen reader says for the result of a failed tool. The visible
  /// label is [error].
  final String toolError;

  /// What a screen reader says for the result of a tool. The visible label is
  /// [result].
  final String toolResult;

  /// The heading above the result of a failed tool in [ToolCallCard].
  final String error;

  /// The heading above the result of a tool in [ToolCallCard].
  final String result;

  /// What a screen reader says for a [ToolApprovalCard]. It gets the tool's
  /// name.
  final AiSdkUiFormatter toolApprovalRequired;

  /// What a screen reader says for a document that the model cites. It gets the
  /// title.
  final AiSdkUiFormatter documentSource;

  /// The tooltip of a document that the model cites. It gets the media type.
  final AiSdkUiFormatter document;

  /// What a screen reader says for a [ToolCallCard]. It gets the tool's name.
  final AiSdkUiFormatter toolCall;

  /// Shown when a request did not reach the server, or its connection broke.
  final String connectionFailed;

  /// Shown when a server failed and wrote no text for the user.
  final String requestFailed;

  /// The heading of a tool card whose call the user, or a rule, did not allow.
  final String denied;

  /// What a screen reader says for [denied].
  final String toolDenied;
}

/// Gives the chat widgets below it other labels, for example in the user's
/// language.
///
/// ```dart
/// AiSdkUiStringsScope(
///   strings: const AiSdkUiStrings(sendMessage: 'Senden', retry: 'Wiederholen'),
///   child: AiChatScaffold(controller: chat, agent: agent),
/// )
/// ```
class AiSdkUiStringsScope extends InheritedWidget {
  /// Creates a scope. Keep one [strings] object, such as a constant: a new
  /// object rebuilds the widgets that use it.
  const AiSdkUiStringsScope({
    super.key,
    required this.strings,
    required super.child,
  });

  /// The labels for the widgets below.
  final AiSdkUiStrings strings;

  /// The labels of the nearest scope, or the English ones when there is none.
  /// The widget rebuilds when they change.
  static AiSdkUiStrings of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AiSdkUiStringsScope>();
    return scope?.strings ?? const AiSdkUiStrings();
  }

  @override
  bool updateShouldNotify(AiSdkUiStringsScope oldWidget) =>
      strings != oldWidget.strings;
}
