import 'dart:convert';

/// Keys of the values shared with the Android home-screen widget (`PaperdeckWidgetProvider`). Only
/// non-secret display data is shared: counts, an account label and, if allowed, up to three inbox titles.
abstract final class WidgetKeys {
  static const state = 'pd_state';
  static const accountId = 'pd_account_id';
  static const account = 'pd_account';
  static const inbox = 'pd_inbox';
  static const total = 'pd_total';
  static const updatedAt = 'pd_updated';
  static const showTitles = 'pd_titles';
  static const documents = 'pd_docs';

  /// Language chosen in the app; '' = the widget follows the system like its resources do.
  static const language = 'pd_lang';

  /// Written alone by the push background handler: a push arrived after [updatedAt].
  static const newAt = 'pd_new_at';
}

const widgetMaxDocuments = 3;
const _maxTitleLength = 120;

class WidgetDocument {
  const WidgetDocument(this.id, this.title);
  final int id;
  final String title;

  @override
  bool operator ==(Object other) => other is WidgetDocument && other.id == id && other.title == title;

  @override
  int get hashCode => Object.hash(id, title);
}

/// What the widget shows. Built from the loaded statistics and inbox data.
class WidgetSnapshot {
  const WidgetSnapshot._({
    required this.signedIn,
    this.accountId = '',
    this.accountLabel = '',
    this.inbox = 0,
    this.total = 0,
    this.updatedAt,
    this.showTitles = false,
    this.documents = const [],
    this.language = '',
  });

  /// Logout: the widget shows "Not signed in" and opens the app.
  const WidgetSnapshot.signedOut({String language = ''}) : this._(signedIn: false, language: language);

  /// [titles] are the latest inbox documents; they are dropped unless [showTitles] is on, so a widget with
  /// titles disabled never receives them.
  factory WidgetSnapshot.signedIn({
    required String accountId,
    required String accountLabel,
    required int inbox,
    required int total,
    required DateTime updatedAt,
    required bool showTitles,
    Iterable<WidgetDocument> titles = const [],
    String language = '',
  }) => WidgetSnapshot._(
    signedIn: true,
    language: language,
    accountId: accountId,
    accountLabel: accountLabel,
    inbox: inbox < 0 ? 0 : inbox,
    total: total < 0 ? 0 : total,
    updatedAt: updatedAt,
    showTitles: showTitles,
    documents: showTitles
        ? [
            for (final d in titles.take(widgetMaxDocuments))
              WidgetDocument(d.id, d.title.length > _maxTitleLength ? d.title.substring(0, _maxTitleLength) : d.title),
          ]
        : const [],
  );

  final bool signedIn;
  final String accountId;
  final String accountLabel;
  final int inbox;
  final int total;
  final DateTime? updatedAt;
  final bool showTitles;
  final List<WidgetDocument> documents;
  final String language;

  /// Flat values for the widget's SharedPreferences. Every key is always present so stale values are overwritten.
  Map<String, Object> toPrefs() => {
    WidgetKeys.state: signedIn ? 'signed_in' : 'signed_out',
    WidgetKeys.accountId: accountId,
    WidgetKeys.account: accountLabel,
    WidgetKeys.inbox: inbox,
    WidgetKeys.total: total,
    WidgetKeys.updatedAt: updatedAt?.millisecondsSinceEpoch ?? 0,
    WidgetKeys.showTitles: showTitles,
    WidgetKeys.documents: jsonEncode([
      for (final d in documents) {'id': d.id, 'title': d.title},
    ]),
    // A fresh snapshot supersedes a "new push" marker.
    WidgetKeys.newAt: 0,
    WidgetKeys.language: language,
  };

  @override
  bool operator ==(Object other) =>
      other is WidgetSnapshot &&
      other.signedIn == signedIn &&
      other.accountId == accountId &&
      other.accountLabel == accountLabel &&
      other.inbox == inbox &&
      other.total == total &&
      other.updatedAt == updatedAt &&
      other.showTitles == showTitles &&
      other.language == language &&
      _sameDocs(other.documents, documents);

  @override
  int get hashCode => Object.hash(signedIn, accountId, accountLabel, inbox, total, updatedAt, showTitles, language);

  static bool _sameDocs(List<WidgetDocument> a, List<WidgetDocument> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((e) => e);
}
