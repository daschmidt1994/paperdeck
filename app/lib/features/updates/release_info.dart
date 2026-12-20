import 'dart:convert';

/// Repository the in-app updater checks. Releases carry `paperdeck-<abi>.apk` assets and a `SHA256SUMS` file.
const updateRepository = 'daschmidt1994/paperdeck';
const sha256SumsAsset = 'SHA256SUMS';
const universalApkAsset = 'paperdeck-universal.apk';

/// Semantic version `major.minor.patch` with an optional pre-release suffix; a leading `v` is tolerated.
class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch, {this.preRelease = false});

  final int major;
  final int minor;
  final int patch;
  final bool preRelease;

  static final _pattern = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$');

  /// Returns null for anything that is not a semantic version. Build metadata (`+4`) is ignored.
  static Version? tryParse(String? text) {
    final m = _pattern.firstMatch(text?.trim() ?? '');
    if (m == null) return null;
    return Version(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), preRelease: m[4] != null);
  }

  @override
  int compareTo(Version other) {
    final core = [major, minor, patch].indexed
        .map((e) => e.$2.compareTo([other.major, other.minor, other.patch][e.$1]))
        .firstWhere((c) => c != 0, orElse: () => 0);
    if (core != 0) return core;
    if (preRelease == other.preRelease) return 0;
    return preRelease ? -1 : 1;
  }

  bool operator >(Version other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) => other is Version && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() => '$major.$minor.$patch';
}

class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.size, required this.url});

  final String name;
  final int size;
  final Uri url;
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tag,
    required this.notes,
    required this.assets,
    required this.htmlUrl,
    this.publishedAt,
  });

  final Version version;
  final String tag;
  final String notes;
  final DateTime? publishedAt;
  final Uri htmlUrl;
  final List<ReleaseAsset> assets;

  /// Parses a GitHub release object. Returns null for drafts, pre-releases and tags that are no semantic version.
  static ReleaseInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = json['tag_name'];
    final version = tag is String ? Version.tryParse(tag) : null;
    if (tag is! String || version == null || version.preRelease) return null;
    final html = json['html_url'];
    final assets = <ReleaseAsset>[];
    for (final a in json['assets'] is List ? json['assets'] as List : const []) {
      if (a is! Map || a['name'] is! String) continue;
      final url = Uri.tryParse('${a['browser_download_url']}');
      if (url == null || url.scheme != 'https') continue;
      assets.add(ReleaseAsset(name: a['name'] as String, size: a['size'] is int ? a['size'] as int : 0, url: url));
    }
    return ReleaseInfo(
      version: version,
      tag: tag,
      notes: json['body'] is String ? json['body'] as String : '',
      publishedAt: DateTime.tryParse('${json['published_at']}'),
      htmlUrl:
          Uri.tryParse(html is String ? html : '') ?? Uri.https('github.com', '/$updateRepository/releases/tag/$tag'),
      assets: assets,
    );
  }

  /// Raw release JSON as persisted between app starts.
  static ReleaseInfo? decode(String? stored) {
    if (stored == null) return null;
    try {
      return fromJson(jsonDecode(stored));
    } on FormatException {
      return null;
    }
  }

  ReleaseAsset? assetNamed(String name) {
    for (final a in assets) {
      if (a.name == name) return a;
    }
    return null;
  }

  /// The APK matching the first supported ABI of the device (in the device's preference order), else the universal APK.
  ReleaseAsset? apkFor(List<String> abis) {
    for (final abi in abis) {
      final asset = assetNamed('paperdeck-$abi.apk');
      if (asset != null) return asset;
    }
    return assetNamed(universalApkAsset);
  }
}

/// Parsed `SHA256SUMS` file in `sha256sum` format: `<hex>  <name>` (a `*` before the name marks binary mode).
class Sha256Sums {
  const Sha256Sums(this.entries);

  final Map<String, String> entries;

  factory Sha256Sums.parse(String text) {
    final entries = <String, String>{};
    final line = RegExp(r'^([0-9a-fA-F]{64}) [ *](.+)$');
    for (final raw in const LineSplitter().convert(text)) {
      final m = line.firstMatch(raw.trimRight());
      // Releases up to 0.1.5 listed `./name`; key entries by the bare file name.
      if (m != null) entries[m[2]!.split('/').last] = m[1]!.toLowerCase();
    }
    return Sha256Sums(entries);
  }

  String? operator [](String name) => entries[name];
}
