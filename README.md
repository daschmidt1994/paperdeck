# Paperdeck – ein nativer Flutter-Client für Paperless-ngx

> **English:** Paperdeck is a native Flutter app (Android & iOS) for self-hosted
> [Paperless-ngx](https://github.com/paperless-ngx/paperless-ngx) document management.
> It provides real-time push notifications when documents arrive, offline document
> viewing via embedded PDF rendering, and full localisation support (EN/DE).

## Screenshots

_(Screenshots from the actual app will be added here once available.)_

## Features

| Feature | Status |
|---------|--------|
| Connect to Paperless-ngx API (v10) | ✅ |
| Dashboard with stats, document types, saved views | ✅ |
| Document search, filter by tags/correspondents | ✅ |
| Offline PDF viewer (pdfrx + pdfium WASM) | ✅ |
| Real-time push notifications (APNs / FCM / UnifiedPush) | ✅ |
| QR-code scanner for receipts (cunning_document_scanner) | ✅ |
| Face ID / fingerprint login (local_auth) | ✅ |
| Multi-account support | ✅ |
| Full EN/DE localisation | ✅ |
| Material 3 dark + light theme | ✅ |
| Self-hosted push server | ✅ |

## Architecture

```mermaid
graph LR
    subgraph Mobile["📱 paperdeck (Flutter)"]
        A[Dashboard]
        B[Documents]
        C[Labels]
        D[Papierkorb]
    end

    subgraph Server["⚙️ Paperless-ngx"]
        P1[API v10]
        P2[Storage]
    end

    subgraph PushServer["🔔 push-server"]
        S1[WebSocket Hub]
        S2[Webhook Handler]
        S3[Sender APNs/FCM/UP]
        S4[SQLite DB]
    end

    A -- dio HTTP --> P1
    B -- dio HTTP --> P1
    C -- dio HTTP --> P1
    D -- dio HTTP --> P1
    P1 -- webhook POST --> S2
    S2 -- register device --> S4
    S4 -- poll sync --> P1
    S1 -- subscribe devices --> S4
    S3 -- APNs → Apple --> Devices
    S3 -- FCM → Google --> Devices
    S3 -- UP → own endpoint --> Devices
```

**Flows:**
1. **Paperless ↔ App** — REST API (dio) for CRUD operations. The app polls periodically.
2. **Push Server ↔ Paperless** — Receives webhooks, also polls via `/api/documents/` for missing events. Stores device registrations in SQLite.
3. **Push Server → Devices** — WebSocket for real-time push; delivers via APNs (iOS), FCM (Android), or UnifiedPush (F-Droid).

## Installation

### Android

Download APKs or AABs from **[GitHub Releases](https://github.com/daschmidt1994/PaperNext-Selfhosted/releases)**.
APKs are split per ABI (`armeabi-v7a`, `arm64-v8a`, `x86_64`).

### iOS (TestFlight)

Join the TestFlight beta through the link in **[GitHub Releases](https://github.com/daschmidt1994/PaperNext-Selfhosted/releases)**.

## Connecting to Paperless-ngx

1. Open Paperdeck on your phone.
2. Enter the **base URL** of your Paperless-ngx installation (e.g. `https://paperless.example.com`).
3. Log in with either:
   - **Username + password** (standard login)
   - **Token** (create one in Paperless Settings → Tokens)
4. For custom headers (mTLS, reverse proxy auth): tap *Settings → Connection → Advanced Headers*.
5. For self-signed certificates: enable the certificate fingerprint option and paste the SHA-256 fingerprint.
6. Tap *Save* and wait for the first sync.

## Push Server Installation

The push server is optional but recommended for instant notifications.

### Docker Compose (quick start)

```bash
git clone https://github.com/daschmidt1994/PaperNext-Selfhosted.git
cd PaperNext-Selfhosted

# Pull the latest image from GHCR
docker pull ghcr.io/daschmidt1994/paperdeck-push:latest

# Start with minimal config
cp docker/compose.yml docker-compose.override.yml
# Or use the full example with ntfy relay:
# cp docker/compose-ntfy.yml docker-compose.override.yml

docker compose up -d
```

### Reverse Proxy Examples

Configuration examples are provided in `docker/examples/`:

| Proxy       | File                        | Notes                         |
|-------------|-----------------------------|-------------------------------|
| Traefik     | `docker/examples/traefik.yml` | labels, TLS, auto-routing    |
| NPM         | `docker/examples/nginx-proxy-manager.md` | JSON addon format    |
| Caddy       | `docker/examples/Caddyfile`    | simple Caddy config          |
| Tailscale   | `docker/examples/tailscale.yml` | direct Tailscale Serve      |
| Portainer   | `docker/examples/portainer.md` | container dashboard config   |

## Push Setup (for the push server)

Choose **one** notification channel per platform:

| Channel  | Required Secrets                                    | Platform |
|----------|-----------------------------------------------------|----------|
| APNs     | `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_KEY_BASE64`    | iOS      |
| FCM      | `FCM_SERVICE_ACCOUNT_JSON`                          | Android  |
| UnifiedPush | `UP_ENDPOINT`, `UP_SECRET`, `UP_PUBLIC_KEY`       | F-Droid  |

See each worker's secrets table below for all CI/secret names.

## GitHub Secrets Reference

### App Signing (Android)

| Secret                      | Source                                      | Required              |
|-----------------------------|---------------------------------------------|-----------------------|
| `ANDROID_KEYSTORE_BASE64`   | Base64-encoded PKCS#12 keystore             | ✅ Release builds only |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password                           | ✅                    |
| `ANDROID_KEY_ALIAS`         | Key alias inside the keystore               | ✅                    |
| `ANDROID_KEY_PASSWORD`      | Key-specific password                       | ✅                    |

**Creating an Android keystore:**

```bash
keytool -genkeypair -v \
  -keystore release.keystore \
  -keyalg RSA -keysize 4096 -validity 10950 \
  -storetype PKCS12 \
  -alias release \
  -dname "CN=Paperdeck, OU=Dev, O=Selfhosted, L=City, ST=State, C=AT"

base64 release.keystore > release.keystore.b64
```

Copy the base64 output into the `ANDROID_KEYSTORE_BASE64` secret. **Back up the keystore somewhere safe** — if lost, you cannot update existing installs.

### iOS Signinig

| Secret                             | Purpose                                        |
|------------------------------------|-------------------------------------------------|
| `IOS_CERTIFICATE_P12_BASE64`       | Certificates + private key bundle (with password)|
| `IOS_CERTIFICATE_PASSWORD`         | P12 file password                               |
| `IOS_PROVISIONING_PROFILE_BASE64`  | Distribution provisioning profile (.mobileprovision) |
| `IOS_TEAM_ID`                      | Your Apple Developer Team ID                   |
| `APP_STORE_CONNECT_API_KEY_ID`     | AS Connect API key ID (for TestFlight upload)  |
| `APP_STORE_CONNECT_ISSUER_ID`      | AS Connect issuer UUID                           |
| `APP_STORE_CONNECT_API_KEY_BASE64` | Base64-encoded `.p8` API key file              |

### Optional Build Configs (FCM at compile time)

| Secret           | Used as Dart define              | Effect                     |
|------------------|----------------------------------|----------------------------|
| `FIREBASE_API_KEY`      | `--dart-define FIREBASE_API_KEY=...`     | Enables FCM                |
| `FIREBASE_APP_ID`       | `--dart-define FIREBASE_APP_ID=...`     | Registers Firebase project |
| `FIREBASE_PROJECT_ID`   | `--dart-define FIREBASE_PROJECT_ID=...` | Push server connects here   |
| `FIREBASE_SENDER_ID`    | `--dart-define FIREBASE_SENDER_ID=...`  | FCM sender identification   |

Without these, Firebase init is skipped and push falls back to WebSockets / UnifiedPush.

## Update Guide

1. Check [Releases](https://github.com/daschmidt1994/PaperNext-Selfhosted/releases) for the newest version.
2. Download the APK/AAB or join the updated TestFlight build.
3. On Android, uninstall the old version before installing the new signed one (same keystore required).
4. The push server handles itself — just `docker compose pull && docker compose up -d`.

## Troubleshooting

| Problem                              | Likely Cause                                | Fix                                   |
|--------------------------------------|---------------------------------------------|--------------------------------------|
| `No release keystore found`          | Missing Android signing secrets             | Set `ANDROID_KEYSTORE_BASE64` etc.   |
| `Debug builds … blocked`            | Running `flutter build apk` without opt-in  | Add `-Ppaperdeck.allowDebugSigning=true` |
| APNs notifications not arriving      | Wrong environment in Runner.entitlements    | Switch `<string>development</string>` to `production` |
| Build hangs on `kspDebugKotlin`     | Kotlin daemon deadlock on CI                | See `gradle.properties` `org.gradle.parallel=false` |
| `dependency-review-action` fails     | Private repo without GH Advanced Security   | Job guarded by `if: !repo.private`   |
| Token expired for push server        | Paperless token rotated                     | Re-authenticate in app settings      |
| Docs show wrong language             | No localized strings loaded                 | Run `dart run tool/merge_arb.dart && flutter gen-l10n` |

## Security & Privacy

- **Self-hosted only.** No third-party servers are contacted except for push notifications (when configured).
- **End-to-end encryption:** Traffic uses HTTPS/TLS. No data is stored locally beyond cached document thumbnails.
- **No telemetry.** Zero analytics, crash reports, or usage tracking.
- **Local auth:** Biometric login uses the device's secure enclave/TEE — passwords never leave the phone.
- **FOSS.** Licensed under GPL-3.0-only.

---

© 2024–2026 Daniel Schmidt. Released under [GPL-3.0-only](LICENSE).
