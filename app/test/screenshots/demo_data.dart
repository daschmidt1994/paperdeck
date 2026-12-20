// Synthetic demo data for the README screenshots. Nothing here is real: names are made up, the host is an
// RFC 2606 example and every thumbnail is drawn by [paperPage].
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../helpers/fake_adapter.dart';

const demoBaseUrl = 'https://paperless.example.com';

class DemoTag {
  const DemoTag(this.id, this.name, this.color, this.count, {this.inbox = false});
  final int id;
  final String name, color;
  final int count;
  final bool inbox;
}

class DemoDoc {
  const DemoDoc(
    this.id,
    this.title,
    this.created, {
    this.correspondent,
    this.type,
    this.tags = const [],
    this.header = 0xFF3F6FA8,
    this.pages = 1,
    this.asn,
  });
  final int id;
  final String title, created;
  final int? correspondent, type, asn;
  final List<int> tags;
  final int header, pages;
}

const tags = [
  DemoTag(1, 'Rechnung', '#1976d2', 412),
  DemoTag(2, 'Steuer', '#7b1fa2', 187),
  DemoTag(3, 'Versicherung', '#00897b', 64),
  DemoTag(4, 'Auto', '#ef6c00', 52),
  DemoTag(5, 'Gesundheit', '#d81b60', 93),
  DemoTag(6, 'Wohnung', '#6d4c41', 138),
  DemoTag(7, 'Eingang', '#f9a825', 4, inbox: true),
];

const correspondents = {
  1: ('Wien Energie', 96),
  2: ('Wiener Städtische', 41),
  3: ('Finanzamt Österreich', 118),
  4: ('A1 Telekom', 87),
  5: ('Hausverwaltung Mayer', 63),
  6: ('Ordination Dr. Berger', 52),
  7: ('Muster GmbH', 74),
  8: ('Autohaus Huber', 19),
  9: ('Tierarztpraxis Lang', 12),
};

const documentTypes = {
  1: ('Rechnung', 412),
  2: ('Vertrag', 58),
  3: ('Bescheid', 73),
  4: ('Polizze', 24),
  5: ('Lohnzettel', 96),
  6: ('Befund', 41),
  7: ('Korrespondenz', 120),
};

const storagePaths = {
  1: ('Privat/{{ correspondent }}', 603),
  2: ('Steuer/{{ created_year }}', 187),
  3: ('Wohnung/{{ document_type }}', 138),
};

const documents = [
  DemoDoc(1, 'Stromrechnung Dezember 2026', '2026-12-15', correspondent: 1, type: 1, tags: [1, 6], header: 0xFFE53935, asn: 1241),
  DemoDoc(2, 'Kfz-Versicherung Polizze 2027', '2026-12-12', correspondent: 2, type: 4, tags: [3, 4], header: 0xFF00897B, pages: 3, asn: 1240),
  DemoDoc(5, 'Arztrechnung Dr. Berger', '2026-12-10', correspondent: 6, type: 1, tags: [5, 1], header: 0xFFD81B60, asn: 1239),
  DemoDoc(3, 'Lohnzettel November 2026', '2026-12-05', correspondent: 7, type: 5, tags: [2], header: 0xFF5E35B1, asn: 1238),
  DemoDoc(6, 'Handyrechnung A1 November', '2026-12-03', correspondent: 4, type: 1, tags: [1], header: 0xFFF57C00, pages: 2, asn: 1237),
  DemoDoc(4, 'Mietvertrag Hauptstraße 12', '2026-11-28', correspondent: 5, type: 2, tags: [6], header: 0xFF6D4C41, pages: 8, asn: 1236),
  DemoDoc(7, 'Einkommensteuerbescheid 2025', '2026-11-20', correspondent: 3, type: 3, tags: [2], header: 0xFF3949AB, pages: 4, asn: 1235),
  DemoDoc(8, 'Serviceintervall Rechnung', '2026-11-14', correspondent: 8, type: 1, tags: [4, 1], header: 0xFF546E7A, asn: 1234),
  DemoDoc(9, 'Haushaltsversicherung Polizze', '2026-11-02', correspondent: 2, type: 4, tags: [3, 6], header: 0xFF00897B, pages: 5, asn: 1233),
  DemoDoc(10, 'Befund Blutbild', '2026-10-28', correspondent: 6, type: 6, tags: [5], header: 0xFFD81B60, asn: 1232),
  DemoDoc(12, 'Betriebskostenabrechnung 2025', '2026-10-10', correspondent: 5, type: 1, tags: [6, 1], header: 0xFF6D4C41, pages: 2, asn: 1231),
  // Inbox
  DemoDoc(13, 'Scan 2026-12-19 14:02', '2026-12-19', tags: [7], header: 0xFF757575),
  DemoDoc(14, 'Zahlungserinnerung Tierarzt', '2026-12-18', correspondent: 9, type: 1, tags: [7], header: 0xFFE53935),
  DemoDoc(15, 'Heizungswartung Ankündigung', '2026-12-17', correspondent: 5, type: 7, tags: [7], header: 0xFF6D4C41),
  DemoDoc(16, 'Rechnung Internet Jänner', '2026-12-16', correspondent: 4, type: 1, tags: [7], header: 0xFFF57C00),
];

