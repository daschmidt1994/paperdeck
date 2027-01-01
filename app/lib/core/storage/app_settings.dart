import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/document_query.dart';
import 'scan_mode.dart';

enum DocumentViewMode { detailed, compact, grid }

/// Non-secret user preferences. Stored in SharedPreferences (NSUserDefaults / Android SharedPreferences).
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.viewMode = DocumentViewMode.detailed,
    this.sortField = SortField.created,
    this.sortReverse = true,
    this.autoSyncOnStart = true,
    this.syncIntervalMinutes = 15,
    this.offlineEnabled = false,
    this.offlineAutoDownload = false,
    this.offlineWifiOnly = true,
    this.biometricLock = false,
    this.screenshotProtection = false,
    this.removeInboxTagsOnSave = false,
    this.uploadOpenEditor = true,
    this.scanAsPdf = true,
    this.scanMode = ScanMode.document,
    this.scanTrimBorders = true,
    this.showDashboardInbox = true,
    this.showDashboardTypes = true,
    this.showDashboardViews = true,
    this.showDashboardStorage = true,
    this.widgetShowTitles = true,
    this.showInFilePicker = true,
  });

  final ThemeMode themeMode;

  /// null = follow the system language.
  final String? localeCode;
  final DocumentViewMode viewMode;
  final SortField sortField;
  final bool sortReverse;
  final bool autoSyncOnStart;

  /// 0 = only manual / on start.
  final int syncIntervalMinutes;
  final bool offlineEnabled;
  final bool offlineAutoDownload;
  final bool offlineWifiOnly;
  final bool biometricLock;
  final bool screenshotProtection;

  /// Remove the server's inbox tags when a document from the inbox is saved in the editor.
  final bool removeInboxTagsOnSave;

  /// After an upload, open the metadata form before sending (otherwise upload immediately).
  final bool uploadOpenEditor;
  final bool scanAsPdf;

  /// Default image mode of scanned pages and whether leftover background strips are trimmed automatically.
  final ScanMode scanMode;
  final bool scanTrimBorders;
  final bool showDashboardInbox;
  final bool showDashboardTypes;
  final bool showDashboardViews;
  final bool showDashboardStorage;

  /// Show inbox document titles in the home-screen widget (off: counts only).
  final bool widgetShowTitles;

  /// Offer the documents in Android's file picker (documents provider). Has no effect while [biometricLock] is on.
  final bool showInFilePicker;

  AppSettings copyWith({
    ThemeMode? themeMode,
    Object? localeCode = _keep,
    DocumentViewMode? viewMode,
    SortField? sortField,
    bool? sortReverse,
    bool? autoSyncOnStart,
    int? syncIntervalMinutes,
    bool? offlineEnabled,
    bool? offlineAutoDownload,
    bool? offlineWifiOnly,
    bool? biometricLock,
    bool? screenshotProtection,
    bool? removeInboxTagsOnSave,
    bool? uploadOpenEditor,
    bool? scanAsPdf,
    ScanMode? scanMode,
    bool? scanTrimBorders,
    bool? showDashboardInbox,
    bool? showDashboardTypes,
    bool? showDashboardViews,
    bool? showDashboardStorage,
    bool? widgetShowTitles,
    bool? showInFilePicker,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    localeCode: identical(localeCode, _keep) ? this.localeCode : localeCode as String?,
    viewMode: viewMode ?? this.viewMode,
    sortField: sortField ?? this.sortField,
    sortReverse: sortReverse ?? this.sortReverse,
    autoSyncOnStart: autoSyncOnStart ?? this.autoSyncOnStart,
    syncIntervalMinutes: syncIntervalMinutes ?? this.syncIntervalMinutes,
    offlineEnabled: offlineEnabled ?? this.offlineEnabled,
    offlineAutoDownload: offlineAutoDownload ?? this.offlineAutoDownload,
    offlineWifiOnly: offlineWifiOnly ?? this.offlineWifiOnly,
    biometricLock: biometricLock ?? this.biometricLock,
    screenshotProtection: screenshotProtection ?? this.screenshotProtection,
    removeInboxTagsOnSave: removeInboxTagsOnSave ?? this.removeInboxTagsOnSave,
    uploadOpenEditor: uploadOpenEditor ?? this.uploadOpenEditor,
    scanAsPdf: scanAsPdf ?? this.scanAsPdf,
    scanMode: scanMode ?? this.scanMode,
    scanTrimBorders: scanTrimBorders ?? this.scanTrimBorders,
    showDashboardInbox: showDashboardInbox ?? this.showDashboardInbox,
    showDashboardTypes: showDashboardTypes ?? this.showDashboardTypes,
    showDashboardViews: showDashboardViews ?? this.showDashboardViews,
    showDashboardStorage: showDashboardStorage ?? this.showDashboardStorage,
    widgetShowTitles: widgetShowTitles ?? this.widgetShowTitles,
    showInFilePicker: showInFilePicker ?? this.showInFilePicker,
  );

  static AppSettings load(SharedPreferences p) {
    T pick<T extends Enum>(List<T> values, String key, T fallback) {
      final name = p.getString(key);
      return values.firstWhere((v) => v.name == name, orElse: () => fallback);
    }

    const d = AppSettings();
    return AppSettings(
      themeMode: pick(ThemeMode.values, 'themeMode', d.themeMode),
      localeCode: p.getString('localeCode'),
      viewMode: pick(DocumentViewMode.values, 'viewMode', d.viewMode),
      sortField: pick(SortField.values, 'sortField', d.sortField),
      sortReverse: p.getBool('sortReverse') ?? d.sortReverse,
      autoSyncOnStart: p.getBool('autoSyncOnStart') ?? d.autoSyncOnStart,
      syncIntervalMinutes: p.getInt('syncIntervalMinutes') ?? d.syncIntervalMinutes,
      offlineEnabled: p.getBool('offlineEnabled') ?? d.offlineEnabled,
      offlineAutoDownload: p.getBool('offlineAutoDownload') ?? d.offlineAutoDownload,
      offlineWifiOnly: p.getBool('offlineWifiOnly') ?? d.offlineWifiOnly,
      biometricLock: p.getBool('biometricLock') ?? d.biometricLock,
      screenshotProtection: p.getBool('screenshotProtection') ?? d.screenshotProtection,
      removeInboxTagsOnSave: p.getBool('removeInboxTagsOnSave') ?? d.removeInboxTagsOnSave,
      uploadOpenEditor: p.getBool('uploadOpenEditor') ?? d.uploadOpenEditor,
      scanAsPdf: p.getBool('scanAsPdf') ?? d.scanAsPdf,
      scanMode: pick(ScanMode.values, 'scanMode', d.scanMode),
      scanTrimBorders: p.getBool('scanTrimBorders') ?? d.scanTrimBorders,
      showDashboardInbox: p.getBool('showDashboardInbox') ?? d.showDashboardInbox,
      showDashboardTypes: p.getBool('showDashboardTypes') ?? d.showDashboardTypes,
      showDashboardViews: p.getBool('showDashboardViews') ?? d.showDashboardViews,
      showDashboardStorage: p.getBool('showDashboardStorage') ?? d.showDashboardStorage,
      widgetShowTitles: p.getBool('widgetShowTitles') ?? d.widgetShowTitles,
      showInFilePicker: p.getBool('showInFilePicker') ?? d.showInFilePicker,
    );
  }

  Future<void> save(SharedPreferences p) async {
    await p.setString('themeMode', themeMode.name);
    if (localeCode == null) {
      await p.remove('localeCode');
    } else {
      await p.setString('localeCode', localeCode!);
    }
    await p.setString('viewMode', viewMode.name);
    await p.setString('sortField', sortField.name);
    await p.setBool('sortReverse', sortReverse);
    await p.setBool('autoSyncOnStart', autoSyncOnStart);
    await p.setInt('syncIntervalMinutes', syncIntervalMinutes);
    await p.setBool('offlineEnabled', offlineEnabled);
    await p.setBool('offlineAutoDownload', offlineAutoDownload);
    await p.setBool('offlineWifiOnly', offlineWifiOnly);
    await p.setBool('biometricLock', biometricLock);
    await p.setBool('screenshotProtection', screenshotProtection);
    await p.setBool('removeInboxTagsOnSave', removeInboxTagsOnSave);
    await p.setBool('uploadOpenEditor', uploadOpenEditor);
    await p.setBool('scanAsPdf', scanAsPdf);
    await p.setString('scanMode', scanMode.name);
    await p.setBool('scanTrimBorders', scanTrimBorders);
    await p.setBool('showDashboardInbox', showDashboardInbox);
    await p.setBool('showDashboardTypes', showDashboardTypes);
    await p.setBool('showDashboardViews', showDashboardViews);
    await p.setBool('showDashboardStorage', showDashboardStorage);
    await p.setBool('widgetShowTitles', widgetShowTitles);
    await p.setBool('showInFilePicker', showInFilePicker);
  }
}

const Object _keep = Object();

final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw StateError('sharedPreferencesProvider must be overridden in main()'),
);

class AppSettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => AppSettings.load(ref.watch(sharedPreferencesProvider));

  Future<void> _saved = Future.value();

  /// Completes once the latest change is stored. Listeners run before that; wait for it when something outside of
  /// this engine reads the preferences next (documents provider).
  Future<void> get saved => _saved;

  Future<void> update(AppSettings Function(AppSettings) change) async {
    final next = change(state);
    final saving = _saved = next.save(ref.read(sharedPreferencesProvider));
    state = next;
    await saving;
  }
}

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(AppSettingsNotifier.new);
