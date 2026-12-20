# Paperdeck

**Paperdeck is a native Flutter client for an existing Paperless-ngx server.** It runs on Android and iOS. The optional self-hosted push service handles notifications. You can connect directly to Paperless without running that service.

[App installieren](#app-installieren) · [Paperless verbinden](#paperless-verbinden) · [Push-Server](#push-server-installieren) · [Benachrichtigungen](#benachrichtigungen) · [Eigene Builds](#eigene-builds) · [Fehlersuche](#fehlersuche)

## Funktionen und Stand

Paperdeck setzt eine erreichbare [Paperless-ngx](https://docs.paperless-ngx.com/)-Instanz voraus. Referenz für die Entwicklung ist Paperless-ngx 3.6.2 mit API v10. Beim Anmelden handeln App und Server die API-Version aus.

- Anmeldung mit Token oder Benutzername und Passwort, getrennte Konten und eigene Verbindungsoptionen pro Instanz.
- Startseite mit Dokumentstatistik, Dokumenttypen und gespeicherten Ansichten. Bei Netzwerkfehlern können bereits abgerufene Daten aus dem lokalen Cache erscheinen.
- Deutsche und englische Oberfläche, helles und dunkles Material-3-Design.
- Optionaler Push-Server mit Weboberfläche, Regeln, Erinnerungen, Webhooks und regelmäßigen Abfragen.

**Entwicklungsstand dieses Zweigs** — Dokumentansicht und Suche, Labels, Posteingang, Scanner, Upload, Einstellungen und mobile Push-Registrierung werden separat integriert. Die Anleitung beschreibt auch die dafür nötige Einrichtung. Prüfe vor dem Einsatz die [Versionshinweise](CHANGELOG.md) und die [offenen Prüfungen](TODO.md).

## Screenshots

Eigene Aufnahmen der Startseite, Dokumentliste und Einstellungen folgen nach der Geräteprüfung unter `docs/screenshots/`. Dafür werden ausschließlich Beispieldaten verwendet.

## App installieren

| Plattform | Installation |
| --- | --- |
| Android ab 7.0 (API 24) | Unter [Releases](https://github.com/daschmidt1994/paperdeck/releases) die `paperdeck-universal.apk` oder die kleinere APK für die eigene Architektur herunterladen. Auf vielen aktuellen Smartphones passt `arm64-v8a`. |
| iOS ab 15.0 | Mit einer Einladung über TestFlight installieren oder über Xcode für das eigene Gerät signieren. Ein unsigniertes `.xcarchive.zip` lässt sich nicht direkt installieren. |

Für Android die passende Zeile aus `SHA256SUMS` im Downloadordner prüfen, z. B. unter Linux mit `grep 'paperdeck-universal.apk$' SHA256SUMS | sha256sum -c -`. Anschließend die APK öffnen und bei Bedarf die Installation aus dieser Quelle vorübergehend erlauben. Die AAB ist für die Verteilung über Google Play vorgesehen. Die App- und Paketdownloads erfordern bei privater Sichtbarkeit Zugriff auf GitHub.

## Paperless verbinden

1. Die Basisadresse der Instanz eingeben, etwa `https://dokumente.example.org`. Bei einer Installation unter einem Unterpfad gehört dieser zur Adresse. `/api/` weglassen.
2. Den persönlichen Paperless-API-Token einfügen oder Benutzername und Passwort verwenden. Beim Passwortverfahren fordert die App einen Token an und speichert diesen für weitere Anfragen.
3. Bei Bedarf die erweiterten Optionen unten einrichten. Verbindung bestätigen. Nach erfolgreicher Abfrage der Dokumentliste öffnet sich die Startseite.

| Situation | Einstellung |
| --- | --- |
| Zugangsproxy | Zusätzliche HTTP-Header jeweils als Name und Wert eintragen, etwa `CF-Access-Client-Id` und `CF-Access-Client-Secret`. `Authorization` für Paperless freihalten. |
| Private Zertifizierungsstelle | Die eigene CA im PEM-Format importieren. Der Hostname muss zum Serverzertifikat passen. |
| Client-Zertifikat (mTLS) | PKCS#12-Datei (`.p12` oder `.pfx`) mit Zertifikat und privatem Schlüssel auswählen und das Importpasswort angeben. |
| Selbstsigniertes Zertifikat | Den angezeigten SHA-256-Fingerabdruck über einen unabhängigen, vertrauenswürdigen Weg vergleichen. Nur bei exakter Übereinstimmung bestätigen. |

Die Fingerabdruckfreigabe gilt zusätzlich zur normalen Zertifikatsprüfung. Nach einem Zertifikatswechsel den neuen Abdruck erneut prüfen. Auf dem Server zeigt `openssl x509 -in server.pem -noout -fingerprint -sha256` den Abdruck des dort hinterlegten Zertifikats. Bei TLS-Terminierung am Proxy zählt dessen Zertifikat.

## Architektur

```mermaid
flowchart LR
  A[Flutter-App] -->|HTTPS und API-Token| P[Paperless-ngx]
  A --> K[Keychain oder Keystore]
  A --> C[Lokaler SQLite-Cache]
  A -. Registrierung .-> S[Optionaler Push-Server]
  P -. Webhook .-> S
  S -. Abfrage .-> P
  S -. Benachrichtigung .-> D[UnifiedPush / FCM / APNs]
  D -. Zustellung .-> A
```

Dokumente ruft die App direkt von Paperless ab. Der Push-Server benötigt eigene Zugriffsrechte für die Überwachung. Mehr dazu in der [App-Architektur](docs/dev/app-architecture.md) und im [API-Vertrag](docs/dev/push-server-api.md).

## Push-Server installieren

Du brauchst Docker mit Compose v2 und einen HTTPS-Endpunkt, den Paperless und die Geräte erreichen. Für ein privates GHCR-Paket zuerst mit `docker login ghcr.io -u DEIN_GITHUB_NAME` anmelden. Als Passwort dient ein [klassischer Token mit Paket-Leserechten](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry) (`read:packages`).

In einem **neuen Verzeichnis** diese `compose.yaml` speichern. Das Beispiel bezieht das Image direkt aus GHCR und bindet Port 8080 an den lokalen Rechner. Adresse anpassen.

```yaml
services:
  push:
    image: ghcr.io/daschmidt1994/paperdeck-push:${PAPERDECK_IMAGE_TAG:-latest}
    restart: unless-stopped
    ports:
      - "127.0.0.1:8080:8080"
    environment:
      PAPERDECK_PUBLIC_URL: https://push.example.org
      PAPERDECK_UPDATE_REPO: daschmidt1994/paperdeck
      PAPERDECK_UPDATE_CHECK: "false"
    volumes:
      - paperdeck-data:/data

volumes:
  paperdeck-data:
```

```sh
docker compose up -d
docker compose ps
curl --fail http://127.0.0.1:8080/readyz
```

Beim ersten Start liegen SQLite-Datenbank und Schlüssel unter `/data`. Ohne gesetztes Admin-Passwort erzeugt der Server für `admin` ein Passwort in `/data/initial-admin-password.txt`. Die Datei nur in einer privaten Sitzung lesen, das Passwort ändern und die Datei anschließend löschen. Den Datenbestand samt `secret.key` geschützt sichern.

### Reverse Proxy

Auf demselben Host HTTPS am Proxy terminieren und an `127.0.0.1:8080` weiterleiten. Bei einem Proxy in Docker beide Dienste in dasselbe Netz aufnehmen und `push:8080` als Ziel verwenden. Nur die tatsächlichen Proxy-Adressen in `PAPERDECK_TRUSTED_PROXIES` eintragen. [Beispiele](docker/examples/) gibt es unter anderem für [Caddy](docker/examples/Caddyfile), [Traefik](docker/examples/traefik.yml) und [Nginx Proxy Manager](docker/examples/nginx-proxy-manager.md). Hostnamen, Netzwerk und Image mit obigem Beispiel abgleichen.

Für einen vorhandenen PostgreSQL-Dienst kann eine zusätzliche `compose.override.yaml` die Verbindung ergänzen. Vor dem ersten Start eine URL der Form `postgresql+psycopg://user:pass@db:5432/paperdeck` als `PAPERDECK_DB_URL` geschützt bereitstellen. Ein späterer Wechsel überträgt keine SQLite-Daten.

```yaml
services:
  push:
    environment:
      DATABASE_URL: ${PAPERDECK_DB_URL:?Datenbank-URL fehlt}
```

## Benachrichtigungen

1. In der Weboberfläche des Push-Servers eine Instanz mit Paperless-Adresse und eigenem Token anlegen. Erforderliche Header und CA separat hinterlegen, die Verbindung testen.
2. Für zeitnahe Ereignisse den Paperless-Workflow mit Webhook einrichten. Das Webhook-Geheimnis vertraulich behandeln. Alternativ die regelmäßigen Abfragen nutzen.
3. Einen persönlichen Push-Token im Bereich für Benutzer und Tokens erzeugen. In einer App-Version mit Push-Unterstützung unter **Einstellungen → Benachrichtigungen** den Kopplungs-QR-Code scannen oder Push-URL und Push-Token eingeben. Konto zuordnen und Benachrichtigungen erlauben.
4. Transport auswählen, Gerät registrieren, eine Testnachricht senden und anschließend Regeln und Ruhezeiten festlegen.

| Transport | Voraussetzungen |
| --- | --- |
| UnifiedPush (Android) | Einen Distributor wie ntfy auf dem Gerät installieren und konfigurieren. In Paperdeck den Distributor auswählen. Der Server benötigt Zugriff auf den vom Distributor bereitgestellten Endpunkt. |
| FCM (Android) | Android-App `at.daschmidt.paperdeck` in Firebase anlegen, die vier Clientwerte beim Build übergeben und die [FCM HTTP v1 API](https://firebase.google.com/docs/cloud-messaging/send/v1-api) aktivieren. Auf dem Push-Server ein berechtigtes Dienstkonto desselben Projekts einrichten. |
| APNs (iOS) | Push Notifications für die App-ID aktivieren. Dem Server einen [APNs-Schlüssel](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) (`.p8`), Key-ID, Team-ID und Topic `at.daschmidt.paperdeck` bereitstellen. Entwicklungsprofile verwenden Sandbox, TestFlight und App Store verwenden Produktion. |

Die Serverversion in diesem Zweig unterstützt UnifiedPush und ntfy. Für APNs und FCM eine Serverversion mit dem jeweiligen Transport und die zugehörige App-Version verwenden. Die Betreiber-Zugangsdaten gehören ausschließlich in die geschützte Serverkonfiguration. Weder der Kopplungscode noch eine App darf den privaten APNs-Schlüssel oder das Firebase-Dienstkonto enthalten.

## Eigene Builds

Die [Entwicklungsanleitung](app/README.md) beschreibt Flutter, Paketauflösung und Übersetzungen. Die folgenden Befehle laufen nach dieser Vorbereitung in `app/`.

### Android signieren

Für Updates den bisherigen Signaturschlüssel weiterverwenden. Für eine neue, unabhängige Distribution lässt sich mit dem [JDK-Werkzeug keytool](https://docs.flutter.dev/deployment/android) ein Schlüssel erzeugen.

```sh
keytool -genkeypair -keystore "$HOME/paperdeck.jks" -storetype JKS -alias release \
  -keyalg RSA -keysize 3072 -validity 10000
cp -n android/key.properties.example android/key.properties
chmod 600 android/key.properties
```

In `android/key.properties` den absoluten `storeFile`-Pfad, `storePassword`, `keyAlias` und `keyPassword` eintragen. Relative Pfade beginnen in `app/android/`. Alternativ die vier `PAPERDECK_*`-Variablen aus der Tabelle setzen. Dann `flutter build apk --release` oder `flutter build appbundle --release` ausführen. Schlüssel und Passwörter getrennt sichern.

Für lokale Tests ohne Verteilungsschlüssel funktioniert `flutter build apk --debug`. Nur lokal erlaubt `PAPERDECK_ALLOW_DEBUG_SIGNING=true flutter build apk --release` einen Release-Build mit Debugschlüssel, wenn die Verteilungsdaten fehlen. Diese APK nicht verteilen.

### iOS signieren und TestFlight nutzen

1. Auf macOS `ios/Runner.xcworkspace` öffnen. Im Runner-Target das Apple-Team und die eindeutige Bundle-ID prüfen. Für eigene IDs auch App-ID, Profile, Exportoptionen und Push-Topic anpassen.
2. In Apple Developer die explizite App-ID mit Push Notifications registrieren. Für Geräteentwicklung ein Entwicklungsprofil verwenden. Für den Store ein Apple-Distribution-Zertifikat mit privatem Schlüssel als passwortgeschützte `.p12` exportieren und ein zugehöriges [App-Store-Profil](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/) erstellen. Nach Änderungen der Berechtigungen das Profil erneuern.
3. Für CI die vier iOS-Secrets setzen. Für lokale manuelle Exporte eine Kopie von `ios/ExportOptions-AppStore.plist` oder `ios/ExportOptions-AdHoc.plist` außerhalb des Repos anlegen. Team-ID und Profil-UUID einsetzen. Für Ad-hoc das Profil mit registrierten Testgeräten verwenden. In Xcode Release auf dasselbe Profil und `aps-environment` auf `production` setzen. Mit `flutter build ipa --release --export-options-plist=/absoluter/Pfad/ExportOptions.plist` exportieren.
4. Für TestFlight eine App in App Store Connect mit derselben Bundle-ID anlegen. Einen API-Schlüssel mit Uploadrecht erstellen und die drei Connect-Secrets setzen. CI lädt die signierte Store-IPA hoch. Nach der Verarbeitung Build der Testgruppe zuweisen. Jeder neue Upload benötigt eine höhere Buildnummer. Der Connect-Schlüssel und der APNs-Schlüssel haben verschiedene Aufgaben.

### GitHub Secrets

Unter **Settings → Secrets and variables → Actions** als Repository-Secrets hinterlegen. Binärdateien ohne Zeilenumbrüche Base64-kodieren. Base64 schützt keine Geheimnisse. Den kodierten Inhalt direkt an den Secret-Speicher übergeben, z. B. mit `base64 < "$HOME/paperdeck.jks" | tr -d '\n' | gh secret set ANDROID_KEYSTORE_BASE64`. Die vier Android-Secrets sind im Projekt bereits eingerichtet.

| Secret | Verwendung |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | CI dekodiert die Datei und setzt `PAPERDECK_KEYSTORE_FILE` |
| `ANDROID_KEYSTORE_PASSWORD` | `PAPERDECK_KEYSTORE_PASSWORD` |
| `ANDROID_KEY_ALIAS` | `PAPERDECK_KEY_ALIAS` |
| `ANDROID_KEY_PASSWORD` | `PAPERDECK_KEY_PASSWORD` |
| `IOS_CERTIFICATE_P12_BASE64` | Zertifikat mit privatem Schlüssel |
| `IOS_CERTIFICATE_PASSWORD` | Exportpasswort der P12-Datei |
| `IOS_PROVISIONING_PROFILE_BASE64` | App-Store-Profil (`.mobileprovision`) |
| `IOS_TEAM_ID` | Apple Developer Team |
| `APP_STORE_CONNECT_API_KEY_ID` | Schlüssel-ID für TestFlight |
| `APP_STORE_CONNECT_ISSUER_ID` | Aussteller-ID des Teams |
| `APP_STORE_CONNECT_API_KEY_BASE64` | App-Store-Connect-Schlüssel (`.p8`) |
| `FIREBASE_API_KEY`, `FIREBASE_APP_ID` | Optionale Android-Clientwerte |
| `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` | Projekt und Messaging-Sender der Android-App |

Die Firebase-Werte werden als `--dart-define` ins Android-Paket eingebaut und sind daraus auslesbar. Für das Hochladen nach GHCR und die GitHub-Veröffentlichung verwendet CI den automatisch bereitgestellten `GITHUB_TOKEN`. [Ablauf und Berechtigungen](docs/dev/ci.md)

## Updates

- **App** — Dieselbe Bezugsquelle, APK-Variante und Signatur beibehalten. Die neue APK über die bisherige installieren oder TestFlight aktualisieren.
- **Server** — Zuerst Datenbank und Schlüssel sichern und die Versionshinweise lesen. Für reproduzierbare Updates in `.env` etwa `PAPERDECK_IMAGE_TAG=1.2.3` durch die gewünschte veröffentlichte Version ersetzen. Dann `docker compose pull`, `docker compose up -d` und den Test auf `/readyz` wiederholen. `latest` folgt stabilen Releases.

## Fehlersuche

| Symptom | Prüfung |
| --- | --- |
| Anmeldung liefert HTML oder 401/403 | Basisadresse und API-Token kontrollieren. Der Proxy muss API-Anfragen ohne interaktive Anmeldung zulassen und den Authorization-Header weiterreichen. |
| Zertifikatswarnung | Hostname, Uhrzeit, Zertifikatskette und Ablaufdatum prüfen. Bei mTLS auch Schlüssel und Importpasswort kontrollieren. |
| Server nicht erreichbar | DNS und VPN vom Mobilgerät aus testen. `localhost` bezeichnet das Gerät selbst. Bei Push zusätzlich den Rückweg von Paperless zur öffentlichen Webhook-Adresse prüfen. |
| Keine Meldung | Testnachricht, Benachrichtigungsrecht, Gerätezuordnung, Ruhezeiten und Verlauf prüfen. Bei FCM das Projekt, bei APNs Topic und Umgebung abgleichen. |
| Image kann nicht geladen werden | Paketname `paperdeck-push`, veröffentlichten Tag und GHCR-Leserechte prüfen. |
| Installation blockiert | Architektur, Signaturschlüssel und Buildnummer prüfen. Vor einer Deinstallation lokale Daten sichern. |

## Sicherheit und Datenschutz

HTTPS verwenden. Token, zusätzliche Headerwerte und Client-Zertifikate liegen im plattformgestützten sicheren Speicher. Der lokale SQLite-Cache kann Dokumentmetadaten enthalten und besitzt keine eigene Datenbankverschlüsselung. Gerät und Sicherungen entsprechend schützen.

Mit Push erhält der selbst betriebene Server Zugriff auf die freigegebenen Paperless-Daten. Der gewählte Zustelldienst verarbeitet Benachrichtigungen. Für vertrauliche Dokumente die verborgene oder minimale Detailstufe wählen und Vorschauen auf dem Sperrbildschirm begrenzen. Der optionale GitHub-Updatecheck ist im Compose-Beispiel deaktiviert. Bei Geräteverlust beide Token widerrufen und die Geräteregistrierung entfernen.

[Sicherheitsprobleme melden](SECURITY.md) · [Mitwirken](CONTRIBUTING.md) · [Technische Entscheidungen](docs/dev/decisions.md) · [GPL-3.0-only](LICENSE)
