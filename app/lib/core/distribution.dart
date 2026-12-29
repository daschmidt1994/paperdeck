import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How this build reaches its users: the `play`, `github` and `dev` Android flavors (see docs/dev/ci.md).
enum Distribution {
  /// Google Play: the store updates the app, so there is no self-updater and no release polling.
  play,

  /// APK from GitHub releases with the in-app updater. Default for local builds and iOS.
  github,

  /// Test build of a branch or pull request (`at.daschmidt.paperdeck.dev`, installed next to the regular app). It has
  /// no self-updater, because every GitHub release is the regular app, and no donation link.
  dev,
}

/// Either signal is enough for [Distribution.play], so that a `--flavor play` build with a forgotten
/// `--dart-define=DISTRIBUTION=play` never ships the updater. `play` wins over `dev`, `dev` over `github`.
Distribution distributionFrom(String define, String? flavor) {
  bool says(Distribution d) => define == d.name || flavor == d.name;
  if (says(Distribution.play)) return Distribution.play;
  if (says(Distribution.dev)) return Distribution.dev;
  return Distribution.github;
}

/// Compile-time value of this build.
final Distribution buildDistribution = distributionFrom(
  const String.fromEnvironment('DISTRIBUTION', defaultValue: 'github'),
  appFlavor,
);

/// Overridden in tests.
final distributionProvider = Provider<Distribution>((ref) => buildDistribution);
