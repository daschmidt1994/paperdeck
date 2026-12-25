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
mkdir -p dist
outputs=build/app/outputs
flutter build apk --release --split-per-abi "${defines[@]}"
for abi in armeabi-v7a arm64-v8a x86_64; do
  cp "$outputs/flutter-apk/app-$abi-release.apk" "dist/paperdeck-$abi.apk"
done
flutter build apk --release "${defines[@]}"
cp "$outputs/flutter-apk/app-release.apk" dist/paperdeck-universal.apk
flutter build appbundle --release "${defines[@]}"
cp "$outputs/bundle/release/app-release.aab" dist/paperdeck.aab

cd dist
for apk in *.apk; do
  "$ANDROID_HOME/build-tools/37.0.0/apksigner" verify --verbose "$apk"
done
# Bundles use JAR signatures. jarsigner can exit successfully for unsigned inputs.
jarsigner -J-Duser.language=en -verify paperdeck.aab | grep -F 'jar verified.'
# Plain file names: the in-app updater looks entries up by asset name.
sha256sum -- *.apk *.aab > SHA256SUMS
