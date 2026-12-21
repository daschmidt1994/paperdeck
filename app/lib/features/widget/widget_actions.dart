/// URI scheme of widget taps. Only used internally as the data of a PendingIntent to `MainActivity`;
/// no browsable intent filter exists for it.
const widgetScheme = 'paperdeck-widget';

/// What a tap on the home-screen widget asks the app to do.
sealed class WidgetAction {
  const WidgetAction();
}

class WidgetOpenApp extends WidgetAction {
  const WidgetOpenApp();
}

class WidgetScan extends WidgetAction {
  const WidgetScan();
}

class WidgetUpload extends WidgetAction {
  const WidgetUpload();
}

class WidgetSearch extends WidgetAction {
  const WidgetSearch();
}

class WidgetOpenInbox extends WidgetAction {
  const WidgetOpenInbox();
}

class WidgetOpenDocument extends WidgetAction {
  const WidgetOpenDocument(this.id, {this.accountId});
  final int id;

  /// Account that was active when the widget was drawn.
  final String? accountId;
}

/// Parses `paperdeck-widget://scan | upload | search | inbox | open | document/<id>[?account=<id>]`.
/// Returns null for anything else.
WidgetAction? parseWidgetUri(Uri uri) {
  if (uri.scheme.toLowerCase() != widgetScheme) return null;
  switch (uri.host) {
    case 'scan':
      return const WidgetScan();
    case 'upload':
      return const WidgetUpload();
    case 'inbox':
      return const WidgetOpenInbox();
    case 'search':
      return const WidgetSearch();
    case 'open':
    case '':
      return const WidgetOpenApp();
    case 'document':
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final id = segments.length == 1 ? int.tryParse(segments.single) : null;
      if (id == null || id <= 0) return null;
      final account = uri.queryParameters['account'];
      return WidgetOpenDocument(id, accountId: account == null || account.isEmpty ? null : account);
  }
  return null;
}
