import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/server_account.dart';
import '../../core/widgets/common.dart';
import '../reminders/reminders_screen.dart';
import 'hosted/hosted_card.dart';
import 'hosted/hosted_config.dart';
import 'hosted/hosted_manager.dart';
import 'hosted/hosted_setup_screen.dart';
import 'push_bootstrap.dart';
import 'push_dialogs.dart';
import 'push_notifications.dart';
import 'push_pairing_uri.dart';
import 'push_rules.dart';
import 'push_server_client.dart';
import 'push_server_store.dart';
import 'unified_push.dart';

class PushSettingsCard extends ConsumerWidget {
  const PushSettingsCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(activeAccountProvider);
    final hosted = ref.watch(hostedAccountProvider);
    // While switching accounts the provider still carries the previous account's value.
    final active = hosted.isReloading ? null : hosted.value;
    if (active != null) {
      return HostedPushCard(key: ValueKey('hosted-${account.id}'), account: account, hosted: active);
    }
    return _AccountCard(key: ValueKey(account.id), account: account);
  }
}

class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard({required super.key, required this.account});
  final ServerAccount account;
  @override
  ConsumerState<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<_AccountCard> {
  late final store = PushServerStore(ref.read(secureKeyValueProvider));
  PushServerConnection? connection;
  PushServerClient? client;
  PushServerClient get api => client!;
  String get accountId => widget.account.id;
  Json? status, user, device, instance;
  List<Json> matches = [];
  bool busy = false;
  Object? error;
  String transport = Platform.isIOS ? 'apns' : 'unifiedpush';

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void dispose() {
    client?.close();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    error = null;
    try {
      final c = await store.load(accountId);
      if (!mounted) return;
      connection = c;
      client?.close();
      client = c == null ? null : ref.read(pushClientFactoryProvider)(c);
      status = user = device = instance = null;
      if (c == null) return;
      status = await api.status();
      user = await api.me();
      matches = (await api.listInstances())
          .where(
            (i) => normalizeBaseUrl(i['base_url']) == widget.account.baseUrl,
          )
          .toList();
      instance =
          matches.where((i) => i['id'] == c.instanceId).firstOrNull ??
          (matches.length == 1 ? matches.first : null);
      transport = c.transport ?? (Platform.isIOS ? 'apns' : 'unifiedpush');
      if (c.deviceId != null) {
        try {
          device = await api.getDevice(c.deviceId!);
        } on ApiException catch (e) {
          if (e.kind != ApiErrorKind.notFound) rethrow;
        }
      }
    } catch (e) {
      error = e;
    }
  }

  Future<void> pair() async {
    final data = await showDialog<PushPairingUri>(
      context: context,
      builder: (_) => const PairDialog(),
    );
    if (data == null || !mounted) return;
    final c = PushServerConnection(url: data.url, apiToken: data.token);
    final check = ref.read(pushClientFactoryProvider)(c);
    try {
      await check.me();
    } finally {
      check.close();
    }
    if (!mounted) return;
    await store.save(accountId, c);
    await load();
  }

  Future<void> unpair() async {
    final c = connection!;
    final l = context.l10n;
    if (!await confirmPush(context, l.pushUnpair, c.url) || !mounted) return;
    if (c.deviceId != null) {
      try {
        await api.deleteDevice(c.deviceId!);
      } on ApiException catch (e) {
        if (e.kind != ApiErrorKind.notFound &&
            (!mounted ||
                !await confirmPush(context, l.pushUnpair, l.pushForget))) {
          return;
        }
      }
    }
    await store.clear(accountId);
    if (c.transport == 'unifiedpush') {
      await UnifiedPush.unregister(accountId).whenComplete(load);
    } else {
      await load();
    }
  }

  Future<void> createInstance() async {
    final l = context.l10n;
    final account = widget.account;
    if (!await confirmPush(
          context,
          l.pushCreate,
          '${l.pushConsent}\n\n${account.baseUrl}\n→ ${connection!.url}',
        ) ||
        !mounted) {
      return;
    }
    final secrets = await ref.read(accountStoreProvider).secrets(account.id);
    if (secrets == null || !mounted) return;
    final result = await api.createInstance(
      name: account.label,
      baseUrl: account.baseUrl,
      token: secrets.token,
    );
    await load();
    instance = matches.where((i) => i['id'] == result['id']).firstOrNull;
  }

  Future<void> workflow() async {
    final l = context.l10n;
    if (!await confirmPush(context, l.pushWorkflow, l.pushRotate) || !mounted) {
      return;
    }
    await api.setupWorkflow(instance!['id']);
    if (mounted) showSnack(context, l.pushWorkflowDone);
  }

  Future<void> register() async {
    final l = context.l10n;
    final id = instance!['id'] as String;
    final c = connection!;
    String? vapid;
    Json fields;
    try {
      if (Platform.isAndroid && !await requestNotifications()) {
        throw StateError('permission');
      }
      if (transport == 'unifiedpush') {
        final distributors = await UnifiedPush.distributors();
        if (!mounted) return;
        if (distributors.isEmpty) {
          showSnack(context, l.pushNoDistributor);
          return;
        }
        final choice = await choosePushOption(context, l.pushDistributor, {
          for (final d in distributors) d: d,
        });
        if (choice == null || !mounted) return;
        vapid = await api.vapidPublicKey();
        fields = await UnifiedPush.register(accountId, choice, vapid);
      } else {
        fields = await nativeSubscription(transport);
      }
    } on ApiException {
      rethrow;
    } catch (_) {
      if (mounted) showSnack(context, l.pushRegistrationError);
      return;
    }
    if (!mounted) return;
    final old = device;
    final Json updated;
    if (old != null && old['transport'] == transport) {
      updated = await api.patchDevice(old['id'], {
        ...fields,
        'instance_ids': [id],
        'enabled': true,
      });
    } else {
      updated = await api.registerDevice(
        name: 'Paperdeck (${Platform.operatingSystem})',
        transport: transport,
        instanceId: id,
        subscription: fields,
        preferences: ifPresentPreferences(old),
      );
      if (old != null) {
        try {
          await api.deleteDevice(old['id']);
        } catch (_) {
          await api.deleteDevice(updated['id']);
          rethrow;
        }
      }
    }
    await store.save(
      accountId,
      c.registered(id, updated['id'], transport, vapid),
    );
    device = updated;
    connection = await store.load(accountId);
    if (old?['transport'] == 'unifiedpush' && transport != 'unifiedpush') {
      await UnifiedPush.unregister(accountId);
    }
    if (mounted) showSnack(context, l.pushRegistered);
  }

  Json ifPresentPreferences(Json? old) => {
    if (old != null)
      for (final k in ['privacy', 'quiet_start', 'quiet_end', 'quiet_tz'])
        k: old[k],
  };

  Future<void> test() async {
    final l = context.l10n;
    final result = await api.testDevice(device!['id']);
    if (mounted) {
      showSnack(context, switch (result['status']) {
        'sent' => l.pushSent,
        'pending' => l.pushPending,
        _ => l.pushFailed,
      });
    }
    await load();
  }

  Future<void> privacy() async {
    final choice = await choosePushOption(
      context,
      context.l10n.pushPrivacy,
      privacyLabels,
    );
    if (choice != null) {
      device = await api.patchDevice(device!['id'], {'privacy': choice});
    }
  }

  Future<void> quiet() async {
    final fields = await showDialog<Json>(
      context: context,
      builder: (_) => QuietDialog(device!),
    );
    if (fields != null) device = await api.patchDevice(device!['id'], fields);
  }

  Map<String, String> get privacyLabels {
    final l = context.l10n;
    return {
      'hidden': l.pushHidden,
      'minimal': l.pushMinimal,
      'full': l.pushFull,
    };
  }

  Widget row(
    IconData icon,
    String title,
    Future<void> Function() task, [
    String? subtitle,
  ]) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: busy ? null : () => run(task),
  );

  Future<void> page(Widget child) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = connection;
    final d = device;
    final available = (status?['transports'] as List?) ?? [];
    final via = Platform.isIOS
        ? {'apns': 'APNs'}
        : {'unifiedpush': 'UnifiedPush', 'fcm': 'FCM'};
    final canRegister =
        available.contains(transport) &&
        (transport != 'fcm' || firebaseConfigured);
    return ExpandableSectionCard(
      icon: Icons.notifications_outlined,
      title: l.pushTitle,
      summary: error != null
          ? errorMessage(context, error!)
          : c == null
          ? l.pushDisconnected
          : '${Uri.parse(c.url).host} · ${d == null ? widget.account.label : via[d['transport']]}',
      children: [
        if (busy) const LinearProgressIndicator(),
        if (error != null) ErrorView(error: error!, onRetry: () => run(load)),
        if (c == null && error == null) ...[
          // The two modes exclude each other: switching requires removing the active one first.
          if (ref.watch(hostedConfigProvider).available) ...[
            row(
              Icons.cloud_outlined,
              l.hostedpushRecommended,
              () => page(const HostedSetupScreen()),
              l.hostedpushRecommendedHint,
            ),
            row(Icons.dns_outlined, l.hostedpushOwnServer, pair, l.hostedpushOwnServerHint),
          ] else
            row(Icons.link, l.pushPair, pair),
        ],
        if (c != null && error == null && user != null) ...[
          ListTile(
            leading: const Icon(Icons.cloud_done_outlined),
            title: Text(c.url),
            subtitle: Text("${user!['username']} · v${status!['version']}"),
            trailing: IconButton(
              tooltip: l.actionRefresh,
              onPressed: busy ? null : () => run(load),
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (matches.isEmpty)
            row(
              Icons.add_link,
              l.pushCreate,
              createInstance,
              widget.account.baseUrl,
            )
          else
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(l.pushInstance),
              subtitle: Text(instance?['name'] ?? widget.account.baseUrl),
              trailing: matches.length > 1
                  ? const Icon(Icons.expand_more)
                  : null,
              onTap: matches.length < 2 || busy
                  ? null
                  : () async {
                      final choice = await choosePushOption(
                        context,
                        l.pushInstance,
                        {for (final i in matches) i['id']: i['name']},
                      );
                      if (choice != null && mounted) {
                        setState(
                          () => instance = matches.firstWhere(
                            (i) => i['id'] == choice,
                          ),
                        );
                      }
                    },
            ),
          if (instance != null) ...[
            row(Icons.account_tree_outlined, l.pushWorkflow, workflow),
            SectionHeader(l.pushTransport),
            for (final item in via.entries)
              ListTile(
                leading: Icon(
                  item.key == transport
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(item.value),
                subtitle: item.key == 'fcm' && !firebaseConfigured
                    ? Text(l.pushNoFirebase)
                    : !available.contains(item.key)
                    ? Text(l.pushUnavailable)
                    : null,
                enabled:
                    !busy &&
                    available.contains(item.key) &&
                    (item.key != 'fcm' || firebaseConfigured),
                onTap: () => setState(() => transport = item.key),
              ),
            if (canRegister)
              row(
                Icons.phonelink_setup,
                d == null || d['transport'] != transport
                    ? l.pushRegister
                    : l.pushRegisterAgain,
                register,
              ),
            row(
              Icons.rule_outlined,
              l.pushRules,
              () => page(PushRules(api, instance!['id'])),
            ),
            // Reminders & deadlines (features/reminders).
            row(
              Icons.event_available_outlined,
              l.remindersTitle,
              () => page(const RemindersScreen()),
              l.remindersHint,
            ),
          ],
          if (d != null) ...[
            SectionHeader(via[d['transport']] ?? d['transport']),
            if (d['endpoint_gone'] == true || d['enabled'] == false)
              ListTile(
                leading: const Icon(Icons.warning_amber),
                title: Text(l.pushGone),
              )
            else
              row(Icons.send_outlined, l.pushSendTest, test),
            row(
              Icons.visibility_outlined,
              l.pushPrivacy,
              privacy,
              privacyLabels[d['privacy']],
            ),
            row(
              Icons.bedtime_outlined,
              l.pushQuiet,
              quiet,
              d['quiet_start'] == null
                  ? null
                  : "${d['quiet_start']} – ${d['quiet_end']} · ${d['quiet_tz']}",
            ),
            row(
              Icons.history,
              l.pushHistory,
              () async => context.push(Routes.notifications),
            ),
          ],
        ],
        if (c != null) row(Icons.link_off, l.pushUnpair, unpair),
      ],
    );
  }
}
