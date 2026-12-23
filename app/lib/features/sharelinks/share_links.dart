/// Append the public route to the configured path, including any reverse proxy prefix.
String shareUrl(String baseUrl, String slug) {
  final base = Uri.parse(baseUrl);
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: [...base.pathSegments.where((s) => s.isNotEmpty), 'share', slug],
  ).toString();
}

enum LinkExpiry {
  day(1),
  week(7),
  month(30),
  never(null);

  const LinkExpiry(this.days);
  final int? days;

  DateTime? from(DateTime now) => days == null ? null : now.toUtc().add(Duration(days: days!));
}
