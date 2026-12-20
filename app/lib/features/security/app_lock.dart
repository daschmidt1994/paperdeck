import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';

/// True while the lock screen (or the privacy cover) hides the app content. Lets flows that start native UI on
/// their own, like widget shortcuts, wait for the unlock.
final appLockCoverProvider = Provider<ValueNotifier<bool>>((ref) {
  final notifier = ValueNotifier<bool>(false);
  ref.onDispose(notifier.dispose);
  return notifier;
});

Future<bool> authenticateDevice(BuildContext context) async {
  final l = context.l10n;
  try {
    return await LocalAuthentication().authenticate(
      localizedReason: l.settingsAuthReason,
      biometricOnly: false,
      persistAcrossBackgrounding: true,
      authMessages: [
        AndroidAuthMessages(signInTitle: l.appName, signInHint: l.settingsUnlock, cancelButton: l.actionCancel),
        IOSAuthMessages(localizedFallbackTitle: l.settingsPasscode),
      ],
    );
  } on Exception {
    // Includes unavailable credentials, plugin errors and cancelled prompts.
    return false;
  }
}

/// Keep navigation state alive, but exclude the whole router from painting,
/// accessibility and keyboard input until the device owner authenticates.
class AppLock extends StatefulWidget {
  const AppLock({
    super.key,
    required this.enabled,
    required this.child,
    this.protectScreen = false,
    this.authenticate = authenticateDevice,
    this.now = DateTime.now,
    this.covered,
  });

  final bool enabled;
  final bool protectScreen;
  final Widget child;
  final Future<bool> Function(BuildContext) authenticate;
  final DateTime Function() now;

  /// Mirrors whether the content is covered, see [appLockCoverProvider].
  final ValueNotifier<bool>? covered;

  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> {
  static const _channel = MethodChannel('paperdeck/security');
  late final AppLifecycleListener _listener;
  late bool _locked = widget.enabled;
  bool _checking = false;
  bool _failed = false;
  bool _inactive = false;
  bool _secureError = false;
  DateTime? _backgroundAt;

  @override
  void initState() {
    super.initState();
    final initial = WidgetsBinding.instance.lifecycleState;
    _inactive = initial != null && initial != AppLifecycleState.resumed;
    _listener = AppLifecycleListener(onStateChange: _lifecycle);
    _applyProtection();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _locked && !_inactive) _unlock();
    });
  }

  @override
  void didUpdateWidget(AppLock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.protectScreen != oldWidget.protectScreen) _applyProtection();
    // Settings verifies the device credential before enabling the lock.
    if (!widget.enabled) _locked = false;
  }

  Future<void> _applyProtection() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final enabled = widget.protectScreen;
    try {
      await _channel.invokeMethod<void>('setSecure', enabled);
      if (mounted && _secureError) setState(() => _secureError = false);
    } on Exception {
      if (mounted && enabled && widget.protectScreen) setState(() => _secureError = true);
    }
  }

  void _lifecycle(AppLifecycleState state) {
    setState(() => _inactive = state != AppLifecycleState.resumed);
    // The authentication prompt itself can cause an inactive event.
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _backgroundAt ??= widget.now();
    }
    if (_inactive) return;
    final left = _backgroundAt;
    _backgroundAt = null;
    if (widget.enabled && left != null && widget.now().difference(left) > const Duration(seconds: 30)) {
      _locked = true;
      _failed = false;
    }
    // A cold start may arrive while inactive. Wait for a foreground activity
    // before showing the system prompt and leave failed attempts to Retry.
    if (_locked && !_failed) _unlock();
  }

  Future<void> _unlock() async {
    if (_checking || !_locked) return;
    setState(() => _checking = true);
    final success = await widget.authenticate(context);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _failed = !success;
      _locked = widget.enabled && !success;
    });
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final covered = _locked || (_inactive && (widget.enabled || widget.protectScreen));
    final mirror = widget.covered;
    if (mirror != null && mirror.value != covered) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.covered == mirror) mirror.value = covered;
      });
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: covered,
          child: Offstage(offstage: covered, child: widget.child),
        ),
        if (covered)
          Material(
            color: context.colors.surface,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const IconTile(icon: Icons.lock_outline, size: 72),
                    const SizedBox(height: 16),
                    Text(l.appName, style: context.text.headlineSmall),
                    const SizedBox(height: 24),
                    if (_checking)
                      const CircularProgressIndicator()
                    else if (_locked) ...[
                      if (_failed) Text(l.settingsAuthFailed, textAlign: TextAlign.center),
                      FilledButton(onPressed: _unlock, child: Text(l.settingsUnlock)),
                    ],
                  ],
                ),
              ),
            ),
          )
        else if (_secureError && widget.protectScreen)
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              child: Material(
                color: context.colors.errorContainer,
                child: ListTile(
                  title: Text(l.settingsProtectionFailed),
                  trailing: TextButton(onPressed: _applyProtection, child: Text(l.actionRetry)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
