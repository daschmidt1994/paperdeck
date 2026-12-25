import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../push_bootstrap.dart' show firebaseConfigured;

/// Build-time configuration of "Paperdeck Push" (the operator's relay, `docs/dev/hosted-push-api.md`).
/// No host is compiled in: builds without `--dart-define=HOSTED_PUSH_URL=…` do not offer the feature.
class HostedConfig {
  const HostedConfig({this.url = '', this.cloudProject = 0, this.available = false});

  /// Base URL of the relay, without `/v1`.
  final String url;

  /// Google Cloud project number for Play Integrity; 0 for development relays without integrity checks.
  final int cloudProject;

  /// Android with FCM and a relay URL. iOS follows once the relay supports APNs.
  final bool available;
}

final hostedConfigProvider = Provider<HostedConfig>((_) => hostedBuildConfig());

HostedConfig hostedBuildConfig() {
  const url = String.fromEnvironment('HOSTED_PUSH_URL');
  return HostedConfig(
    url: url.replaceFirst(RegExp(r'/+$'), ''),
    cloudProject: int.tryParse(const String.fromEnvironment('PLAY_INTEGRITY_CLOUD_PROJECT')) ?? 0,
    available: url.isNotEmpty && Platform.isAndroid && firebaseConfigured,
  );
}
