# Paperdeck – Pre-Release-Audit (nach 0.1.18)

Stand: 29.12.2026 · Branch `audit/pre-release` (Basis `origin/main` 3055673) · maschinenlesbar: `RELEASE_AUDIT.csv`

## 1. Zusammenfassung

Paperdeck ist in gutem Zustand. Die sicherheitskritischen Pfade sind sauber gebaut und waren es schon vor dem Audit:
TLS-Pinning, Secrets im Keystore, Share-Intake, App-Sperre, Updater, Relay-Authentifizierung, CSRF und Rate-Limits
im Push-Server.

Gefunden und behoben wurde **ein P1**: Android hat die App-Daten in Google-Backups und Geräteübertragungen
aufgenommen, darunter Offline-PDFs, Cache und Upload-Warteschlange. Ursache war ein Plugin, das eigene Backup-Regeln in
die App mergt. Dazu kommen kleinere Punkte: Barrierefreiheit, CI-Gates, Migrationstests und Abhängigkeiten.

Offen bleiben **ein P2**, das nur iOS betrifft und vor einem iOS-Release behoben werden muss, und mehrere P3.

**Bekannte CVEs:** keine. OSV und pip-audit wurden über alle Lockfiles gefahren, Trivy über die veröffentlichten Images.

| Schweregrad | gefunden | behoben | offen / akzeptiert / Entscheidung |
| --- | --- | --- | --- |
| P0 – Critical | 0 | 0 | 0 |
| P1 – High | 1 | 1 | 0 |
| P2 – Medium | 1 | 0 | 1 (iOS, offen) |
| P3 – Low | 13 | 6 | 7 (4 offen, 3 akzeptiert; zusätzlich 1 Entscheidung) |
| Falsch-positiv / verworfen | 5 Sammelzeilen | – | – |

Die P3-Zeile im Detail: Behoben sind PDA-02 bis PDA-07. Offen sind PDA-12, 13 und 15, akzeptiert sind PDA-10, 11 und
14. Auf deine Entscheidung wartet PDA-09 (`CLAUDE.md`). Die volle Liste steht in `RELEASE_AUDIT.csv`.

## 2. Behobene Probleme

| ID | Sev. | Problem | Commit |
| --- | --- | --- | --- |
| PDA-01 | P1 | Android Auto Backup und Geräteübertragung enthielten Offline-PDFs, den SQLite-Cache und den verschlüsselten Secret-Store (CWE-530) | `6fb7e48` |
| PDA-02 | P3 | 7 Icon-Buttons ohne zugänglichen Namen (WCAG 2.2 SC 4.1.2) | `7b655d3` |
| PDA-03 | P3 | Push-Server nicht ruff-formatiert, CI prüfte die Formatierung nicht | `36798a4`, `48cf9f9` |
| PDA-04 | P3 | Das öffentlich erreichbare Relay-Image hatte keinen Trivy-Gate und enthielt pip | `48cf9f9` |
| PDA-05 | P3 | Kein Test für Upgrades der lokalen DB von Schema v1/v2 | `267aae0` |
| PDA-06 | P3 | Doppelt deklarierte Berechtigungen im Manifest | `6fb7e48` |
| PDA-07 | P3 | archive, dio und image veraltet (ohne Advisory) | `5ea6156` |

Behobene Sicherheitslücken: PDA-01 (Datenabfluss über Backup), PDA-04 (Supply-Chain-Gate).

### Details zu PDA-01

- `cunning_document_scanner` setzt `dataExtractionRules`/`fullBackupContent` auf `<application>`. Diese Regeln schließen
  nur `external/Pictures/` aus.
- Die App selbst setzte kein `allowBackup`. Damit galt der Default `true`, und `files/offline/<konto>/`, `databases/`
  und `shared_prefs/` waren sicherungsfähig.
- Der Fix setzt `allowBackup=false` und `fullBackupContent=false` und ergänzt `data_extraction_rules.xml`. Die Datei
  schließt alle Domains für `cloud-backup` und `device-transfer` aus, denn Android 12+ ignoriert `allowBackup` bei der
  Geräteübertragung. Die Plugin-Attribute werden per `tools:replace` überschrieben.
- Auswirkung für Nutzer: Nach einem Handywechsel ist eine Neuanmeldung nötig. Die war bisher ohnehin fällig, weil die
  Secrets an einen gerätegebundenen Keystore-Schlüssel hängen.