/// Saved views: every view filters by exactly one tag (rule 6) or the inbox (rule 5).
const savedViews = [
  (1, 'Rechnungen', 6, 1),
  (2, 'Steuer', 6, 2),
  (3, 'Versicherungen', 6, 3),
  (4, 'Kfz & Auto', 6, 4),
  (5, 'Posteingang', 5, 7),
];

/// Draws a paper page: white sheet, coloured header bar, grey text lines and a small block like an address.
Uint8List paperPage(DemoDoc doc) {
  const w = 300, h = 424;
  final page = img.Image(width: w, height: h, numChannels: 3);
  img.fill(page, color: img.ColorRgb8(250, 250, 248));
  final c = img.ColorRgb8((doc.header >> 16) & 0xFF, (doc.header >> 8) & 0xFF, doc.header & 0xFF);
  img.fillRect(page, x1: 0, y1: 0, x2: w, y2: 46, color: c);
  img.fillRect(page, x1: 22, y1: 14, x2: 22 + 90, y2: 30, color: img.ColorRgb8(255, 255, 255));
  final grey = img.ColorRgb8(196, 198, 204);
  final dark = img.ColorRgb8(120, 124, 134);
  // Address block.
  for (var i = 0; i < 3; i++) {
    img.fillRect(page, x1: 22, y1: 70 + i * 12, x2: 22 + 90 - i * 14, y2: 74 + i * 12, color: dark);
  }
  // Reference box on the right.
  img.fillRect(page, x1: 190, y1: 66, x2: 278, y2: 106, color: img.ColorRgb8(236, 238, 242));
  img.fillRect(page, x1: 198, y1: 74, x2: 262, y2: 78, color: grey);
  img.fillRect(page, x1: 198, y1: 86, x2: 246, y2: 90, color: grey);
  // Title and body text.
  img.fillRect(page, x1: 22, y1: 140, x2: 170 + (doc.id % 4) * 20, y2: 148, color: dark);
  var y = 168;
  var seed = doc.id * 7919;
  while (y < h - 40) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    final len = 190 + seed % 70;
    final gap = seed % 9 == 0;
    if (!gap) img.fillRect(page, x1: 22, y1: y, x2: 22 + len, y2: y + 4, color: grey);
    y += gap ? 10 : 14;
  }
  // Table-like rows near the bottom for invoices.
  img.fillRect(page, x1: 22, y1: h - 56, x2: w - 22, y2: h - 54, color: dark);
  img.fillRect(page, x1: w - 96, y1: h - 44, x2: w - 22, y2: h - 36, color: dark);
  return Uint8List.fromList(img.encodePng(page));
}

Map<String, dynamic> _doc(DemoDoc d) => {
  'id': d.id,
  'title': d.title,
  'correspondent': d.correspondent,
  'document_type': d.type,
  'storage_path': null,
  'tags': d.tags,
  'created': '${d.created}T00:00:00+01:00',
  'created_date': d.created,
  'modified': '${d.created}T09:30:00+01:00',
  'added': '${d.created}T09:30:00+01:00',
  'archive_serial_number': d.asn,
  'original_file_name': '${d.title}.pdf',
  'archived_file_name': '${d.title}.pdf',
  'mime_type': 'application/pdf',
  'page_count': d.pages,
  'owner': 1,
  'user_can_change': true,
  'notes': <Object>[],
  'custom_fields': <Object>[],
};

Set<int> _ids(String? v) => v == null || v.isEmpty ? {} : v.split(',').map(int.parse).toSet();

