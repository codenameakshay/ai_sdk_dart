import 'package:material_ui/material_ui.dart';

import 'package:open_intelligent_ui_core/open_intelligent_ui_core.dart';
import 'package:open_intelligent_ui_core/components.dart';
// ignore: implementation_imports
import 'package:open_intelligent_ui_core/src/components/flex_row.dart'
    show relayoutRowsAround;
import 'html_document.dart';
import 'html_host.dart' as host;

/// `HtmlView(html, height?, title?)`: a sandboxed page for games and canvas.
///
/// The page may load images from any https host; `OpenUiServices.imageLoader`
/// does not see them.
Widget buildHtmlView(BuildContext context, OpenUiNode node) {
  if (node.props.incompleteProps.contains('html')) {
    return const SizedBox.shrink();
  }
  final raw = node.props.number('height');
  return HtmlPage(
    html: node.props.string('html') ?? '',
    fixedHeight: raw != null && raw > 0
        ? raw.toDouble().clamp(htmlViewMinHeight, htmlViewMaxHeight)
        : null,
    title: node.props.string('title'),
    streaming: node.isStreaming,
  );
}

class HtmlPage extends StatefulWidget {
  const HtmlPage({
    super.key,
    required this.html,
    required this.streaming,
    this.fixedHeight,
    this.title,
  });
  final String html;
  final bool streaming;
  final double? fixedHeight;
  final String? title;

  @override
  State<HtmlPage> createState() => _HtmlPageState();
}

class _HtmlPageState extends State<HtmlPage> {
  double? _measured;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    relayoutRowsAround(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    final title = widget.title == null || widget.title!.isEmpty
        ? OpenUiLocalizations.of(context).interactiveView
        : widget.title!;
    final Widget body;
    if (widget.streaming) {
      // A page that is still streaming would reload on every chunk.
      body = Center(
        child: Text(
          OpenUiLocalizations.of(context).preparingInteractiveView,
          style: TextStyle(
            fontSize: theme.typography.size(13),
            color: theme.muted,
          ),
        ),
      );
    } else if (host.canHostWebPages) {
      body = host.htmlPageHost(
        document: htmlViewDocument(
          widget.html,
          dark: theme.brightness == Brightness.dark,
          report: host.heightReport,
        ),
        onHeight: widget.fixedHeight != null
            ? (_) {}
            : (h) => setState(() => _measured = h),
      );
    } else {
      body = _Unsupported(
        icon: 'app-window',
        title: title,
        note: OpenUiLocalizations.of(context).interactiveViewUnsupported,
      );
    }
    return Semantics(
      container: true,
      label: title,
      child: Container(
        height: widget.fixedHeight ?? _measured ?? htmlViewStartHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: theme.canvas,
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(theme.radii.lg),
        ),
        child: body,
      ),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported({
    required this.icon,
    required this.title,
    required this.note,
  });
  final String icon;
  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final theme = OpenUiTheme.of(context);
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Glyph(icon, size: 24, color: theme.muted),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: theme.typography.semibold,
                  color: theme.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                note,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: theme.typography.size(12),
                  color: theme.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `YouTube(video, title?)`: an embedded video by id or URL. Where no web
/// view runs, a thumbnail that opens the video.
Widget buildYouTube(BuildContext context, OpenUiNode node) {
  final id = youTubeId(jsString(node.props['video'] ?? ''));
  if (id == null || node.props.incompleteProps.contains('video')) {
    return const SizedBox.shrink();
  }
  final title = node.props.string('title');
  final label = title == null || title.isEmpty
      ? OpenUiLocalizations.of(context).youTubeVideo
      : title;
  final Widget body = host.canHostWebPages
      ? host.youTubeHost(
          id: id,
          title: label,
          referrer: node.services.embedReferrer,
        )
      : Semantics(
          button: true,
          label: OpenUiLocalizations.of(context).playVideo(label),
          excludeSemantics: true,
          child: GestureDetector(
            onTap: () => node.services.openUrl(
              Uri.parse('https://www.youtube.com/watch?v=$id'),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Photo(
                  query: '',
                  src: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
                  aspectRatio: 16 / 9,
                  radius: 0,
                ),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: const BoxDecoration(
                      color: Color(0xCC000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Glyph(
                      'play',
                      size: 22,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
  final theme = node.theme;
  return AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(theme.radii.lg),
      child: ColoredBox(color: const Color(0xFF000000), child: body),
    ),
  );
}