## 3. Geänderte Dateien und Begründung

| Datei | Grund |
| --- | --- |
| `app/android/app/src/main/AndroidManifest.xml` | Backup aus, Plugin-Regeln ersetzt, Duplikate entfernt (PDA-01/06) |
| `app/android/app/src/main/res/xml/data_extraction_rules.xml` (neu) | Ausschluss aller Domains für Cloud-Backup und Transfer |
| `.github/tests/test_android_manifest.py` (neu) | Statischer Test des Manifests (läuft im CI-Job `release-tools`) |
| `.github/workflows/app-ci.yml` | Prüft `allowBackup`/`dataExtractionRules` im gemergten Manifest beider APKs |
| `.github/workflows/push-server-ci.yml`, `hosted-push.yml` | `ruff format --check`; Trivy-Image-Scan fürs Relay |
| `hosted-push/Dockerfile` | pip aus Builder-venv und Runtime entfernt (wie beim Push-Server) |
| `push-server/app/config.py`, `ui.py`, `tests/test_workflow.py` | Nur `ruff format` |
| `app/lib/features/onboarding/login_screen.dart`, `settings/trash_screen.dart`, `documents/quick_edit_sheet.dart` | Tooltips für Icon-Buttons |
| `app/lib/l10n/parts/{core,settings}.{en,de}.json`, `app_{en,de}.arb` | Neue Texte EN/DE |
| `app/pubspec.lock` | archive 4.8.3, dio 5.12.0, image 4.15.1 |
| `CHANGELOG.md`, `CHANGELOG.de.md` | `[Unreleased]`-Einträge |
| `scripts/audit_csv.py`, `scripts/test_audit_csv.py` (neu) | CSV-Export dieses Berichts mit Formula-Injection-Schutz |

## 4. Neue Tests

- `app/test/onboarding/login_a11y_test.dart`: prüft die Tooltip-Logik von Anzeigen/Verbergen und
  `labeledTapTargetGuideline`. Vor dem Fix rot, danach grün.
- `app/test/core/cache_db_migration_test.dart`: Upgrade v1→v3 und v2→v3 mit Datenerhalt. Gegenprobe per Mutation: Wird
  der Schritt v1→v2 entfernt, schlägt der Test fehl.
- `.github/tests/test_android_manifest.py`: 4 Tests für Backup-Regeln und doppelte Berechtigungen. Vor dem Fix rot,
  danach grün.
- `scripts/test_audit_csv.py`: 3 Tests für die Neutralisierung von `= + - @ Tab CR LF` (auch in Vollbreite und mit
  führenden Leerzeichen) und für den Roundtrip.

## 5. Testergebnisse (lokal ausgeführt)

| Prüfung | vorher (3055673) | nachher (`audit/pre-release`) |
| --- | --- | --- |
| `flutter analyze` | No issues found | No issues found |
| `flutter test` | 465 bestanden, 28 übersprungen | **469 bestanden, 28 übersprungen** |
| `flutter test test/live` (read-only, echter Paperless-ngx 3.6.2) | – | 11 bestanden |
| Push-Server `pytest` | 149 bestanden | 149 bestanden |
| Push-Server `ruff check` / `format --check` | ok / **3 Dateien unformatiert** | ok / ok |
| Hosted-Push `pytest` | 60 bestanden | 60 bestanden |
| Hosted-Push `ruff check` / `format --check` | ok / ok | ok / ok |
| `.github/tests` (unittest) | 4 bestanden | 8 bestanden |
| actionlint (alle Workflows) | – | sauber |
| pip-audit (beide Server) | keine Schwachstellen | keine Schwachstellen |
| osv-scanner (pubspec.lock, uv.lock, requirements.txt) | 0 | 0 |
| trivy fs (vuln, misconfig, secret) | 0 Schwachstellen | 0 Schwachstellen |
| trivy image `paperdeck-hosted-push:latest`, `paperdeck-push:latest` | 0 behebbare HIGH/CRITICAL | – |
| gitleaks (Historie + Verzeichnis) | 6 Treffer, alle Test-Fixtures | unverändert |
| semgrep / bandit | nur Falsch-Positive (PDA-16…19) | keine neuen Treffer |

