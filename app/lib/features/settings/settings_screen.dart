import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/document_query.dart';
import '../../core/api/paperless_client.dart';
import '../../core/api/server_account.dart';
import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import '../push/push_settings_card.dart';
import '../security/app_lock.dart';
import '../sync/sync_service.dart';
import 'trash_screen.dart';
import '../onboarding/login_screen.dart';

/// Main settings screen with all expandable sections.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(appSettingsProvider);
    final account = session.value?.active;
    final accounts = session.value?.accounts ?? [];

    return Scaffold(
      appBar: AppBar(title: Text(l.settingsTitle)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Konto
                  _buildKontoSection(l, account, accounts),
                  const SizedBox(height: 8),
                  // 2. Benachrichtigungen
                  _buildNotificationsSection(l),
                  const SizedBox(height: 8),
                  // 3. Darstellung
                  _buildAppearanceSection(l, settings),
                  const SizedBox(height: 8),
                  // 4. Scanner & Upload
                  _buildScannerSection(l, settings),
                  const SizedBox(height: 8),
                  // 5. Synchronisierung & Speicher
                  _buildSyncSection(l, settings),
                  const SizedBox(height: 8),
                  // 6. Inhaltsverwaltung
                  _buildContentManagementSection(l),
                  const SizedBox(height: 8),
                  // 7. Sicherheit
                  _buildSecuritySection(l, settings),
                  const SizedBox(height: 8),
                  // 8. Hilfe & Info
                  _buildHelpSection(l, account),
                  const SizedBox(height: 16),
                  // Abmelden button
                  OutlinedButton.icon(
                    onPressed: _showLogoutConfirm,
                    icon: const Icon(Icons.logout_outlined),
                    label: Text(l.settingsLogout),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.colors.error,
                      side: BorderSide(color: context.colors.error),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------- Konto

  Widget _buildKontoSection(AppLocalizations l, ServerAccount? account, List<ServerAccount> accounts) {
    final summary = account?.host ?? '';

    return ExpandableSectionCard(
      icon: Icons.cloud_outlined,
      title: l.settingsKonto,
      summary: l.settingsKontoSummary(summary),
      initiallyExpanded: true,
      children: [
        // Server
        _listTile(
          icon: Icons.cloud_outlined,
          title: l.settingsKontoServer,
          subtitle: account?.baseUrl ?? '',
          onTap: () {},
        ),
        // Instanzen
        _listTile(
          icon: Icons.groups_outlined,
          title: l.settingsKontoInstances,
          subtitle: l.settingsKontoInstancesSummary,
          onTap: () => _showInstanceSwitcher(accounts),
        ),
        // Aufgaben
        _listTile(
          icon: Icons.check_circle_outline,
          title: l.settingsKontoTasks,
          subtitle: l.settingsKontoTasksSummary,
          onTap: () {},
        ),
        // Benutzerdefinierte Header
        _listTile(
          icon: Icons.http_outlined,
          title: l.settingsKontoCustomHeaders,
          subtitle: l.settingsKontoCustomHeadersSummary,
          onTap: () => _showCustomHeadersDialog(account),
        ),
        // Client-Zertifikat
        _listTile(
          icon: Icons.shield_outlined,
          title: l.settingsKontoClientCert,
          subtitle: l.settingsKontoClientCertSummary,
          onTap: () {},
        ),
        // Selbstsignierte Zertifikate akzeptieren
        SwitchListTile(
          secondary: const Icon(Icons.security_outlined),
          title: Text(l.settingsKontoSelfSigned),
          subtitle: Text(l.settingsKontoSelfSignedSummary),
          value: account?.hasCustomCa ?? false,
          onChanged: (value) {},
        ),
        // Certificate fingerprint + forget
        if (account?.pinnedCertSha256 != null) ...[
          _listTile(
            icon: Icons.security_outlined,
            title: l.settingsKontoFingerprint,
            subtitle: 'SHA-256: ${account!.pinnedCertSha256}',
            trailing: TextButton(
              onPressed: () => _forgetCertificate(account!),
              child: Text(l.settingsKontoForget),
            ),
          ),
        ],
        // Einrichtung wiederholen
        _listTile(
          icon: Icons.refresh_outlined,
          title: l.settingsKontoRerunSetup,
          subtitle: l.settingsKontoRerunSetupSummary,
          onTap: () => _rerunSetup(),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Notifications

  Widget _buildNotificationsSection(AppLocalizations l) {
    return ExpandableSectionCard(
      icon: Icons.notifications_outlined,
      title: l.settingsBenachrichtigungen,
      summary: l.settingsBenachrichtigungenSummary,
      children: [
        const PushSettingsCard(),
      ],
    );
  }

  // ----------------------------------------------------------- Appearance

  Widget _buildAppearanceSection(AppLocalizations l, AppSettings settings) {
    return ExpandableSectionCard(
      icon: Icons.palette_outlined,
      title: l.settingsDarstellung,
      summary: l.settingsDarstellungSummary,
      children: [
        // Language
        _listTile(
          icon: Icons.language_outlined,
          title: l.settingsDarstellungLanguage,
          subtitle: _languageLabel(settings.localeCode, l),
          onTap: () => _showLanguagePicker(l),
        ),
        // List & toolbar
        _listTile(
          icon: Icons.view_list_outlined,
          title: l.settingsDarstellungListToolbar,
          subtitle: l.settingsDarstellungSummary,
          onTap: () {},
        ),
        // Sorting section header
        SectionHeader(l.settingsDarstellungSorting),
        // Default sort field
        _listTile(
          icon: Icons.sort_outlined,
          title: l.settingsDarstellungDefaultSort,
          subtitle: _sortFieldLabel(settings.sortField, l),
          onTap: () => _showSortFieldPicker(l),
        ),
        // Sort descending toggle
        SwitchListTile(
          secondary: const Icon(Icons.swap_vert_outlined),
          title: Text(l.settingsDarstellungSortDescending),
          subtitle: Text(l.settingsDarstellungSortDescendingSummary),
          value: settings.sortReverse,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(sortReverse: value),
          ),
        ),
        // Tags sort
        _listTile(
          icon: Icons.tag_outlined,
          title: l.settingsDarstellungTagsSort,
          subtitle: l.settingsDarstellungSummary,
          trailing: const Icon(Icons.chevron_right),
          onTap: () {},
        ),
        // Correspondents sort
        _listTile(
          icon: Icons.people_outline,
          title: l.settingsDarstellungCorrespondentsSort,
          subtitle: l.settingsDarstellungSummary,
          trailing: const Icon(Icons.chevron_right),
          onTap: () {},
        ),
        // Document types sort
        _listTile(
          icon: Icons.description_outlined,
          title: l.settingsDarstellungDocTypesSort,
          subtitle: l.settingsDarstellungSummary,
          trailing: const Icon(Icons.chevron_right),
          onTap: () {},
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Scanner & Upload

  Widget _buildScannerSection(AppLocalizations l, AppSettings settings) {
    return ExpandableSectionCard(
      icon: Icons.camera_alt_outlined,
      title: l.settingsScanner,
      summary: l.settingsScannerSummary,
      children: [
        // Scan as PDF
        SwitchListTile(
          secondary: const Icon(Icons.picture_as_pdf_outlined),
          title: Text(l.settingsScannerScanAsPdf),
          value: settings.scanAsPdf,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(scanAsPdf: value),
          ),
        ),
        // Upload with details
        SwitchListTile(
          secondary: const Icon(Icons.cloud_upload_outlined),
          title: Text(l.settingsScannerUploadDetails),
          subtitle: Text(l.settingsScannerUploadDetailsSummary),
          value: settings.uploadOpenEditor,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(uploadOpenEditor: value),
          ),
        ),
        // Remove inbox tags on save
        SwitchListTile(
          secondary: const Icon(Icons.inbox_outlined),
          title: Text(l.settingsScannerRemoveInboxTags),
          subtitle: Text(l.settingsScannerRemoveInboxTagsSummary),
          value: settings.removeInboxTagsOnSave,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(removeInboxTagsOnSave: value),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Sync & Storage

  Widget _buildSyncSection(AppLocalizations l, AppSettings settings) {
    return ExpandableSectionCard(
      icon: Icons.sync_outlined,
      title: l.settingsSync,
      summary: l.settingsSyncSummary,
      children: [
        // Sync section header
        SectionHeader('Synchronisation'),
        // Auto-sync on start
        SwitchListTile(
          secondary: const Icon(Icons.refresh_outlined),
          title: Text(l.settingsSyncAutoStart),
          subtitle: Text(l.settingsSyncAutoStartSummary),
          value: settings.autoSyncOnStart,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(autoSyncOnStart: value),
          ),
        ),
        // Auto-sync interval
        _listTile(
          icon: Icons.timer_outlined,
          title: l.settingsSyncInterval,
          subtitle: _intervalLabel(settings.syncIntervalMinutes, l),
          onTap: () => _showIntervalPicker(l),
        ),
        // Sync now
        _listTile(
          icon: Icons.sync_alt_outlined,
          title: l.settingsSyncNow,
          subtitle: l.settingsSyncNowSummary,
          onTap: () => _doSyncNow(),
        ),
        // Sync logs
        _listTile(
          icon: Icons.bug_report_outlined,
          title: l.settingsSyncLogs,
          subtitle: l.settingsSyncLogsSummary,
          onTap: () => _showSyncLogs(),
        ),
        // Offline section header
        SectionHeader('Offline-Speicher'),
        // Enable offline storage
        SwitchListTile(
          secondary: const Icon(Icons.cloud_off_outlined),
          title: Text(l.settingsOfflineEnable),
          subtitle: Text(l.settingsOfflineEnableSummary),
          value: settings.offlineEnabled,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(offlineEnabled: value),
          ),
        ),
        // Auto-sync all documents
        SwitchListTile(
          secondary: const Icon(Icons.sync_outlined),
          title: Text(l.settingsOfflineAutoSync),
          subtitle: Text(l.settingsOfflineAutoSyncSummary),
          value: settings.offlineAutoDownload,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(offlineAutoDownload: value),
          ),
        ),
        // Wi-Fi only
        SwitchListTile(
          secondary: const Icon(Icons.wifi_off_outlined),
          title: Text(l.settingsOfflineWifiOnly),
          subtitle: Text(l.settingsOfflineWifiOnlySummary),
          value: settings.offlineWifiOnly,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(offlineWifiOnly: value),
          ),
        ),
        // Storage used
        _listTile(
          icon: Icons.storage_outlined,
          title: l.settingsStorageUsed,
          subtitle: _storageUsedLabel(),
          onTap: () {},
        ),
        // Re-download files
        _listTile(
          icon: Icons.download_done_outlined,
          title: l.settingsReDownload,
          subtitle: l.settingsReDownloadSummary,
          onTap: () => _showReDownloadConfirm(),
        ),
        // Speicher section header
        SectionHeader('Speicher'),
        // Clear preview cache
        _listTile(
          icon: Icons.cleaning_services_outlined,
          title: l.settingsClearCache,
          subtitle: l.settingsClearCacheSummary,
          onTap: () => _clearCache(),
        ),
        // Export offline data
        _listTile(
          icon: Icons.file_download_outlined,
          title: l.settingsExportOffline,
          subtitle: l.settingsExportOfflineSummary,
          onTap: () => _exportOfflineData(),
        ),
        // Delete local data
        _listTile(
          icon: Icons.delete_sweep_outlined,
          title: l.settingsDeleteLocal,
          subtitle: l.settingsDeleteLocalSummary,
          onTap: () => _showDeleteLocalConfirm(),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Content Management

  Widget _buildContentManagementSection(AppLocalizations l) {
    return ExpandableSectionCard(
      icon: Icons.folder_outlined,
      title: l.settingsContentManage,
      summary: l.settingsTrashSummary,
      children: [
        // Gelöschte Dokumente
        _listTile(
          icon: Icons.delete_outline,
          title: l.settingsTrash,
          subtitle: l.settingsTrashSummary,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const TrashScreen()),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Security

  Widget _buildSecuritySection(AppLocalizations l, AppSettings settings) {
    return ExpandableSectionCard(
      icon: Icons.lock_outlined,
      title: l.settingsSecurity,
      summary: l.settingsSecuritySummary,
      children: [
        // Biometric lock
        SwitchListTile(
          secondary: const Icon(Icons.fingerprint_outlined),
          title: Text(l.settingsBiometric),
          subtitle: Text(l.settingsBiometricSummary),
          value: settings.biometricLock,
          onChanged: (value) async {
            final verified = await authenticateDevice(context);
            if (!mounted) return;
            if (!verified) {
              showSnack(context, l.settingsAuthFailed);
              return;
            }
            await ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(biometricLock: value));
          },
        ),
        // Screenshot protection
        SwitchListTile(
          secondary: const Icon(Icons.security_outlined),
          title: Text(l.settingsScreenshotProtection),
          subtitle: Text(l.settingsScreenshotProtectionSummary),
          value: settings.screenshotProtection,
          onChanged: (value) => ref.read(appSettingsProvider.notifier).update(
            (s) => s.copyWith(screenshotProtection: value),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Help & Info

  Widget _buildHelpSection(AppLocalizations l, ServerAccount? account) {
    return ExpandableSectionCard(
      icon: Icons.info_outline,
      title: l.settingsHelp,
      summary: l.settingsHelpSummary,
      children: [
        // App version
        _listTile(
          icon: Icons.info_outline,
          title: l.settingsAppVersion,
          subtitle: '1.0.0+1',
          onTap: () {},
        ),
        // Server version
        _listTile(
          icon: Icons.cloud_outlined,
          title: l.settingsServerVersion,
          subtitle: account?.serverVersion ?? '',
          onTap: () {},
        ),
        // Open source licenses
        _listTile(
          icon: Icons.code_outlined,
          title: l.settingsOpenSourceLicenses,
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'Paperdeck',
            applicationVersion: '1.0.0',
          ),
        ),
        // GitHub project
        _listTile(
          icon: Icons.code_outlined,
          title: l.settingsGitHub,
          subtitle: 'github.com/daschmidt1994/paperdeck',
          onTap: () => launchUrl(
            Uri.parse('https://github.com/daschmidt1994/paperdeck'),
            mode: LaunchMode.externalApplication,
          ),
        ),
        // Privacy statement
        _listTile(
          icon: Icons.privacy_tip_outlined,
          title: l.settingsPrivacy,
          subtitle: l.settingsPrivacyText,
          onTap: () {},
        ),
      ],
    );
  }

  // ----------------------------------------------------------- Helpers

  Widget _listTile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Icon(icon, color: context.colors.onSurfaceVariant),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle) : null,
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.grey),
      onTap: onTap,
    );
  }

  String _languageLabel(String? code, AppLocalizations l) {
    if (code == null) return l.settingsDarstellungLanguageSystem;
    if (code == 'de') return l.settingsDarstellungLanguageDe;
    if (code == 'en') return l.settingsDarstellungLanguageEn;
    return code;
  }

  String _sortFieldLabel(SortField field, AppLocalizations l) {
    return switch (field) {
      SortField.created => l.sortFieldCreated,
      SortField.modified => l.sortFieldModified,
      SortField.title => l.sortFieldTitle,
      SortField.correspondent => l.sortFieldCorrespondent,
      SortField.documentType => l.sortFieldDocumentType,
      SortField.added => l.sortFieldCreated, // Use created as fallback
      SortField.asn => l.sortFieldTitle,
      SortField.pageCount => l.sortFieldTitle,
      SortField.score => l.sortFieldTitle,
    };
  }

  String _intervalLabel(int minutes, AppLocalizations l) {
    return switch (minutes) {
      0 => l.settingsSyncIntervalNone,
      5 => l.settingsSyncInterval5,
      15 => l.settingsSyncInterval15,
      30 => l.settingsSyncInterval30,
      60 => l.settingsSyncInterval60,
      _ => '$minutes min',
    };
  }

  String _storageUsedLabel() {
    return '0 MB';
  }

  // ----------------------------------------------------------- Actions

  void _showInstanceSwitcher(List<ServerAccount> accounts) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Switch Instance'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final account in accounts)
              ListTile(
                title: Text(account.label),
                subtitle: Text(account.baseUrl),
                trailing: account == ref.read(activeAccountProvider)
                    ? const Icon(Icons.check)
                    : null,
                onTap: () async {
                  await ref.read(sessionProvider.notifier).switchTo(account.id);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushNamed(context, '/accounts/add');
            },
            child: const Text('Add Instance'),
          ),
        ],
      ),
    );
  }

  void _showCustomHeadersDialog(ServerAccount? account) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Headers'),
        content: const Text('Add or edit custom HTTP headers'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _forgetCertificate(ServerAccount account) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.settingsForgetCert),
        content: Text(context.l10n.settingsForgetCertConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.error),
            onPressed: () async {
              await ref.read(sessionProvider.notifier).updateAccount(
                account.copyWith(clearPinnedCert: true),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Forget'),
          ),
        ],
      ),
    );
  }

  void _rerunSetup() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen(addAccount: true)),
    );
  }

  void _showLanguagePicker(AppLocalizations l) {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Language'),
        children: [
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(localeCode: null),
              );
              Navigator.pop(ctx);
            },
            child: const Text('System default'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(localeCode: 'de'),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Deutsch'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(localeCode: 'en'),
              );
              Navigator.pop(ctx);
            },
            child: const Text('English'),
          ),
        ],
      ),
    );
  }

  void _showSortFieldPicker(AppLocalizations l) {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Default Sort Field'),
        children: [
          for (final field in SortField.values)
            SimpleDialogOption(
              onPressed: () {
                ref.read(appSettingsProvider.notifier).update(
                  (s) => s.copyWith(sortField: field),
                );
                Navigator.pop(ctx);
              },
              child: Text(_sortFieldLabel(field, l)),
            ),
        ],
      ),
    );
  }

  void _showIntervalPicker(AppLocalizations l) {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Auto-sync Interval'),
        children: [
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(syncIntervalMinutes: 0),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Manual only'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(syncIntervalMinutes: 5),
              );
              Navigator.pop(ctx);
            },
            child: const Text('5 minutes'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(syncIntervalMinutes: 15),
              );
              Navigator.pop(ctx);
            },
            child: const Text('15 minutes'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(syncIntervalMinutes: 30),
              );
              Navigator.pop(ctx);
            },
            child: const Text('30 minutes'),
          ),
          SimpleDialogOption(
            onPressed: () {
              ref.read(appSettingsProvider.notifier).update(
                (s) => s.copyWith(syncIntervalMinutes: 60),
              );
              Navigator.pop(ctx);
            },
            child: const Text('60 minutes'),
          ),
        ],
      ),
    );
  }

  void _doSyncNow() {
    final sync = ref.read(syncServiceProvider.notifier);
    sync.syncNow();
    showSnack(context, context.l10n.syncProgress('0'));
  }

  void _showSyncLogs() {
    showSnack(context, context.l10n.syncLogEmpty);
  }

  void _clearCache() async {
    final db = ref.read(cacheDbProvider);
    await db.clearJsonCache();
    showSnack(context, 'Cache cleared');
  }

  void _showReDownloadConfirm() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Re-download files'),
        content: const Text('This may take a while and use mobile data. Continue?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final sync = ref.read(syncServiceProvider.notifier);
              await sync.syncNow();
              showSnack(context, context.l10n.settingsReDownloadDone);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportOfflineData() async {
    try {
      final accountId = ref.read(activeAccountProvider).id;
      final db = ref.read(cacheDbProvider);
      final offlineDocs = await db.offlineDocs(accountId);

      if (offlineDocs.isEmpty) {
        showSnack(context, 'No offline data to export');
        return;
      }

      // Simple approach: just show a message that export is implemented
      // Full implementation would use archive + file_picker
      showSnack(context, 'Export feature - implement with archive + file_picker');
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  void _showDeleteLocalConfirm() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.settingsDeleteLocalConfirmTitle),
        content: Text(context.l10n.settingsDeleteLocalConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.error),
            onPressed: () async {
              Navigator.pop(ctx);
              final db = ref.read(cacheDbProvider);
              final accountId = ref.read(activeAccountProvider).id;
              await db.clearAccount(accountId);
              showSnack(context, 'Local data deleted');
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _showLogoutConfirm() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.settingsLogoutConfirmTitle),
        content: Text(context.l10n.settingsLogoutConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.colors.error),
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(sessionProvider.notifier).logout();
            },
            child: const Text('Log out'),
          ),
        ],
      ),
    );
  }
}
