/// The body of the `## [version]` section of a Keep a Changelog file, or null when there is none or it is empty.
String? changelogSection(String changelog, String version) {
  final lines = changelog.replaceAll('\r\n', '\n').split('\n');
  final start = lines.indexWhere((line) => line.startsWith('## [$version]'));
  if (start < 0) return null;
  final rest = lines.skip(start + 1);
  // The link reference definitions at the end of the file do not belong to the last section.
  final body = rest
      .takeWhile((line) => !line.startsWith('## ') && !RegExp(r'^\[[^\]]+\]:\s').hasMatch(line))
      .join('\n')
      .trim();
  return body.isEmpty ? null : body;
}
