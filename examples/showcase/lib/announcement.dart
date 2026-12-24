import 'dart:async';

import 'package:flutter/widgets.dart';

/// Lets a screen reader say something once.
///
/// It reads a live region again when that comes back from behind a sheet or the
/// drawer, so nothing may stay one. Android reads only what is on the screen.
class Announcement extends StatefulWidget {
  const Announcement({
    super.key,
    required this.about,
    this.isNew = false,
    required this.builder,
  });

  /// What there is news about: another value is news, and null is none.
  final Object? about;

  /// Whether the first [about] is news too.
  final bool isNew;

  /// Builds a live region while the argument is true.
  final Widget Function(bool isNews) builder;

  @override
  State<Announcement> createState() => _AnnouncementState();
}

class _AnnouncementState extends State<Announcement> {
  var _isNews = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.isNew) _announce();
  }

  @override
  void didUpdateWidget(Announcement oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.about != oldWidget.about) _announce();
  }

  void _announce() {
    _timer?.cancel();
    _isNews = widget.about != null;
    if (!_isNews) return;
    _timer = Timer(
      const Duration(seconds: 2),
      () => setState(() => _isNews = false),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_isNews);
}

/// Says once that a page is complete, which ends what "Writing the page" began.
///
/// The page can be longer than the screen, so [child] is something that is
/// always in sight, not the end of the page.
class PageComplete extends StatelessWidget {
  const PageComplete({super.key, required this.page, required this.child});

  /// What identifies the page, or null while there is none.
  final Object? page;
  final Widget child;

  @override
  Widget build(BuildContext context) => Announcement(
    about: page,
    builder: (isNews) => Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: isNews,
      label: isNews ? 'The page is complete.' : null,
      child: child,
    ),
  );
}