/// Applies the subset of list filters the demo screens use.
List<DemoDoc> _filter(Map<String, dynamic> q) {
  var list = [...documents];
  final all = _ids(q['tags__id__all'] as String?);
  final any = _ids(q['tags__id__in'] as String?);
  if (all.isNotEmpty) list = list.where((d) => all.every(d.tags.contains)).toList();
  if (any.isNotEmpty) list = list.where((d) => d.tags.any(any.contains)).toList();
  if (q['is_in_inbox'] == 'true') list = list.where((d) => d.tags.contains(7)).toList();
  if (q['is_in_inbox'] != 'true' && all.isEmpty && any.isEmpty) list = list.where((d) => !d.tags.contains(7)).toList();
  final ordering = (q['ordering'] as String?) ?? '-created';
  list.sort((a, b) => a.created.compareTo(b.created));
  if (ordering.startsWith('-')) list = list.reversed.toList();
  return list;
}

/// Registers every Paperless endpoint the screenshot screens call.
void registerPaperless(FakeAdapter a) {
  a.on(
    'GET',
    '/api/statistics/',
    (_) => FakeResponse(
      200,
      json: {
        'documents_total': 1248,
        'documents_inbox': 4,
        'inbox_tags': [7],
        'document_file_type_counts': [
          {'mime_type': 'application/pdf', 'mime_type_count': 1103},
          {'mime_type': 'image/jpeg', 'mime_type_count': 98},
          {'mime_type': 'image/png', 'mime_type_count': 31},
          {'mime_type': 'text/plain', 'mime_type_count': 16},
        ],
        'character_count': 2814420,
        'tag_count': tags.length,
        'correspondent_count': correspondents.length,
        'document_type_count': documentTypes.length,
        'storage_path_count': storagePaths.length,
      },
    ),
  );
  a.on('GET', '/api/documents/', (r) {
    final q = r.query;
    final matches = _filter(q);
    final size = int.tryParse('${q['page_size'] ?? 25}') ?? 25;
    // Counts of saved views and of the unfiltered list come from the label statistics, not from the tiny demo set.
    var count = matches.length;
    final tagFilter = _ids(q['tags__id__all'] as String?);
    if (tagFilter.length == 1) {
      count = tags.firstWhere((t) => t.id == tagFilter.single).count;
    } else if (q['is_in_inbox'] == 'true') {
      count = 4;
    } else if (tagFilter.isEmpty && _ids(q['tags__id__in'] as String?).isEmpty) {
      count = 1248;
    }
    return FakeResponse(
      200,
      json: {
        'count': count,
        'next': null,
        'previous': null,
        'all': [for (final d in matches) d.id],
        'results': [for (final d in matches.take(size)) _doc(d)],
      },
    );
  });
  for (final d in documents) {
    final png = paperPage(d);
    a.on('GET', '/api/documents/${d.id}/thumb/', (_) => FakeResponse(200, bytes: png, headers: {'content-type': ['image/png']}));
    a.on('GET', '/api/documents/${d.id}/', (_) => FakeResponse(200, json: _doc(d)));
  }
  a.on(
    'GET',
    '/api/tags/',
    (_) => FakeResponse(
      200,
      json: {
        'count': tags.length,
        'results': [
          for (final t in tags)
            {
              'id': t.id,
              'name': t.name,
              'slug': t.name.toLowerCase(),
              'color': t.color,
              'text_color': '#ffffff',
              'is_inbox_tag': t.inbox,
              'document_count': t.count,
              'match': '',
              'matching_algorithm': 0,
              'is_insensitive': true,
              'parent': null,
              'owner': 1,
              'user_can_change': true,
            },
        ],
      },
    ),
  );
  Map<String, dynamic> simple(int id, (String, int) v, {String? path}) => {
    'id': id,
    'name': v.$1,
    'slug': v.$1.toLowerCase(),
    'document_count': v.$2,
    'match': '',
    'matching_algorithm': 6,
    'is_insensitive': true,
    'owner': 1,
    'user_can_change': true,
    'path': ?path,
  };
  a.on(
    'GET',
    '/api/correspondents/',
    (_) => FakeResponse(200, json: {'count': correspondents.length, 'results': [for (final e in correspondents.entries) simple(e.key, e.value)]}),
  );
  a.on(
    'GET',
    '/api/document_types/',
    (_) => FakeResponse(200, json: {'count': documentTypes.length, 'results': [for (final e in documentTypes.entries) simple(e.key, e.value)]}),
  );
  a.on(
    'GET',
    '/api/storage_paths/',
    (_) => FakeResponse(
      200,
      json: {'count': storagePaths.length, 'results': [for (final e in storagePaths.entries) simple(e.key, e.value, path: e.value.$1)]},
    ),
  );
  a.on(
    'GET',
    '/api/custom_fields/',
    (_) => FakeResponse(
      200,
      json: {
        'count': 4,
        'results': [
          {'id': 1, 'name': 'Fällig am', 'data_type': 'date', 'extra_data': {}, 'document_count': 38},
          {'id': 2, 'name': 'Kündigen bis', 'data_type': 'date', 'extra_data': {}, 'document_count': 17},
          {'id': 3, 'name': 'Betrag', 'data_type': 'monetary', 'extra_data': {'default_currency': 'EUR'}, 'document_count': 211},
          {'id': 4, 'name': 'Vertragsnummer', 'data_type': 'string', 'extra_data': {}, 'document_count': 29},
        ],
      },
    ),
  );
  a.on(
    'GET',
    '/api/saved_views/',
    (_) => FakeResponse(
      200,
      json: {
        'count': savedViews.length,
        'results': [
          for (final v in savedViews)
            {
              'id': v.$1,
              'name': v.$2,
              'sort_field': 'created',
              'sort_reverse': true,
              'show_on_dashboard': true,
              'show_in_sidebar': true,
              'filter_rules': [
                {'rule_type': v.$3, 'value': '${v.$4}'},
              ],
            },
        ],
      },
    ),
  );
}

