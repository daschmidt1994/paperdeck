import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/widgets/common.dart';
import 'push_pairing_uri.dart';
import 'push_server_client.dart';

Future<bool> confirmPush(
  BuildContext context,
  String title,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.actionContinue),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> choosePushOption(
  BuildContext context,
  String title,
  Map<String, String> values,
) => showDialog<String>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(title),
    children: [
      for (final e in values.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, e.key),
          child: Text(e.value),
        ),
    ],
  ),
);

class PairDialog extends StatefulWidget {
  const PairDialog({super.key});
  @override
  State<PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<PairDialog> {
  final url = TextEditingController(), token = TextEditingController();
  bool invalid = false;
  @override
  void dispose() {
    url.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    bool handled = false;
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(context.l10n.pushScan)),
          body: MobileScanner(
            errorBuilder: (context, _) => EmptyState(
              icon: Icons.no_photography_outlined,
              title: context.l10n.pushCamera,
            ),
            onDetect: (capture) {
              final raw = capture.barcodes
                  .where((b) => b.format == BarcodeFormat.qrCode)
                  .firstOrNull
                  ?.rawValue;
              if (handled || raw == null || !context.mounted) return;
              handled = true;
              Navigator.pop(context, raw);
            },
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final fields = PushPairingUri.tryParse(result);
    setState(() {
      invalid = fields == null;
      url.text = fields?.url ?? '';
      token.text = fields?.token ?? '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.pushPair),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton.icon(
            onPressed: scan,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(l.pushScan),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(labelText: l.pushUrl),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l.pushToken,
              errorText: invalid ? l.pushInvalid : null,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.actionCancel),
        ),
        FilledButton(
          onPressed: () async {
            final pair = PushPairingUri.fromFields(url.text, token.text);
            if (pair == null) {
              setState(() => invalid = true);
              return;
            }
            if (pair.url.startsWith('http:') &&
                !await confirmPush(context, l.pushUrl, l.pushHttp)) {
              return;
            }
            if (context.mounted) Navigator.pop(context, pair);
          },
          child: Text(l.pushPair),
        ),
      ],
    );
  }
}

String clockTime(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class QuietDialog extends StatefulWidget {
  const QuietDialog(this.device, {super.key});
  final Json device;
  @override
  State<QuietDialog> createState() => _QuietDialogState();
}

class _QuietDialogState extends State<QuietDialog> {
  late bool enabled = widget.device['quiet_start'] != null;
  late String start = widget.device['quiet_start'] ?? '22:00',
      end = widget.device['quiet_end'] ?? '07:00';
  late final zone = TextEditingController(
    text: widget.device['quiet_tz'] ?? 'UTC',
  );
  @override
  void dispose() {
    zone.dispose();
    super.dispose();
  }

  Future<void> pick(bool from) async {
    final parts = (from ? start : end).split(':').map(int.parse);
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: parts.first, minute: parts.last),
    );
    if (time != null && mounted) {
      setState(() {
        if (from) {
          start = clockTime(time);
        } else {
          end = clockTime(time);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.pushQuiet),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            title: Text(l.pushEnabled),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
          if (enabled) ...[
            ListTile(
              title: Text(l.pushStart),
              trailing: Text(start),
              onTap: () => pick(true),
            ),
            ListTile(
              title: Text(l.pushEnd),
              trailing: Text(end),
              onTap: () => pick(false),
            ),
            TextField(
              controller: zone,
              decoration: InputDecoration(
                labelText: l.pushZone,
                hintText: 'Europe/Vienna',
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.actionCancel),
        ),
        FilledButton(
          onPressed: enabled && start == end
              ? null
              : () => Navigator.pop(context, <String, dynamic>{
                  'quiet_start': enabled ? start : null,
                  'quiet_end': enabled ? end : null,
                  'quiet_tz': enabled ? zone.text.trim() : 'UTC',
                }),
          child: Text(l.actionSave),
        ),
      ],
    );
  }
}
