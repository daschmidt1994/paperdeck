import 'package:material_ui/material_ui.dart';

/// Minimal Markdown for release notes: headings, bullet lists (with wrapped continuation lines), paragraphs,
/// **bold**, `code` and links as text. HTML comments are dropped.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.source, {super.key});

  final String source;

  static final _inline = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
  static final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');
  static final _bracketed = RegExp(r'\[([^\]]+)\](?!\()');
  static final _comment = RegExp(r'<!--.*?-->', dotAll: true);
  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
  static final _bullet = RegExp(r'^[-*+]\s+(.*)$');

  /// Parsed blocks: (kind, level, text) with kind 'h', 'li' or 'p'.
  @visibleForTesting
  static List<(String, int, String)> blocks(String source) {
    final out = <(String, int, String)>[];
    final text = <String>[];
    String? kind;
    var level = 0;

    void flush() {
      if (kind != null && text.isNotEmpty) out.add((kind!, level, text.join(' ')));
      text.clear();
      kind = null;
    }

    for (final raw in source.replaceAll('\r\n', '\n').replaceAll(_comment, '').split('\n')) {
      final line = raw.trim();
      final heading = _heading.firstMatch(line);
      final bullet = _bullet.firstMatch(line);
      if (line.isEmpty) {
        flush();
      } else if (heading != null) {
        flush();
        out.add(('h', heading[1]!.length, heading[2]!));
      } else if (bullet != null) {
        flush();
        kind = 'li';
        text.add(bullet[1]!);
      } else {
        // A wrapped line continues the open bullet or paragraph.
        kind ??= 'p';
        text.add(line);
      }
    }
    flush();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final body = theme.bodyMedium!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        for (final (kind, level, text) in blocks(source))
          switch (kind) {
            'h' => Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text.rich(
                spans(
                  text,
                  (level <= 2 ? theme.titleMedium! : theme.titleSmall!).copyWith(fontWeight: FontWeight.w600),
                  context,
                ),
              ),
            ),
            'li' => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 20, child: Text('•', style: body)),
                Expanded(child: Text.rich(spans(text, body, context))),
              ],
            ),
            _ => Text.rich(spans(text, body, context)),
          },
      ],
    );
  }

  @visibleForTesting
  static TextSpan spans(String text, TextStyle style, BuildContext context) {
    final plain = text.replaceAllMapped(_link, (m) => m[1]!).replaceAllMapped(_bracketed, (m) => m[1]!);
    final children = <TextSpan>[];
    var pos = 0;
    for (final m in _inline.allMatches(plain)) {
      if (m.start > pos) children.add(TextSpan(text: plain.substring(pos, m.start)));
      children.add(
        m[1] != null
            ? TextSpan(
                text: m[1],
                style: const TextStyle(fontWeight: FontWeight.bold),
              )
            : TextSpan(
                text: m[2],
                style: const TextStyle(fontFamily: 'monospace'),
              ),
      );
      pos = m.end;
    }
    if (pos < plain.length) children.add(TextSpan(text: plain.substring(pos)));
    return TextSpan(style: style, children: children);
  }
}
