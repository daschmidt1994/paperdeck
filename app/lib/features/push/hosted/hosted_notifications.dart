import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../../../core/accounts/account_store.dart';
import '../../../core/api/models.dart';
import '../../../core/api/paperless_client.dart';
import '../../../core/api/server_account.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../reminders/hosted_occurrences.dart';
import '../push_payload.dart';
import 'hosted_store.dart';

class HostedNotice {
  const HostedNotice(this.title, this.body);
  final String title, body;
}

/// Builds the text of a relay push from the user's own Paperless and the local reminder rules. The push carries ids
/// only. Returns null for instances no local account is subscribed to.
///
/// Loading the document is best effort: offline or without permission the generic text is shown.
Future<HostedNotice?> hostedNotice(
  PushPayload payload, {
  required AccountStore accounts,
  required HostedStore hosted,
  required Future<PaperlessClient?> Function(ServerAccount) clientFor,
  required Future<List<Map<String, dynamic>>> Function(String accountId) rules,
  required AppLocalizations l,
  Duration timeout = const Duration(seconds: 12),
}) async {
  final instance = payload.data['instance'];
  final entry = (await hosted.accounts()).entries
      .where((e) => e.value.instanceId == instance && e.value.enabled)
      .firstOrNull;
  if (entry == null) return null;
  if (payload.type == 'test') return HostedNotice(l.appName, l.hostedpushTestNotification);
  final account = (await accounts.accounts()).where((a) => a.id == entry.key).firstOrNull;
  if (account == null) return null;

  final docId = payload.docId;
  Document? document;
  String? correspondent;
  PaperlessClient? client;
  if (docId != null) {
    try {
      await () async {
        client = await clientFor(account);
        document = await client?.documentSummary(docId);
        final id = document?.correspondent;
        if (id != null) correspondent = await client!.correspondentName(id);
      }().timeout(timeout);
    } catch (_) {
      // The title stays usable when only the correspondent lookup fails.
    } finally {
      client?.close();
    }
  }
  final about = [?correspondent, ?document?.title].where((s) => s.isNotEmpty).join(' · ');

  if (payload.type == 'document_added') {
    return about.isEmpty ? HostedNotice(l.appName, l.pushDocumentAdded) : HostedNotice(l.pushDocumentAdded, about);
  }
  if (payload.type != 'reminder') return null;
  final key = ReminderKey.parse('${payload.data['key']}');
  String? name;
  String? kind;
  try {
    final rule = (await rules(account.id)).where((r) => r['id'] == key?.ruleId).firstOrNull;
    name = rule?['name'] as String?;
    kind = rule?['kind'] as String?;
  } catch (_) {
    name = null;
  }
  var body = about;
  // Only date-field reminders carry the due date of the document in their key.
  if (kind == 'custom_field_date' && key?.date != null && about.isNotEmpty) {
    await initializeDateFormatting(l.localeName);
    body = l.hostedpushDue(about, DateFormat.yMd(l.localeName).format(key!.date!));
  }
  return HostedNotice(name == null || name.isEmpty ? l.pushReminder : name, body.isEmpty ? l.pushReminder : body);
}
