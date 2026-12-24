import 'package:flutter/widgets.dart';

/// Around the message list of an `AiChatScaffold`.
///
/// The scaffold shows the open questions below its list, so the list leaves out
/// the calls that wait for an answer. A list that an app uses by itself keeps
/// them.
class ScaffoldTranscript extends InheritedWidget {
  const ScaffoldTranscript({super.key, required super.child});

  static bool isAround(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ScaffoldTranscript>() != null;

  @override
  bool updateShouldNotify(ScaffoldTranscript oldWidget) => false;
}
