import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/api/server_account.dart';
import '../../core/data/document_filter.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/scan_mode.dart';
import '../../core/widgets/common.dart';
import '../donate/donate.dart';
import '../push/push_settings_card.dart';
import '../security/app_lock.dart';
import '../updates/update_settings_rows.dart';
import '../whatsnew/whats_new.dart';
import 'account_card.dart';
import 'settings_rows.dart';
import 'sync_card.dart';
import '../payment/payment_settings_screen.dart';
import '../receipts/receipt_defaults_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final l = context.l10n;
    final s = ref.watch(appSettingsProvider);
    void update(AppSettings Function(AppSettings) change) =>
        runAction(context, () => ref.read(appSettingsProvider.notifier).update(change));

    return Scaffold(
      appBar: AppBar(title: Text(l.actionSettings)),
      body: SafeArea(
        child: AsyncView(
          value: session,
          onRetry: () => ref.invalidate(sessionProvider),
          data: (data) {
            final account = data.active;
            if (account == null) return const SizedBox.shrink();
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  AccountCard(account: account, accounts: data.accounts),
                  const PushSettingsCard(),
                  ExpandableSectionCard(
                    icon: Icons.palette_outlined,
                    title: l.settingsAppearance,
                    summary: l.settingsAppearanceHint,
                    children: [
                      ...separated([
                        choice(context, Icons.brightness_6_outlined, l.settingsTheme, s.themeMode, {
                          ThemeMode.system: l.settingsSystem,
                          ThemeMode.light: l.settingsLight,
                          ThemeMode.dark: l.settingsDark,
                        }, (v) => update((s) => s.copyWith(themeMode: v))),
                        choice<String?>(context, Icons.language, l.settingsLanguage, s.localeCode, {
                          null: l.settingsSystem,
                          'de': l.settingsGerman,
                          'en': l.settingsEnglish,
                        }, (v) => update((s) => s.copyWith(localeCode: v))),
                        choice(context, Icons.view_list_outlined, l.settingsView, s.viewMode, {
                          DocumentViewMode.detailed: l.settingsDetailed,
                          DocumentViewMode.compact: l.settingsCompact,
                          DocumentViewMode.grid: l.settingsGrid,
                        }, (v) => update((s) => s.copyWith(viewMode: v))),
                      ]),
                      heading(l.settingsSorting),
                      ...separated([
                        choice(
                          context,
                          Icons.sort,
                          l.settingsDefaultSort,
                          s.sortField,
                          {
                            SortField.created: l.settingsCreated,
                            SortField.added: l.settingsAdded,
                            SortField.modified: l.settingsModified,
                            SortField.title: l.settingsDocTitle,
                            SortField.correspondent: l.settingsCorrespondent,
                            SortField.documentType: l.settingsType,
                            SortField.asn: l.settingsAsn,
                            SortField.pageCount: l.settingsPages,
                          },
                          (v) {
                            update((s) => s.copyWith(sortField: v));
                            ref.read(documentQueryProvider.notifier).update((q) => q.copyWith(sortField: v));
                          },
                        ),
                        toggle(Icons.swap_vert, l.settingsDescending, s.sortReverse, (v) {
                          update((s) => s.copyWith(sortReverse: v));
                          ref.read(documentQueryProvider.notifier).update((q) => q.copyWith(sortReverse: v));
                        }),
                      ]),
                      heading(l.settingsDashboard),
                      ...separated([
                        toggle(
                          Icons.inbox_outlined,
                          l.homeInbox,
                          s.showDashboardInbox,
                          (v) => update((s) => s.copyWith(showDashboardInbox: v)),
                        ),
                        toggle(
                          Icons.category_outlined,
                          l.homeDocumentTypes,
                          s.showDashboardTypes,
                          (v) => update((s) => s.copyWith(showDashboardTypes: v)),
                        ),
                        toggle(
                          Icons.bookmarks_outlined,
                          l.homeSavedViews,
                          s.showDashboardViews,
                          (v) => update((s) => s.copyWith(showDashboardViews: v)),
                        ),
                        toggle(
                          Icons.pie_chart_outline,
                          l.homeFileTypes,
                          s.showDashboardStorage,
                          (v) => update((s) => s.copyWith(showDashboardStorage: v)),
                        ),
                      ]),
                      if (defaultTargetPlatform == TargetPlatform.android) ...[
                        heading(l.widgetSettingsHeading),
                        toggle(
                          Icons.widgets_outlined,
                          l.widgetShowTitles,
                          s.widgetShowTitles,
                          (v) => update((s) => s.copyWith(widgetShowTitles: v)),
                          hint: l.widgetShowTitlesHint,
                        ),
                      ],
                    ],
                  ),
                  ExpandableSectionCard(
                    icon: Icons.document_scanner_outlined,
                    title: l.settingsScanner,
                    summary: l.settingsScannerHint,
                    children: separated([
                      toggle(
                        Icons.picture_as_pdf_outlined,
                        l.settingsScannerScanAsPdf,
                        s.scanAsPdf,
                        (v) => update((s) => s.copyWith(scanAsPdf: v)),
                        hint: l.settingsPdfHint,
                      ),
                      choice(context, Icons.auto_fix_high_outlined, l.settingsScanMode, s.scanMode, {
                        ScanMode.document: l.scanModeDocument,
                        ScanMode.blackWhite: l.scanModeBlackWhite,
                        ScanMode.color: l.scanModeColor,
                        ScanMode.original: l.scanModeOriginal,
                      }, (v) => update((s) => s.copyWith(scanMode: v))),
                      toggle(
                        Icons.crop_outlined,
                        l.settingsScanTrim,
                        s.scanTrimBorders,
                        (v) => update((s) => s.copyWith(scanTrimBorders: v)),
                        hint: l.settingsScanTrimHint,
                      ),
                      toggle(
                        Icons.cloud_upload_outlined,
                        l.settingsScannerUploadDetails,
                        s.uploadOpenEditor,
                        (v) => update((s) => s.copyWith(uploadOpenEditor: v)),
                        hint: l.settingsUploadHint,
                      ),
                      toggle(
                        Icons.inbox_outlined,
                        l.settingsScannerRemoveInboxTags,
                        s.removeInboxTagsOnSave,
                        (v) => update((s) => s.copyWith(removeInboxTagsOnSave: v)),
                        hint: l.settingsInboxHint,
                      ),
                      // Receipt scanner defaults.
                      setting(
                        Icons.receipt_long_outlined,
                        l.receiptsSettings,
                        hint: l.receiptsSettingsHint,
                        tap: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(builder: (_) => const ReceiptDefaultsScreen()),
                        ),
                      ),
                      // GiroCode (payment QR code) settings.
                      setting(
                        Icons.qr_code_2,
                        l.paymentSettings,
                        hint: l.paymentSettingsHint,
                        tap: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(builder: (_) => const PaymentSettingsScreen()),
                        ),
                      ),
                    ]),
                  ),
                  const SyncCard(),
                  ExpandableSectionCard(
                    icon: Icons.lock_outline,
                    title: l.settingsSecurity,
                    summary: l.settingsSecurityHint,
                    children: separated([
                      toggle(Icons.fingerprint, l.settingsBiometric, s.biometricLock, (v) async {
                        final verified = await authenticateDevice(context);
                        if (!context.mounted) return;
                        if (verified) {
                          update((s) => s.copyWith(biometricLock: v));
                        } else {
                          showSnack(context, l.settingsAuthFailed);
                        }
                      }, hint: l.settingsBiometricHint),
                      toggle(
                        Icons.screenshot_outlined,
                        l.settingsScreenshotProtection,
                        s.screenshotProtection,
                        (v) => update((s) => s.copyWith(screenshotProtection: v)),
                        hint: defaultTargetPlatform == TargetPlatform.iOS
                            ? l.settingsIosProtection
                            : l.settingsAndroidProtection,
                      ),
                      // Documents provider; iOS would need a File Provider extension, which the app does not have.
                      if (defaultTargetPlatform == TargetPlatform.android)
                        toggle(
                          Icons.folder_open_outlined,
                          l.docproviderSetting,
                          s.showInFilePicker,
                          (v) => update((s) => s.copyWith(showInFilePicker: v)),
                          hint: s.biometricLock ? l.docproviderSettingLocked : l.docproviderSettingHint,
                        ),
                    ]),
                  ),
                  ExpandableSectionCard(
                    icon: Icons.info_outline,
                    title: l.settingsHelp,
                    summary: l.settingsHelpHint,
                    children: [_About(account)],
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () => logout(context, ref, account),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.colors.error,
                      side: BorderSide(color: context.colors.error),
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: const Icon(Icons.logout),
                    label: Text(l.actionLogout),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

final _package = FutureProvider((ref) => PackageInfo.fromPlatform());

class _About extends ConsumerWidget {
  const _About(this.account);
  final ServerAccount account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final info = ref.watch(_package);
    final version = info.when(
      data: (p) => '${p.version} (${p.buildNumber})',
      loading: () => l.loading,
      error: (_, _) => l.unknownValue,
    );
    final github = Uri.parse('https://github.com/daschmidt1994/paperdeck');
    return Column(
      children: separated([
        setting(
          Icons.info_outline,
          l.settingsAppVersion,
          hint: version,
          tap: info.hasError ? () => ref.invalidate(_package) : null,
        ),
        ...updateSettingsRows(context, ref),
        ...whatsNewSettingsRows(context, ref),
        setting(Icons.dns_outlined, l.settingsServerVersion, hint: serverVersion(context, account)),
        setting(
          Icons.article_outlined,
          l.settingsOpenSourceLicenses,
          tap: () => showLicensePage(
            context: context,
            applicationName: l.appName,
            applicationVersion: info.hasValue ? version : null,
          ),
        ),
        setting(
          Icons.code,
          l.settingsGitHub,
          hint: '${github.host}${github.path}',
          tap: () => runAction(context, () async {
            if (!await launchUrl(github, mode: LaunchMode.externalApplication) && context.mounted) {
              showSnack(context, l.errorUnknown);
            }
          }),
        ),
        ...donateSettingsRows(context, ref),
        setting(Icons.privacy_tip_outlined, l.settingsPrivacy, hint: l.settingsPrivacyText),
      ]),
    );
  }
}
