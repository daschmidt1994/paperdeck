import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/widgets/common.dart';
import 'simple_markdown.dart';
import 'update_installer.dart';
import 'update_service.dart';

final _deviceAbisProvider = FutureProvider<List<String>>((ref) => ref.watch(updateInstallerProvider).abis());

String updateErrorText(BuildContext context, UpdateErrorKind kind) {
  final l = context.l10n;
  return switch (kind) {
    UpdateErrorKind.noAsset => l.updateErrorNoAsset,
    UpdateErrorKind.noChecksum => l.updateErrorNoChecksum,
    UpdateErrorKind.checksumMismatch => l.updateErrorMismatch,
    UpdateErrorKind.network => l.updateErrorNetwork,
    UpdateErrorKind.installFailed => l.updateErrorInstall,
  };
}

class UpdateScreen extends ConsumerStatefulWidget {
  const UpdateScreen({super.key});

  @override
  ConsumerState<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends ConsumerState<UpdateScreen> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The screen is opened from the "update available" push, the banner or settings: always ask GitHub instead of
    // trusting the result of the last (possibly hours old) check.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  bool _checked = false;

  Future<void> _refresh() async {
    try {
      await ref.read(updateControllerProvider.notifier).checkNow();
    } on UpdateCheckException {
      // Offline or rate limited: fall back to the stored result.
    } finally {
      if (mounted) {
        setState(() => _checked = true);
        final release = ref.read(availableUpdateProvider);
        if (release != null) await ref.read(updateControllerProvider.notifier).markSeen(release);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.read(installControllerProvider.notifier).resume();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final release = ref.watch(availableUpdateProvider);
    final install = ref.watch(installControllerProvider);
    final abis = ref.watch(_deviceAbisProvider).value;
    final controller = ref.read(installControllerProvider.notifier);
    final asset = release == null || abis == null ? null : release.apkFor(abis);

    return Scaffold(
      appBar: AppBar(title: Text(l.updateScreenTitle)),
      body: SafeArea(
        child: release == null && !_checked
            ? const Center(child: CircularProgressIndicator())
            : release == null
            ? EmptyState(
                icon: Icons.check_circle_outline,
                title: l.updateNothingAvailable,
                message: [
                  if (ref.watch(currentVersionProvider).value case final v?) l.updateInstalled('$v'),
                  l.updateUpToDate,
                ].join('\n'),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Text(l.updateVersionLabel('${release.version}'), style: context.text.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (release.publishedAt != null)
                        l.updateReleased(formatDate(context, release.publishedAt!.toLocal())),
                      if (asset != null && asset.size > 0) l.updateSize(formatBytes(asset.size)),
                    ].join(' · '),
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _Action(
                      key: ValueKey(install.phase),
                      install: install,
                      onStart: () => controller.start(release),
                      controller: controller,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(l.updateViewOnGitHub),
                    onPressed: () => launchUrl(release.htmlUrl, mode: LaunchMode.externalApplication),
                  ),
                  const SizedBox(height: 24),
                  Text(l.updateNotes, style: context.text.titleMedium),
                  const SizedBox(height: 8),
                  release.notes.trim().isEmpty ? Text(l.updateNoNotes) : SimpleMarkdown(release.notes),
                ],
              ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({super.key, required this.install, required this.onStart, required this.controller});

  final InstallState install;
  final VoidCallback onStart;
  final InstallController controller;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final button = FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      icon: const Icon(Icons.download),
      label: Text(l.updateDownloadInstall),
      onPressed: onStart,
    );
    switch (install.phase) {
      case InstallPhase.idle:
        return button;
      case InstallPhase.downloading:
        final percent = ((install.progress ?? 0) * 100).floor();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(value: install.progress),
            const SizedBox(height: 8),
            Text(l.updateDownloading('$percent')),
            TextButton(onPressed: controller.cancel, child: Text(l.updateCancel)),
          ],
        );
      case InstallPhase.needsPermission:
        return Card(
          color: context.colors.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.updatePermissionTitle, style: context.text.titleSmall),
                const SizedBox(height: 4),
                Text(l.updatePermissionText),
                const SizedBox(height: 8),
                FilledButton(onPressed: controller.openSettings, child: Text(l.updateOpenSettings)),
              ],
            ),
          ),
        );
      case InstallPhase.installing:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.updateInstalling),
            TextButton(onPressed: controller.installAgain, child: Text(l.updateInstallAgain)),
          ],
        );
      case InstallPhase.error:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              updateErrorText(context, install.error ?? UpdateErrorKind.installFailed),
              style: TextStyle(color: context.colors.error),
            ),
            const SizedBox(height: 8),
            install.file == null
                ? button
                : FilledButton(onPressed: controller.installAgain, child: Text(l.updateInstallAgain)),
          ],
        );
    }
  }
}
