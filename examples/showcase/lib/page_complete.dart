import 'dart:async';

import 'package:flutter/widgets.dart';

/// Tells a screen reader that a page is complete, which ends what "Writing the
/// page" began. [child] is the line below the page.
class PageComplete extends StatefulWidget {
  const PageComplete({super.key, this.isNew = true, required this.child});

  /// Whether the user has waited for this page.
  final bool isNew;
  final Widget child;

  @override
  State<PageComplete> createState() => _PageCompleteState();
}

class _PageCompleteState extends State<PageComplete> {
  late var _isSaying = widget.isNew;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // A live region is read again when it comes back from behind a sheet or the
    // drawer, so it must not stay one.
    if (_isSaying) {
      _timer = Timer(
        const Duration(seconds: 2),
        () => setState(() => _isSaying = false),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: _isSaying,
    label: _isSaying ? 'The page is complete.' : null,
    child: widget.child,
  );
}
