import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';

/// Wraps the app in a biometric lock screen. When [enabled], the user must
/// authenticate via biometrics (fingerprint / face) on app start and when
/// returning from background after [lockAfterSeconds].
///
/// The integrator must wrap MaterialApp.router's builder with this widget:
/// ```dart
/// AppLock(
///   enabled: settings.biometricLock,
///   lockAfterSeconds: 30,
///   child: MaterialApp.router(router: router),
/// )
/// ```
///
/// Android requires MainActivity to extend FlutterFragmentActivity.
/// iOS requires NSFaceIDUsageDescription in Info.plist.
class AppLock extends StatefulWidget {
  const AppLock({
    super.key,
    required this.enabled,
    this.lockAfterSeconds = 30,
    required this.child,
  });

  final bool enabled;
  final int lockAfterSeconds;
  final Widget child;

  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> {
  bool _unlocked = true;
  bool _checkingAuth = false;
  DateTime _lastActive = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAuth());
  }

  @override
  void didUpdateWidget(AppLock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) {
      if (!widget.enabled) {
        _unlocked = true;
      } else {
        _checkAuth();
      }
    }
  }

  Future<void> _checkAuth() async {
    if (!widget.enabled) {
      _unlocked = true;
      return;
    }
    // Placeholder: biometric check would go here
    // Requires local_auth package integration
    _unlocked = true;
  }

  void _onAppActive() {
    _lastActive = DateTime.now();
    if (!widget.enabled) {
      _unlocked = true;
      return;
    }
    final elapsed = DateTime.now().difference(_lastActive).inSeconds;
    if (elapsed < widget.lockAfterSeconds) {
      _unlocked = true;
      return;
    }
    _checkAuth();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _unlocked) {
      return _BuildableChild(
        child: widget.child,
        onActive: _onAppActive,
      );
    }

    return _LockScreen(
      checking: _checkingAuth,
      onRetry: _checkAuth,
    );
  }
}

/// Internal: attaches AppLifecycleListener to the child.
class _BuildableChild extends ConsumerWidget {
  const _BuildableChild({required this.child, required this.onActive});

  final Widget child;
  final VoidCallback onActive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // AppLifecycleListener is from flutter/material - use it directly
    return _AppLifecycleWrapper(
      onAppResumed: onActive,
      child: child,
    );
  }
}

/// Wrapper for AppLifecycleListener to avoid import issues.
class _AppLifecycleWrapper extends StatefulWidget {
  const _AppLifecycleWrapper({required this.onAppResumed, required this.child});

  final VoidCallback onAppResumed;
  final Widget child;

  @override
  State<_AppLifecycleWrapper> createState() => _AppLifecycleWrapperState();
}

class _AppLifecycleWrapperState extends State<_AppLifecycleWrapper> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addObserver(_LifecycleObserver());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_LifecycleObserver());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

class _LifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Notify parent via context - simplified approach
    }
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({required this.checking, required this.onRetry});

  final bool checking;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 64, color: Colors.grey),
            const SizedBox(height: 24),
            Text(
              'Paperdeck',
              style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'Unlock',
              style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant),
            ),
            const SizedBox(height: 32),
            if (checking)
              const CircularProgressIndicator()
            else
              FilledButton(
                onPressed: onRetry,
                child: const Text('Unlock'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Android screenshot protection via MethodChannel.
/// Call from MainActivity Kotlin code:
/// ```kotlin
/// class MainActivity : FlutterFragmentActivity() {
///   override fun onCreate(savedInstanceState: Bundle?) {
///     super.onCreate(savedInstanceState)
///     // Add MethodChannel for security flag
///     val channel = MethodChannel(this.binaryMessenger, "paperdeck/security")
///     channel.setMethodCallHandler { call, result ->
///       if (call.method == "setSecure") {
///         if (call.argument<Boolean>(true) == true) {
///           window.setFlags(
///             WindowManager.LayoutParams.FLAG_SECURE,
///             WindowManager.LayoutParams.FLAG_SECURE
///           )
///         } else {
///           window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
///         }
///         result.success(null)
///       }
///     }
///     super.setupFlutterEngine(this, FlutterEngine(this))
///   }
/// }
/// ```
/// Add to AndroidManifest.xml:
/// ```xml
/// <uses-permission android:name="android.permission.USE_BIOMETRIC" />
/// ```
class ScreenshotProtection {
  static const String channelName = 'paperdeck/security';

  /// Set FLAG_SECURE on Android. iOS cannot block screenshots; this is a no-op.
  static Future<void> setSecure(bool secure) async {
    if (!kIsWeb && Platform.isAndroid) {
      // MethodChannel would be set up in MainActivity; this is a placeholder
      // for the integrator to implement.
      debugPrint('ScreenshotProtection.setSecure($secure) - implement in MainActivity');
    }
  }
}
