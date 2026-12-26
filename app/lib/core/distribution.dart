import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How this build reaches its users: the `play` and `github` Android flavors (see docs/dev/ci.md).
enum Distribution {
  /// Google Play: the store updates the app, so there is no self-updater and no release polling.
  play,

  /// APK from GitHub releases with the in-app updater. Default for local builds and iOS.
  github,
}

/// Either signal is enough for [Distribution.play], so that a `--flavor play` build with a forgotten
/// `--dart-define=DISTRIBUTION=play` never ships the updater.
Distribution distributionFrom(String define, String? flavor) =>
    define == Distribution.play.name || flavor == Distribution.play.name ? Distribution.play : Distribution.github;

/// Compile-time value of this build.
final Distribution buildDistribution = distributionFrom(
  const String.fromEnvironment('DISTRIBUTION', defaultValue: 'github'),
  appFlavor,
);

/// Overridden in tests.
final distributionProvider = Provider<Distribution>((ref) => buildDistribution);