**Noch nicht gelaufen:** die GitHub-CI auf diesem Branch, also Android-APK-Builds mit gemergtem Manifest und der neue
Trivy-Gate mit Image-Build. Es gibt noch keinen PR. Ein Push aus dieser Sitzung heraus war nicht möglich, weil sie von
einer Hintergrundmeldung gestartet wurde.

## 6. Performance

Diesmal gab es keine messbaren Optimierungen. Im Code-Review sind mir keine Engpässe aufgefallen:

- Listen holen nur die nötigen Felder (`fields=…`).
- ZIP-Export und Bildverarbeitung laufen in Isolates.
- Der Push-Server begrenzt seine Zustellung per Claim-Batches.

Profiling auf dem Gerät (Startzeit, RAM, Jank) und Lasttests der Server habe ich **nicht** durchgeführt. Ohne
Messung behaupte ich deshalb auch keine Verbesserung.

## 7. Offene Risiken und Einschränkungen

- **PDA-08 (P2, iOS):** Offline-PDFs unter `Application Support` landen im iCloud- bzw. Finder-Backup. Behebbar mit
  `isExcludedFromBackup` per Method Channel. Das muss vor einem iOS-Release passieren, für Android ist es irrelevant.
- **PDA-10 (P3):** Selbst konfigurierte Zusatz-Header werden bei Cross-Origin-Redirects mitgeschickt. Den
  `Authorization`-Header entfernt `dart:io` dabei selbst; das ist im SDK-Quelltext nachgeprüft.
- **PDA-11 (P3):** Der Push-Server lässt angemeldete Nutzer POSTs an beliebige URLs auslösen (blindes SSRF). Für
  LAN-Distributoren ist das gewollt.
- **PDA-12 (P3):** Geteilte Dateien werden ohne Größenlimit in den Cache kopiert.
- **PDA-13 (P3):** Der Kontrast der Tag-Chips hängt von den Farben auf dem Server ab.
- **PDA-14 (P3, akzeptiert):** `HP_INTEGRITY_MODE=off` ist möglich. Auf dem VPS ist read-only geprüft, dass `play`
  gesetzt ist.
- **PDA-15 (P3):** Die Dependabot-Branches für AGP, Gradle und Kotlin sind veraltet und müssen neu erzeugt werden.
- `pdfrx` 3.8.2 → 3.9.1 habe ich bewusst nicht aktualisiert; das braucht einen Gerätetest.
- Die offenen Draft-PRs #30–#33 und ihre Branches waren nicht Teil dieses Audits. Geprüft wurde `main`.

## 8. Nicht überprüfte Bereiche

- Android- und iOS-Builds sowie Gradle-Lint lokal. Das ist hier nicht vorgesehen, den Build übernimmt die CI.
- Gerätetests: Backup und Restore, TalkBack/VoiceOver, Scanner, Push-Zustellung (FCM/UnifiedPush/APNs), App-Sperre,
  Updater-Installation, Bildschirmgrößen und Dark Mode auf echter Hardware.
- Gerendertes Layout: Ein UI-Worker hat Overflow-Tests über drei Größen, Textskalierung 2.0 und Hell/Dunkel geschrieben.
  Die habe ich nicht übernommen (siehe unten). Barrierefreiheits-Matcher laufen nur für den Login.
- iOS insgesamt (ATS, Entitlements, Keychain nur per Code-Review).
- Play Integrity und FCM live, Lasttests des Relays, Website und `review-demo`.
- Aktive Angriffstests gegen laufende Instanzen. Es gab nur Code-Review und Unit- bzw. TestClient-Tests, nichts gegen
  Produktion. Auf dem VPS lief nur ein read-only `grep` nach dem Integrity-Modus.

## 9. Vorgehen und Qualitätssicherung

Sechs parallele Audit-Worker haben je einen Bereich geprüft. Ihre Ergebnisse habe ich einzeln gegen Code und SDK
nachgeprüft:

- **Verworfen**, siehe PDA-20:
  - ein angeblicher Token-Leak bei Redirects; der „Fix“ dazu hätte jeden Server mit Port ausgesperrt,
  - angeblich liegen gebliebene Offline-Dateien beim Abmelden,
  - eine angebliche Umgehung der App-Sperre über Widgets,
  - ein HTTPS-Zwang fürs Push-Pairing, der LAN-Server ausgesperrt hätte,
  - ein Tooltip-Fix mit vertauschter Logik,
  - Fuzz-Tests ohne echte Aussage.
