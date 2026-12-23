import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/sharelinks/share_links.dart';

void main() {
  test('share URLs retain the configured prefix and port with or without a trailing slash', () {
    for (final path in ['', '/paperless', '/proxy/my%20docs']) {
      final base = 'https://example.com:8443$path';
      for (final suffix in ['', '/']) {
        expect(shareUrl('$base$suffix', 'aB_4'), '$base/share/aB_4');
      }
    }
    expect(shareUrl('https://example.com', 'abc'), 'https://example.com/share/abc');
  });

  test('expiry uses full days from submission and never sends null as a date', () {
    final now = DateTime.parse('2026-12-31T23:59:00+02:00');
    expect(LinkExpiry.day.from(now), DateTime.utc(2027, 1, 1, 21, 59));
    expect(LinkExpiry.week.from(now), DateTime.utc(2027, 1, 7, 21, 59));
    expect(LinkExpiry.month.from(now), DateTime.utc(2027, 1, 30, 21, 59));
    expect(LinkExpiry.never.from(now), isNull);
  });
}
