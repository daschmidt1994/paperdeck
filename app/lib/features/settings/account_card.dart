import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/http_factory.dart';
import '../../core/api/server_account.dart';
import '../../core/widgets/common.dart';
import '../onboarding/login_screen.dart';
import '../sync/offline_storage.dart';
import '../sync/sync_service.dart';
import '../upload/tasks_screen.dart';
import 'settings_rows.dart';

String serverVersion(BuildContext context, ServerAccount a) =>
    'Paperless-ngx ${a.serverVersion ?? context.l10n.unknownValue} · API ${a.apiVersion}';

Future<void> logout(BuildContext context, WidgetRef ref, ServerAccount account) async {
  final l = context.l10n;
  final ok = await confirmDialog(
    context,
    title: l.settingsLogoutConfirmTitle,
    message: l.settingsLogoutMessage('${account.label} (${account.username})'),
    confirmLabel: l.actionLogout,
    destructive: true,
  );
  if (!ok || !context.mounted) return;
  await runAction(context, () async {
    if (ref.read(syncServiceProvider).phase == SyncPhase.maintenance) {
      showSnack(context, l.settingsStorageBusy);
      return;
    }
    final session = ref.read(sessionProvider.notifier);
    final root = ref.read(offlineRootProvider);
    // Stop downloads before deleting files and prevent a timer from starting
    // another sync. Session.logout clears the database and credentials.
    ref.invalidate(syncServiceProvider);
    await ref.read(syncServiceProvider.notifier).maintain(() async {
      try {
        await clearLocalFiles(await root(), account.id);
      } finally {
        await session.logout(accountId: account.id);
      }
    });
  });
}

class AccountCard extends ConsumerWidget {
  const AccountCard({super.key, required this.account, required this.accounts});
  final ServerAccount account;
  final List<ServerAccount> accounts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final pin = account.pinnedCertSha256;
    return ExpandableSectionCard(
      icon: Icons.cloud_outlined,
      title: l.settingsAccount,
      summary: account.label,
      children: separated([
        setting(
          Icons.cloud_outlined,
          account.label,
          hint: [
            account.baseUrl,
            if (account.username.isNotEmpty) account.username,
            serverVersion(context, account),
          ].join('\n'),
        ),
        setting(
          Icons.dns_outlined,
          l.settingsInstances,
          hint: l.settingsInstanceHint,
          tap: () => _instances(context, ref),
        ),
        setting(Icons.add_circle_outline, l.settingsAddInstance, tap: () => context.push(Routes.addAccount)),
        setting(Icons.edit_outlined, l.settingsRename, tap: () => runAction(context, () => _rename(context, ref))),
        setting(
          Icons.task_alt,
          l.settingsTasks,
          hint: l.settingsTasksHint,
          tap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TasksScreen())),
        ),
        setting(
          Icons.http,
          l.settingsCustomHeaders,
          hint: account.headerNames.isEmpty ? l.loginCustomHeadersHelp : account.headerNames.join(', '),
          tap: () => runAction(context, () => _editHeaders(context, ref)),
        ),
        setting(
          Icons.verified_user_outlined,
          l.loginCustomCa,
          hint: account.hasCustomCa ? l.settingsConfigured : l.settingsNotConfigured,
        ),
        setting(
          Icons.shield_outlined,
          l.loginClientCert,
          hint: account.hasClientCert ? l.settingsConfigured : l.settingsNotConfigured,
        ),
        if (pin != null)
          setting(
            Icons.security,
            l.certFingerprint,
            hint: formatFingerprint(pin),
            trailing: TextButton(
              onPressed: () => runAction(context, () async {
                final ok = await confirmDialog(
                  context,
                  title: l.settingsForgetCert,
                  message: l.settingsForgetCertConfirm,
                  confirmLabel: l.settingsForget,
                  destructive: true,
                );
                if (ok && context.mounted) {
                  await ref.read(sessionProvider.notifier).updateAccount(account.copyWith(clearPinnedCert: true));
                }
              }),
              child: Text(l.settingsForget),
            ),
          ),
        setting(
          Icons.restart_alt,
          l.settingsSetup,
          hint: l.settingsSetupHint,
          tap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => LoginScreen(addAccount: true, reconfigure: account)),
          ),
        ),
      ]),
    );
  }

  void _instances(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l.settingsInstances),
        children: [
          for (final a in accounts)
            ListTile(
              leading: Icon(a.id == account.id ? Icons.check_circle_outline : Icons.dns_outlined),
              title: Text(a.label),
              subtitle: Text('${a.username}\n${a.baseUrl}'),
              trailing: IconButton(
                tooltip: l.actionLogout,
                icon: const Icon(Icons.logout),
                onPressed: () {
                  Navigator.pop(ctx);
                  logout(context, ref, a);
                },
              ),
              onTap: () {
                Navigator.pop(ctx);
                if (a.id != account.id) runAction(context, () => ref.read(sessionProvider.notifier).switchTo(a.id));
              },
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(l.settingsAddInstance),
            onTap: () {
              Navigator.pop(ctx);
              context.push(Routes.addAccount);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final l = context.l10n;
    var name = account.displayName ?? '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.settingsRename),
        content: TextFormField(
          initialValue: name,
          autofocus: true,
          decoration: InputDecoration(labelText: l.loginDisplayName, hintText: account.host),
          onChanged: (v) => name = v,
          onFieldSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.actionCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, name), child: Text(l.actionSave)),
        ],
      ),
    );
    if (value == null || !context.mounted) return;
    await ref.read(sessionProvider.notifier).updateAccount(account.copyWith(displayName: value.trim()));
  }

  Future<void> _editHeaders(BuildContext context, WidgetRef ref) async {
    final store = ref.read(accountStoreProvider);
    final secrets = await store.secrets(account.id);
    if (!context.mounted) return;
    if (secrets == null) throw StateError('Missing credentials');
    final headers = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _HeadersDialog(secrets.headers),
    );
    if (headers == null || !context.mounted || ref.read(sessionProvider).value?.active != account) return;
    await store.save(
      account.copyWith(headerNames: headers.keys.toList()),
      secrets: AccountSecrets(
        token: secrets.token,
        headers: headers,
        caPem: secrets.caPem,
        clientCertP12: secrets.clientCertP12,
        clientCertPassword: secrets.clientCertPassword,
      ),
    );
    if (context.mounted) ref.invalidate(sessionProvider);
  }
}