- **Übernommen** wurde nur die ruff-Formatierung.

Alle übrigen Fixes und Tests oben sind selbst geschrieben und folgen dem Ablauf RED → Fix → GREEN.

Selbst gelesen und geprüft:

- **App:** `http_factory.dart`, `paperless_client.dart` (Authentifizierung), `session.dart`, `account_store.dart`,
  `router.dart`, `app_lock.dart`, `widget_launch.dart`/`widget_actions.dart`, `MainActivity.kt` (Share-Intake,
  FLAG_SECURE, Integrity), Manifeste aller Flavors, `update_installer.dart`, `receipt_download.dart`,
  `offline_storage.dart`, `account_card.dart` (Logout), `cache_db.dart`.
- **Push-Server:** `security.py`, `main.py` (CSP und Header), `ratelimit.py`, `deps.py`, Ownership-Checks in `api.py`,
  Cookie-Flags und Import-Limit in `ui.py`.
- **Hosted-Push:** `hooks.py`, `integrity.py`, `config.py`, die Body-Limits in Middleware und Caddy, `Dockerfile`.

## 10. Empfohlene nächste Schritte

1. Branch pushen, Draft-PR öffnen und die CI abwarten: Merged-Manifest-Check, Trivy-Gate und den neuen
   `release-tools`-Test.
2. Mit dem `paperdeck-dev`-Artefakt auf dem Gerät prüfen: Unter Einstellungen › Apps › Paperdeck › „Sicherung“ darf
   nichts aktiv sein, App-Update ohne Datenverlust, TalkBack auf dem Login.
3. `CLAUDE.md` freigeben (PDA-09). Vorschlag:
   - **Layout:** `app/` ist die Flutter-App (Android und iOS). `lib/app`, `lib/core/*`, `lib/features/*`, Texte in
     `lib/l10n/parts/*.{en,de}.json`; `android/` hat die Flavors `github` und `play`, `ios/`.
   - **Commands:** `cd app && dart run tool/merge_arb.dart && flutter gen-l10n && flutter analyze && flutter test`;
     Server: `uv run --extra dev pytest -q && uv run --extra dev ruff check . && uv run --extra dev ruff format --check .`;
     `python3 -m unittest discover -s .github/tests`.
4. Vor einem iOS-Release PDA-08 beheben. Optional danach PDA-12, PDA-13, PDA-10 und das pdfrx-Update mit Gerätetest.
5. Dependabot-PRs neu erzeugen lassen (`@dependabot recreate`) und einzeln mit grüner CI mergen.

## 11. Changelog für den nächsten Release

Steht unter `[Unreleased]` in `CHANGELOG.md` und `CHANGELOG.de.md`:

- **Security:** Android nimmt Paperdecks Daten nicht mehr in Google-Backups oder die Geräteübertragung auf.
- **Fixed:** Screenreader nennen die Schalter zum Anzeigen von Passwort und Token, das Entfernen von Headern, die
  Seitenknöpfe im Papierkorb und das Leeren der Suche in der Schnellbearbeitung.
- **Changed:** archive, dio und image sind aktualisiert; Formatierungs- und Image-Scan-Gates für beide Server.

## 12. Empfehlung

**Aktuell NO-GO, mit einer einzigen formalen Bedingung.** Es gibt keine bekannten P0- oder P1-Blocker mehr, und alle
lokalen Gates sind grün. Die CI auf diesem Branch ist aber noch nicht gelaufen. Sie prüft das gemergte Android-Manifest
und das geänderte Relay-`Dockerfile`, beides kann lokal nicht gebaut werden.

- **Android-Release 0.1.19:** GO, sobald die CI auf dem Audit-PR komplett grün ist. Empfohlen ist zusätzlich der kurze
  Gerätetest aus Schritt 2.
- **iOS:** NO-GO bis PDA-08 behoben ist. iOS wird derzeit aber nicht ausgeliefert.
- **Server** (push-server, hosted-push): Es gibt keine Code-Änderungen am Laufzeitverhalten, ein Deploy ist nicht nötig.
  Das Relay-Image ändert sich erst mit dem nächsten Build auf `main`, und zwar nur durch das Entfernen von pip.
