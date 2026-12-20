#!/usr/bin/env bash
# Run from app on a fresh macOS runner.
set -euo pipefail
umask 077
mkdir -p dist
plutil -replace aps-environment -string production ios/Runner/Runner.entitlements

if [[ -z $IOS_CERTIFICATE_P12_BASE64 || -z $IOS_CERTIFICATE_PASSWORD ||
      -z $IOS_PROVISIONING_PROFILE_BASE64 || -z $IOS_TEAM_ID ]]; then
  echo '::notice::iOS signing secrets incomplete, archiving without signing'
  flutter build ipa --release --no-codesign
  ditto -c -k --keepParent build/ios/archive/*.xcarchive dist/paperdeck-unsigned.xcarchive.zip
  exit 0
fi

work=$(mktemp -d "$RUNNER_TEMP/signing.XXXXXX")
keychain="$work/signing.keychain-db"
profile=""
cleanup() {
  security delete-keychain "$keychain" || true
  if [[ -n $profile ]]; then rm -f "$profile"; fi
  rm -rf "$work"
}
trap cleanup EXIT
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
printf '%s' "$IOS_CERTIFICATE_P12_BASE64" | base64 -D > "$work/distribution.p12"
security import "$work/distribution.p12" -P "$IOS_CERTIFICATE_PASSWORD" -f pkcs12 -k "$keychain" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"

printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | base64 -D > "$work/app.mobileprovision"
security cms -D -i "$work/app.mobileprovision" > "$work/profile.plist"
uuid=$(python3 ../.github/scripts/configure-ios.py "$work/profile.plist" "$work/export.plist")
profile="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$uuid.mobileprovision"
mkdir -p "$(dirname "$profile")"
cp "$work/app.mobileprovision" "$profile"
unset IOS_CERTIFICATE_P12_BASE64 IOS_CERTIFICATE_PASSWORD IOS_PROVISIONING_PROFILE_BASE64

flutter build ipa --release --export-options-plist="$work/export.plist"
cp build/ios/ipa/*.ipa dist/paperdeck.ipa