class _HeadersDialog extends StatefulWidget {
  const _HeadersDialog(this.initial);
  final Map<String, String> initial;
  @override
  State<_HeadersDialog> createState() => _HeadersDialogState();
}

class _Header {
  _Header(this.name, this.value);
  String name;
  String value;
}

class _HeadersDialogState extends State<_HeadersDialog> {
  final _form = GlobalKey<FormState>();
  late final _entries = [for (final entry in widget.initial.entries) _Header(entry.key, entry.value)];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l.settingsCustomHeaders),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.loginCustomHeadersHelp),
            for (final h in _entries)
              Padding(
                key: ObjectKey(h),
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: h.name,
                            autocorrect: false,
                            decoration: InputDecoration(labelText: l.loginHeaderName),
                            onChanged: (v) => h.name = v.trim(),
                            validator: (_) {
                              final name = h.name.toLowerCase();
                              if (!RegExp(r"^[a-z0-9!#\$%&'*+.^_`|~-]+$").hasMatch(name) ||
                                  _entries.any((other) => other != h && other.name.toLowerCase() == name)) {
                                return l.errorValidation;
                              }
                              return null;
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: l.actionDelete,
                          onPressed: () => setState(() => _entries.remove(h)),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: h.value,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(labelText: l.loginHeaderValue),
                      onChanged: (v) => h.value = v,
                      validator: (v) =>
                          v == null || v.isEmpty || v.contains(RegExp(r'[\r\n]')) ? l.errorValidation : null,
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              onPressed: () => setState(() => _entries.add(_Header('', ''))),
              icon: const Icon(Icons.add),
              label: Text(l.loginAddHeader),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.actionCancel)),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) Navigator.pop(context, {for (final h in _entries) h.name: h.value});
          },
          child: Text(l.actionSave),
        ),
      ],
    );
  }
}
