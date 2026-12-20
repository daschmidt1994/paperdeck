import 'package:material_ui/material_ui.dart';

/// Minimal Markdown for release notes: headings, bullet lists, paragraphs, **bold**, `code` and links as text.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.source, {super.key});

  final String source;

  static final _inline = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
  static final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final body = theme.bodyMedium!;
    final blocks = <Widget>[];
    final paragraph = <String>[];

    void flush() {
      if (paragraph.isEmpty) return;
      blocks.add(Text.rich(spans(paragraph.join(' '), body, context)));
      paragraph.clear();
    }

    for (final raw in source.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trim();
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
      final bullet = RegExp(r'^[-*+]\s+(.*)$').firstMatch(line);
      if (line.isEmpty) {
        flush();
      } else if (heading != null) {
        flush();
        final style = heading[1]!.length <= 2 ? theme.titleMedium! : theme.titleSmall!;
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text.rich(spans(heading[2]!, style.copyWith(fontWeight: FontWeight.w600), context)),
        ));
      } else if (bullet != null) {
        flush();
        blocks.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 20, child: Text('•', style: body)),
            Expanded(child: Text.rich(spans(bullet[1]!, body, context))),
          ],
        ));
      } else {
        paragraph.add(line);
      }
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: blocks);
  }

  @visibleForTesting
  static TextSpan spans(String text, TextStyle style, BuildContext context) {
    final plain = text.replaceAllMapped(_link, (m) => m[1]!);
    final children = <TextSpan>[];
    var pos = 0;
    for (final m in _inline.allMatches(plain)) {
      if (m.start > pos) children.add(TextSpan(text: plain.substring(pos, m.start)));
      children.add(m[1] != null
          ? TextSpan(text: m[1], style: const TextStyle(fontWeight: FontWeight.bold))
          : TextSpan(text: m[2], style: const TextStyle(fontFamily: 'monospace')));
      pos = m.end;
    }
    if (pos < plain.length) children.add(TextSpan(text: plain.substring(pos)));
    return TextSpan(style: style, children: children);
  }
}
