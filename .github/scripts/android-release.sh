#!/usr/bin/env bash
# Run from app on the Linux release runner.
set -euo pipefail
umask 077
export PAPERDECK_KEYSTORE_FILE="$RUNNER_TEMP/paperdeck.keystore"
trap 'rm -f "$PAPERDECK_KEYSTORE_FILE"' EXIT
printf '%s' "${ANDROID_KEYSTORE_BASE64:?Missing Android keystore}" | base64 --decode > "$PAPERDECK_KEYSTORE_FILE"
unset ANDROID_KEYSTORE_BASE64

defines=()
for key in FIREBASE_API_KEY FIREBASE_APP_ID FIREBASE_PROJECT_ID FIREBASE_SENDER_ID \
  HOSTED_PUSH_URL PLAY_INTEGRITY_CLOUD_PROJECT; do
  if [[ -n ${!key:-} ]]; then
    defines+=("--dart-define=$key=${!key}")
  fi
done

# Stage each output before the next Gradle invocation replaces it.
# dist/ becomes the GitHub release (github flavor APKs), dist-play/ only a workflow artifact (play flavor bundle).
mkdir -p dist dist-play
outputs=build/app/outputs
github=(--release --flavor github --dart-define=DISTRIBUTION=github "${defines[@]}")
flutter build apk "${github[@]}" --split-per-abi
for abi in armeabi-v7a arm64-v8a x86_64; do
  cp "$outputs/flutter-apk/app-$abi-github-release.apk" "dist/paperdeck-$abi.apk"
done
flutter build apk "${github[@]}"
cp "$outputs/flutter-apk/app-github-release.apk" dist/paperdeck-universal.apk
flutter build appbundle --release --flavor play --dart-define=DISTRIBUTION=play "${defines[@]}"
cp "$outputs/bundle/playRelease/app-play-release.aab" dist-play/paperdeck-play.aab

cd dist
for apk in *.apk; do
  "$ANDROID_HOME/build-tools/37.0.0/apksigner" verify --verbose "$apk"
done
# Bundles use JAR signatures. jarsigner can exit successfully for unsigned inputs.
jarsigner -J-Duser.language=en -verify ../dist-play/paperdeck-play.aab | grep -F 'jar verified.'
# Plain file names: the in-app updater looks entries up by asset name.
sha256sum -- *.apk > SHA256SUMS
