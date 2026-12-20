import '../../l10n/gen/app_localizations.dart';
import 'push_server_client.dart';

String eventLabel(AppLocalizations l, String? type) => switch (type) {
  'document_added' => l.pushDocumentAdded,
  'document_inbox' => l.pushDocumentInbox,
  'document_processed' => l.pushDocumentProcessed,
  'document_failed' => l.pushDocumentFailed,
  'document_updated' => l.pushDocumentUpdated,
  'document_deleted' => l.pushDocumentDeleted,
  'tag_added' => l.pushTagAdded,
  'tag_removed' => l.pushTagRemoved,
  'invoice_due' => l.pushInvoiceDue,
  'invoice_overdue' => l.pushInvoiceOverdue,
  'contract_expiring' => l.pushContractExpiring,
  'notice_period' => l.pushNoticePeriod,
  'reminder' => l.pushReminder,
  'inbox_stale' => l.pushInboxStale,
  'server_unreachable' => l.pushServerUnreachable,
  'server_reachable' => l.pushServerReachable,
  'app_update' => l.pushAppUpdate,
  'push_server_error' => l.pushServerError,
  'test' => l.pushTest,
  _ => l.pushGeneric,
};

enum PushCategory {
  documents,
  errors,
  reminders,
  server;

  String label(AppLocalizations l) => switch (this) {
    documents => l.pushDocuments,
    errors => l.pushErrors,
    reminders => l.pushReminders,
    server => l.pushServer,
  };
}

/// FCM delivers string values. APNs, history and UnifiedPush use JSON numbers.
class PushPayload {
  const PushPayload(this.data);
  final Json data;
  String? get id => data['id'] is String ? data['id'] : null;
  String? get type => data['type'] is String ? data['type'] : null;

  PushCategory get category => switch (type) {
    'document_failed' => PushCategory.errors,
    'invoice_due' ||
    'invoice_overdue' ||
    'contract_expiring' ||
    'notice_period' ||
    'reminder' ||
    'inbox_stale' => PushCategory.reminders,
    'document_added' ||
    'document_inbox' ||
    'document_processed' ||
    'document_updated' ||
    'document_deleted' ||
    'tag_added' ||
    'tag_removed' => PushCategory.documents,
    _ => PushCategory.server,
  };

  String text(AppLocalizations l) {
    final label = eventLabel(l, type);
    final title = data['title'];
    return label != l.pushGeneric && title is String && title.isNotEmpty
        ? '$label · $title'
        : label;
  }

  /// Persist only the fields needed to route a tap, never a document title.
  Json get tapData => {
    for (final k in ['id', 'type', 'doc', 'instance'])
      if (data.containsKey(k)) k: data[k],
  };

  String? route(Map<String, String> accounts) {
    // App updates are not tied to a Paperless account.
    if (type == 'app_update') return '/update';
    final account = accounts[data['instance']];
    final doc = int.tryParse('${data['doc']}', radix: 10);
    if (type == 'hidden' || account == null || doc == null || doc <= 0) {
      return null;
    }
    return Uri(
      path: '/documents/$doc',
      queryParameters: {'account': account},
    ).toString();
  }
}
