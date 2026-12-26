import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../settings/settings_rows.dart';
import '../updates/release_info.dart';
import '../updates/simple_markdown.dart';
import 'changelog.dart';

/// `versionName` whose release notes the user has already had the chance to see.
const whatsNewSeenKey = 'whatsNewSeenVersion';

/// The repository's CHANGELOG.md, bundled at build time: showing the notes needs no network.
const changelogAsset = 'assets/CHANGELOG.md';

enum WhatsNewAction {
  nothing,

  /// Store the running version without showing anything (fresh install, downgrade).
  remember,
  show,
}

/// [updatedInstall] tells an update from a fresh install while nothing is stored yet, which is the case for the
/// first update to a version with this feature.
WhatsNewAction whatsNewAction({required String? seen, required String current, required bool updatedInstall}) {
  if (seen == current) return WhatsNewAction.nothing;
  if (seen == null) return updatedInstall ? WhatsNewAction.show : WhatsNewAction.remember;
  final before = Version.tryParse(seen);
  final now = Version.tryParse(current);
  return before != null && now != null && now > before ? WhatsNewAction.show : WhatsNewAction.remember;
}

typedef ReleaseNotes = ({String version, String notes});

/// Version and install times of the running app. Overridden in tests.
final appPackageProvider = FutureProvider<PackageInfo>((ref) => PackageInfo.fromPlatform(), retry: (_, _) => null);

final changelogProvider = FutureProvider<String>(
  (ref) => rootBundle.loadString(changelogAsset),
  retry: (_, _) => null,
);

/// Notes of the running version; null when the changelog has no section for it.
final releaseNotesProvider = FutureProvider<ReleaseNotes?>((ref) async {
  final version = (await ref.watch(appPackageProvider.future)).version;
  final notes = changelogSection(await ref.watch(changelogProvider.future), version);
  return notes == null ? null : (version: version, notes: notes);
}, retry: (_, _) => null);

/// Shows the sheet once after an app update. Never throws.
Future<void> showWhatsNewIfUpdated(BuildContext context, WidgetRef ref) async {
  try {
    final prefs = ref.read(sharedPreferencesProvider);
    final info = await ref.read(appPackageProvider.future);
    final installed = info.installTime;
    final updated = info.updateTime;
    final action = whatsNewAction(
      seen: prefs.getString(whatsNewSeenKey),
      current: info.version,
      updatedInstall: installed != null && updated != null && updated.isAfter(installed),
    );
    if (action == WhatsNewAction.nothing || !context.mounted) return;
    final notes = action == WhatsNewAction.show ? await ref.read(releaseNotesProvider.future) : null;
    if (!context.mounted) return;
    // Stored before showing: the sheet appears once, however it is closed.
    await prefs.setString(whatsNewSeenKey, info.version);
    if (notes != null && context.mounted) await showWhatsNew(context, notes);
  } on Exception {
    return; // Release notes are optional.
  }
}

Future<void> showWhatsNew(BuildContext context, ReleaseNotes release) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(context.l10n.whatsnewTitle(release.version), style: context.text.titleLarge),
            Flexible(child: SingleChildScrollView(child: SimpleMarkdown(release.notes))),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.whatsnewClose)),
          ],
        ),
      ),
    ),
  ),
);

/// Row for the "Help & info" settings card; empty while there are no notes for this version.
List<Widget> whatsNewSettingsRows(BuildContext context, WidgetRef ref) {
  final release = ref.watch(releaseNotesProvider).value;
  if (release == null) return const [];
  return [
    setting(
      Icons.new_releases_outlined,
      context.l10n.whatsnewSettings,
      hint: context.l10n.whatsnewTitle(release.version),
      tap: () => showWhatsNew(context, release),
    ),
  ];
}