/// Delivery history of the demo device on the push server, newest first. The times are fixed local times of
/// today, yesterday and earlier days, so the day headers of the notification centre do not depend on the run time.
List<Map<String, dynamic>> pushEvents(DateTime now) {
  Map<String, dynamic> e(String id, String type, int daysAgo, int hour, int minute, {int? doc, bool read = false, String status = 'sent'}) => {
    'id': id,
    'type': type,
    'ts': DateTime(now.year, now.month, now.day - daysAgo, hour, minute).toUtc().toIso8601String(),
    'status': status,
    'read': read,
    'instance': 'demo-instance',
    'doc': ?doc,
  };
  return [
    e('e1', 'document_inbox', 0, 18, 41, doc: 13),
    e('e2', 'invoice_due', 0, 17, 58, doc: 1),
    e('e3', 'document_processed', 0, 16, 3, doc: 14, read: true),
    e('e4', 'notice_period', 1, 17, 3, doc: 6),
    e('e5', 'document_failed', 1, 14, 3, status: 'failed', read: true),
    e('e6', 'document_added', 1, 11, 3, doc: 2, read: true),
    e('e7', 'contract_expiring', 3, 18, 3, doc: 4, read: true),
    e('e8', 'server_reachable', 3, 15, 3, read: true),
    e('e9', 'document_added', 4, 19, 3, doc: 7, read: true),
  ];
}

/// Push server endpoints used by the settings card and the notification centre.
void registerPushServer(FakeAdapter a, DateTime now) {
  final events = pushEvents(now);
  a.on('GET', '/api/v1/events', (r) {
    final unread = '${r.query['unread']}' == 'true';
    return FakeResponse(200, json: {'items': events.where((e) => !unread || e['read'] == false).toList(), 'next_cursor': null});
  });
  a.on('GET', '/api/v1/status', (_) => FakeResponse(200, json: {'version': '0.1.4', 'transports': ['unifiedpush', 'fcm']}));
  a.on('GET', '/api/v1/me', (_) => FakeResponse(200, json: {'username': 'anna'}));
  a.on(
    'GET',
    '/api/v1/instances',
    (_) => FakeResponse(200, json: [
      {'id': 'demo-instance', 'name': 'Familienarchiv', 'base_url': demoBaseUrl},
    ]),
  );
  a.on(
    'GET',
    '/api/v1/devices/demo-device',
    (_) => FakeResponse(200, json: {
      'id': 'demo-device',
      'transport': 'unifiedpush',
      'enabled': true,
      'endpoint_gone': false,
      'privacy': 'minimal',
      'quiet_start': '22:00',
      'quiet_end': '06:30',
      'quiet_tz': 'Europe/Vienna',
    }),
  );
}
