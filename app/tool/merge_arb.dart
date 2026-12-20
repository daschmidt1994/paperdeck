// Merges lib/l10n/parts/<feature>.<locale>.json into lib/l10n/app_<locale>.arb.
// Every feature keeps its strings in its own part file so parallel work never conflicts on one big file.
// Usage (from app/): dart run tool/merge_arb.dart [--check]
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final check = args.contains('--check');
  final parts = Directory('lib/l10n/parts').listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final byLocale = <String, Map<String, dynamic>>{};
  final owners = <String, String>{};
  for (final f in parts) {
    final name = f.uri.pathSegments.last; // feature.locale.json
    final pieces = name.split('.');
    if (pieces.length != 3) {
      stderr.writeln('Ignoring $name (expected <feature>.<locale>.json)');
      continue;
    }
    final locale = pieces[1];
    final map = byLocale.putIfAbsent(locale, () => {'@@locale': locale});
    final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    for (final e in data.entries) {
      final ownerKey = '$locale:${e.key}';
      if (map.containsKey(e.key)) {
        stderr.writeln('Duplicate key "${e.key}" in $name (already in ${owners[ownerKey]})');
        exitCode = 1;
      }
      owners[ownerKey] = name;
      map[e.key] = e.value;
    }
  }
  final template = byLocale['en'] ?? {};
  for (final entry in byLocale.entries) {
    if (entry.key == 'en') continue;
    for (final key in template.keys.where((k) => !k.startsWith('@'))) {
      if (!entry.value.containsKey(key)) {
        stderr.writeln('Missing translation "$key" for locale ${entry.key}');
        exitCode = 1;
      }
    }
    for (final key in entry.value.keys.where((k) => !k.startsWith('@'))) {
      if (!template.containsKey(key)) {
        stderr.writeln('Key "$key" in locale ${entry.key} does not exist in en');
        exitCode = 1;
      }
    }
  }
  const encoder = JsonEncoder.withIndent('  ');
  for (final entry in byLocale.entries) {
    final file = File('lib/l10n/app_${entry.key}.arb');
    final content = '${encoder.convert(entry.value)}\n';
    if (check) {
      if (!file.existsSync() || file.readAsStringSync() != content) {
        stderr.writeln('${file.path} is out of date: run dart run tool/merge_arb.dart');
        exitCode = 1;
      }
    } else {
      file.writeAsStringSync(content);
    }
  }
}
