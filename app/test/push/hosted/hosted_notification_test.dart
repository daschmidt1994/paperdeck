import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/features/push/hosted/hosted_notifications.dart';
import 'package:paperdeck/features/push/push_payload.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../../helpers/fake_adapter.dart';
import 'harness.dart';

Map<String, dynamic> push(String type, {String instance = 'inst-1', String? doc, String? key}) => {
  'v': '1',
  'src': 'hosted',
  'type': type,
  'instance': instance,
  'doc_id': ?doc,
  'key': ?key,
  'event': 'event-1',
};

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final de = lookupAppLocalizations(const Locale('de'));

  test('payload maps to the local account and document', () {
    final p = PushPayload(push('document_added', doc: '345'));
    expect((p.id, p.docId, p.category), ('event-1', 345, PushCategory.documents));
    expect(p.route({'inst-1': 'a1'}), '/documents/345?account=a1');
    expect(p.route({'inst-2': 'a1'}), isNull);
    // A tapped notification keeps what routing needs, without any text.
    expect(PushPayload(p.tapData).route({'inst-1': 'a1'}), '/documents/345?account=a1');
    expect(PushPayload(push('reminder', doc: '1')).category, PushCategory.reminders);
    expect(PushPayload(push('test')).route({'inst-1': 'a1'}), isNull);
  });

  Future<Harness> setUpHarness() async {
    final h = await Harness.create();
    addTearDown(h.dispose);
    await h.subscribed();
    h.paperless.on(
      'GET',
      '/api/documents/',
      (r) => FakeResponse(
        200,
        json: {
          'count': 1,
          'results': [
            {'id': 345, 'title': 'Invoice 42', 'correspondent': 3},
          ],
        },
      ),
    );
    h.paperless.on('GET', '/api/correspondents/3/', (_) => FakeResponse(200, json: {'id': 3, 'name': 'ACME'}));
    return h;
  }

  Future<HostedNotice?> notice(Harness h, Map<String, dynamic> data, {AppLocalizations? l}) async => hostedNotice(
    PushPayload(data),
    accounts: AccountStore(h.kv),
    hosted: h.store,
    clientFor: h.container.read(accountClientProvider),
    rules: h.db.reminderRules,
    l: l ?? en,
  );

  test('new document: correspondent and title come from the own server', () async {
    final h = await setUpHarness();
    final n = (await notice(h, push('document_added', doc: '345')))!;
    expect((n.title, n.body), ('New document', 'ACME · Invoice 42'));
    expect(h.paperless.requests.first.query, {'id__in': '345', 'fields': 'id,title,correspondent', 'page_size': '1'});
  });

  test('falls back to the generic text when the document cannot be read', () async {
    final h = await setUpHarness();
    h.paperless.on('GET', '/api/documents/', (_) => FakeResponse(403, json: {'detail': 'no'}));
    expect((await notice(h, push('document_added', doc: '345')))!.body, 'New document');
  });

  test('reminder text is built from the local rule and the key', () async {
    final h = await setUpHarness();
    final id = await h.db.putReminderRule('a1', {'name': 'Pay invoice', 'kind': 'custom_field_date'});
    final n = (await notice(h, push('reminder', doc: '345', key: 'r$id:doc345:2027-01-31'), l: de))!;
    expect((n.title, n.body), ('Pay invoice', 'ACME · Invoice 42 · fällig am 31.1.2027'));
    final gone = (await notice(h, push('reminder', key: 'r99:2027-01-31')))!;
    expect((gone.title, gone.body), ('Reminder', 'Reminder'));
  });

  test('test pushes and unknown instances', () async {
    final h = await setUpHarness();
    expect((await notice(h, push('test')))!.body, 'Paperdeck Push works.');
    expect(await notice(h, push('document_added', instance: 'other', doc: '1')), isNull);
  });
}
