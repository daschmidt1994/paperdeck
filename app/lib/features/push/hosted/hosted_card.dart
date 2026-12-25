import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/api/server_account.dart';
import '../../../core/widgets/common.dart';
import '../../reminders/reminder_model.dart';
import '../../reminders/reminders_screen.dart';
import '../push_dialogs.dart';
import 'hosted_manager.dart';
import 'hosted_push_client.dart';
import 'hosted_setup_screen.dart';
import 'hosted_store.dart';
import 'hosted_ui.dart';

/// Settings card of an account that uses "Paperdeck Push".
class HostedPushCard extends ConsumerStatefulWidget {
  const HostedPushCard({required super.key, required this.account, required this.hosted});
  final ServerAccount account;
  final HostedAccount hosted;

  @override
  ConsumerState<HostedPushCard> createState() => _HostedPushCardState();
}

class _HostedPushCardState extends ConsumerState<HostedPushCard> {
  bool busy = false;

  /// The relay no longer knows this installation.
  bool expired = false;

  HostedManager get manager => ref.read(hostedManagerProvider);
  String get accountId => widget.account.id;
  HostedAccount get hosted => widget.hosted;

  @override
  void initState() {
    super.initState();
    _verify();
  }

  Future<void> _verify() async {
    try {
      await manager.verify();
      if (mounted && expired) setState(() => expired = false);
    } on ApiException catch (e) {
      // Offline is not a reason to ask for a new setup.
      if (mounted && e.kind == ApiErrorKind.unauthorized) setState(() => expired = true);
    }
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) showSnack(context, hostedErrorText(context, e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> test() async {
    final sent = context.l10n.hostedpushTestSent;
    await manager.sendTest(hosted.instanceId);
    if (mounted) showSnack(context, sent);
  }

  Future<void> quiet() async {
    final q = hosted.quietHours;
    final fields = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => QuietDialog({'quiet_start': q?.start, 'quiet_end': q?.end, 'quiet_tz': q?.tz ?? deviceTimeZone()}),
    );
    if (fields == null) return;
    await manager.update(
      accountId,
      enabled: hosted.enabled,
      quietHours: fields['quiet_start'] == null
          ? null
          : QuietHours(start: fields['quiet_start'], end: fields['quiet_end'], tz: fields['quiet_tz']),
    );
  }

  Future<void> rotate() async {
    final l = context.l10n;
    if (!await confirmPush(context, l.hostedpushRotate, l.hostedpushRotateHint) || !mounted) return;
    await manager.rotateSecret(accountId);
    if (mounted) showSnack(context, l.hostedpushWorkflowUpdated);
  }

  Future<void> remove() async {
    final removeWorkflow = await showDialog<bool>(context: context, builder: (_) => const _RemoveDialog());
    if (removeWorkflow == null) return;
    await manager.remove(accountId, removeWorkflow: removeWorkflow);
  }

  Future<void> page(Widget child) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => child));
  }

  Widget row(IconData icon, String title, Future<void> Function() task, [String? subtitle]) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: busy ? null : () => run(task),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final q = hosted.quietHours;
    return ExpandableSectionCard(
      icon: Icons.notifications_outlined,
      title: l.pushTitle,
      summary: expired
          ? l.hostedpushExpired
          : '${l.hostedpushTitle} · ${hosted.enabled ? widget.account.label : l.hostedpushOff}',
      children: [
        if (busy) const LinearProgressIndicator(),
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: Text(l.hostedpushTitle),
          subtitle: Text(l.hostedpushPrivacy),
        ),
        if (expired)
          row(Icons.refresh, l.hostedpushSetupAgain, () => page(const HostedSetupScreen()), l.hostedpushExpired)
        else ...[
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: Text(l.hostedpushEnabled),
            subtitle: Text(hosted.username),
            value: hosted.enabled,
            onChanged: busy ? null : (v) => run(() => manager.update(accountId, enabled: v, quietHours: q)),
          ),
          if (hosted.pendingSecret != null)
            row(
              Icons.warning_amber,
              l.hostedpushFinishRotate,
              () => manager.applyPendingSecret(accountId),
              l.hostedpushFinishRotateHint,
            ),
          row(Icons.send_outlined, l.pushSendTest, test),
          row(Icons.bedtime_outlined, l.pushQuiet, quiet, q == null ? null : '${q.start} – ${q.end} · ${q.tz}'),
          row(
            Icons.event_available_outlined,
            l.remindersTitle,
            () => page(const RemindersScreen()),
            l.hostedpushRemindersHint,
          ),
          row(Icons.key_outlined, l.hostedpushRotate, rotate),
        ],
        row(Icons.link_off, l.hostedpushRemove, remove),
      ],
    );
  }
}

/// Returns whether the workflow should be removed too, or null when cancelled.
class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog();
  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  bool workflow = false;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.hostedpushRemove),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.hostedpushRemoveHint),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l.hostedpushRemoveWorkflow),
            subtitle: Text(l.hostedpushRemoveWorkflowHint),
            value: workflow,
            onChanged: (v) => setState(() => workflow = v ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.actionCancel)),
        FilledButton(onPressed: () => Navigator.pop(context, workflow), child: Text(l.actionContinue)),
      ],
    );
  }
}
