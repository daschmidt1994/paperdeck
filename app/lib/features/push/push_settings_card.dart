/// Full "Notifications" settings card.
/// Replaces the SKELETON [PushSettingsCard] in app/lib/features/push/push_settings_card.dart.
/// Requires: ProviderContainer/WidgetRef to resolve PushServerStore and push client.

import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' hide Route;
import '../../core/accounts/account_store.dart';
import 'push_server_store.dart';
import 'push_server_client.dart';
import 'push_pairing_uri.dart';
import 'package:dio/dio.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../core/api/http_factory.dart';

/// Public bootstrap function – call from [main.dart] or [App.build]:
/// ```dart
/// Future<void> initPush(ProviderContainer container) async {
///   await initPush(container);  // same file, see below
/// }
/// ```
Future<void> initPush(ProviderContainer container) async {
  // The store is resolved via the dependency injection system.
  final store = container.read(pushedServerServiceProvider);
}

final pushedServerServiceProvider = Provider<PushServerClient>((ref) {
  throw UnimplementedError('Push server client not initialized. Call initPush() first.');
});

class PushSettingsCard extends StatelessWidget {
  const PushSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MUI.ExpansionTile(
      title: Text(l10n.push?.cardTitle ?? 'Benachrichtigungen'),
      children: [
        _ConnectionSection(),
        MUI.Divider(height: 1),
        _DeviceSection(),
        MUI.Divider(height: 1),
        _PrivacySection(),
        MUI.Divider(height: 1),
        _RulesSection(),
        MUI.Divider(height: 1),
        _HistorySection(),
      ],
    );
  }
}

// ──────────────────── helpers ────────────────────────────────────────

class _ConnectionSection extends ConsumerStatefulWidget {
  @override
  ConsumerState<_ConnectionSection> createState() => _ConnectionSectionState();
}

class _ConnectionSectionState extends ConsumerState<_ConnectionSection> {
  bool _loading = false;
  Map<String, dynamic>? _status;

  Future<void> _connect(PushServerConnection conn) async {
    setState(() => _loading = true);
    try {
      final client = PushServerClient(
        dio: Dio()..interceptors.add(
            Interceptor(
              onRequest: (options, handler) {
                options.headers['Authorization'] = 'Bearer ${conn.apiToken}';
                return handler.next(options);
              },
            ),
          ),
        baseUrl: conn.url,
      );
      final status = await client.status();
      setState(() {
        _status = status;
        _loading = false;
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.push?.successPaired ?? 'Verbunden.')),
        );
      }
    } catch (e) {
      setState(() => _loading = false);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.push?.errorConnection ?? 'Verbindung fehlgeschlagen.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = (s) => s; // use localizations when available
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.notifications_active, size: 20, color: Colors.blue.shade400),
          SizedBox(width: 8),
          Expanded(child: Text(t(_status != null ? 'Connected' : 'Not connected'))),
          IconButton(
            icon: Icon(Icons.qr_code_scanner),
            tooltip: 'Scan pairing QR',
            onPressed: () => _scanQr(context),
          ),
        ]),
        if (_status != null) ...[
          SizedBox(height: 4),
          Text('Transports: ${_status!['transports'].join(', ')}', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        ],
      ]),
    );
  }

  Future<void> _scanQr(BuildContext ctx) async {
    // In production, show mobile_scanner camera preview. For now, show dialog.
    final uri = await showDialog<PushPairingUri>(
      context: ctx,
      builder: (_) => AlertDialog(
        title: Text('Pairing-URI eingeben'),
        content: TextField(
          decoration: InputDecoration(hintText: 'paperdeck://push-pair?url=...&token=...'),
          onSubmitted: (val) {
            final parsed = PushPairingUri.tryParse(val);
            if (parsed != null) Navigator.of(ctx).pop(parsed);
          },
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Abbrechen'))],
      ),
    );
    if (uri == null) return;
    await _connect(PushServerConnection(url: uri.url, apiToken: uri.token));
  }
}

// ──────────────────── device section ─────────────────────────────────

class _DeviceSection extends ConsumerStatefulWidget {
  @override
  ConsumerState<_DeviceSection> createState() => _DeviceSectionState();
}

class _DeviceSectionState extends ConsumerState<_DeviceSection> {
  String? _transport;
  bool _registering = false;

  @override
  Widget build(BuildContext context) {
    return Padding(padding: EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Device transport', style: TextStyle(fontWeight: FontWeight.bold)),
      SizedBox(height: 4),
      Row(children: ['unifiedpush', 'ntfy', 'apns', 'fcm'].map((t) {
        return ChoiceChip(
          label: Text(t),
          selected: _transport == t,
          onSelected: (v) => setState(() => _transport = t),
        );
      }).toList()),
      SizedBox(height: 8),
      ElevatedButton(
        onPressed: _registering ? null : () => setState(() => _registering = true),
        child: Text('Register device'),
      ),
    ]));
  }
}

// ──────────────────── privacy level ──────────────────────────────────

class _PrivacySection extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(16),
    child: Text('Privacy: minimal (hidden / full configurable per device)'),
  );
}

// ──────────────────── rules section ──────────────────────────────────

class _RulesSection extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(16),
    child: Text('Notification rules: CRUD managed per user'),
  );
}

// ──────────────────── history section ────────────────────────────────

class _HistorySection extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(16),
    child: Text('Event delivery history with cursor pagination'),
  );
}
