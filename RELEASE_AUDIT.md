# Paperdeck – Pre-Release-Audit (nach 0.1.19)

Stand: 30.12.2026 · Branch `audit/pre-release-2` (Basis `origin/main` 5a878e7 = v0.1.19) · Draft-PR #35 ·
maschinenlesbar: `RELEASE_AUDIT.csv`

## 1. Zusammenfassung

Paperdeck ist in gutem Zustand. Die sicherheitskritischen Pfade (TLS-Pinning, Secrets im Keystore, App-Sperre,
Share-Intake, Relay-Authentifizierung, CSRF und Rate-Limits der Server, Play-Integrity-Prüfung) sind sauber gebaut und
haben auch dieser Durchsicht standgehalten. Es gibt **keine bekannten CVEs** in den Abhängigkeiten und **keine P0-
oder P1-Befunde**.

Diese Runde schließt die drei offenen Punkte der letzten Prüfung (iOS-Backup-Ausschluss, Größenlimit beim Teilen in
den Cache, Kontrast von Tag-Farben) und bringt drei kleinere neue Befunde mit: eine Absturzstelle im Router, fehlende
Barrierefreiheits-Matcher auf weiteren Screens und eine Cooldown-Lücke in der Dependabot-Konfiguration. Neu und
offen ist aufgefallen, dass der **iOS-Build in der CI schon vor diesem Audit nicht durchläuft** (CocoaPods gegen
Swift Package Manager). Das blockiert kein Android-Release, verhindert aber jeden iOS-Release.

| Schweregrad | gefunden | behoben | offen / Entscheidung / akzeptiert / Falsch-Positiv |
| --- | --- | --- | --- |
| P0 – Critical | 0 | 0 | 0 |
| P1 – High | 0 | 0 | 0 |
| P2 – Medium | 1 | 1 | 0 |
| P3 – Low | 16 Zeilen | 5 | 2 offen, 1 Entscheidung, 3 akzeptiert, 5 Falsch-Positiv-Sammelzeilen |

Die 16 P3-Zeilen im Detail: behoben sind PDA-12, 13, 21, 22 und 23. Offen sind PDA-15 (Dependabot-Branches) und
PDA-25 (iOS-Build). Auf deine Entscheidung wartet PDA-09 (`CLAUDE.md`). Akzeptiert sind PDA-10, 11 und 14. Die volle
Liste mit Beschreibung, Datei, Commit und Restrisiko steht in `RELEASE_AUDIT.csv`.

Die bereits in der letzten Runde behobenen Punkte PDA-01 bis PDA-07 wurden nur gegengeprüft (Manifest weiterhin
`allowBackup="false"`, die damaligen Tests existieren und laufen); sie sind nicht erneut vollständig geprüft worden.

## 2. Behobene Probleme

| ID | Sev. | Problem | Commit |
| --- | --- | --- | --- |
| PDA-08 | P2 | iOS schloss `Application Support/offline` und `uploads` nicht aus dem iCloud-/Finder-Backup aus (CWE-530) | `9c1949c` |
| PDA-12 | P3 | Geteilte Dateien wurden ohne Größenlimit in den Cache kopiert; Teilkopien blieben bei Fehlern liegen (CWE-770) | `22fc5aa` |
| PDA-13 | P3 | Tag- und Label-Farben vom Server konnten unlesbar sein (z. B. weiß auf gelb, 1,07:1; WCAG 2.2 SC 1.4.3) | `8bb3b46` |
| PDA-21 | P3 | `/documents/:id` warf bei nicht-numerischer Kennung eine FormatException im Route-Builder (CWE-20) | `ae0ac44` |
| PDA-22 | P3 | Barrierefreiheits-Matcher liefen nur auf dem Login-Screen | `e22336c` |
| PDA-23 | P3 | Dependabot schlug neue Abhängigkeitsversionen ohne Cooldown vor (CWE-1357) | `0742852` |

### Details zu PDA-08 (iOS-Backup)

- Offline-Kopien liegen unter `Library/Application Support/offline`, wartende Uploads unter
  `Library/Application Support/uploads`. iOS sichert `Application Support` in iCloud und kopiert es auf ein neues
  Gerät; nichts setzte `NSURLIsExcludedFromBackupKey`. Android hatte das schon (PDA-01 der letzten Runde).
- Der Fix setzt in `AppDelegate.didFinishLaunchingWithOptions` für beide Ordner `isExcludedFromBackup = true`
  (Ordner werden angelegt, falls sie fehlen). Ein statischer Test hält die Ordnernamen mit dem Dart-Speicherlayout
  synchron.
- **Nicht kompiliert:** der iOS-Build der CI scheitert vorher an PDA-25 (CocoaPods-Manifest). Der Swift-Code ist
  daher nur gelesen, nicht gebaut. Vor einem iOS-Release: Build reparieren, in Xcode/Finder prüfen, dass die Ordner
  nicht gesichert werden.

### Details zu PDA-12 (Share-Größenlimit)

- `MainActivity.copyShared` kopierte jede geteilte `content://`-URI mit einem unbegrenzten `copyTo` in
  `cacheDir/shared/<batch>/`; ein riesiger Share aus einer anderen App konnte den Cache füllen, bevor der Upload
  beginnt. Bei einem Abbruch mitten im Kopieren blieb die Teilkopie liegen.
- Der Fix kopiert über einen zählenden Stream mit 200 MiB pro Datei und 500 MiB pro Batch. Überschreitet eine Datei
  das Limit, wird ihre Teilkopie gelöscht und der Rest des Batches weiterverarbeitet.
- Die Kotlin-Änderung wird vom `android`-Job der CI kompiliert (beide Debug-APKs gebaut, PR-Run grün). Kein
  Gerätetest; eine übersprungene Datei wird dem Nutzer nicht gemeldet.

### Details zu PDA-13 (Kontrast)

- Drei Stellen nutzten die Server-Farben unverändert: `TagChip`, der Tag-Schalter in der Schnellbearbeitung und der
  Avatar in der Label-Liste. Zusätzlich war die Schwarz/Weiß-Ersatzwahl `estimateBrightnessForColor` von Flutters
  Schwelle 0,15 abhängig, nicht vom AA-Wert 4,5:1.
- Der Fix zieht eine Hilfsfunktion `readableOn(background, preferred)` in `app_theme.dart`: der Serverwert bleibt,
  wenn das Paar 4,5:1 erreicht, sonst gewinnt Schwarz oder Weiß. Das Design bleibt sonst unverändert.

## 3. Geänderte Dateien und Begründung

| Datei | Grund |
| --- | --- |
| `app/lib/app/router.dart` | Kennung der Dokumentroute im Redirect prüfen (PDA-21) |
| `app/lib/core/theme/app_theme.dart` | `parseHexColorOrNull`, `contrastRatio`, `readableOn` (PDA-13) |
| `app/lib/core/widgets/common.dart` | `TagChip` nutzt `readableOn` (PDA-13) |
| `app/lib/features/documents/quick_edit_sheet.dart` | Tag-Schalter nutzt `readableOn` (PDA-13) |
| `app/lib/features/labels/labels_screen.dart` | Label-Avatar nutzt `readableOn` (PDA-13) |
| `app/ios/Runner/AppDelegate.swift` | `offline/` und `uploads/` vom Backup ausnehmen (PDA-08) |
| `app/android/app/src/main/kotlin/at/daschmidt/paperdeck/MainActivity.kt` | Größenlimit und Aufräumen beim Share-Kopieren (PDA-12) |
| `.github/dependabot.yml` | `cooldown: {default-days: 7}` für alle fünf Ökosysteme (PDA-23) |
| `app/test/app/router_test.dart` (neu) | Regressionstest Dokumentroute (PDA-21) |
| `app/test/core/tag_contrast_test.dart` (neu) | Kontrast-Helfer und Tag-Chip-Widget-Test (PDA-13) |
| `app/test/features/labels/labels_a11y_test.dart` (neu) | Guideline-Matcher für den Labels-Screen (PDA-22) |
| `.github/tests/test_ios_backup.py` (neu) | Statischer Test iOS-Backup-Ausschluss (PDA-08) |
| `CHANGELOG.md`, `CHANGELOG.de.md` | Einträge unter `[Unreleased]` |
| `RELEASE_AUDIT.md`, `RELEASE_AUDIT.csv` | dieser Bericht und die maschinenlesbare Übersicht |

## 4. Neu erstellte Tests

- `app/test/app/router_test.dart`: 2 Tests. `/documents/abc` landet auf der Dokumentenliste (vorher `FormatException`,
  rot), eine gültige Kennung öffnet weiterhin die Detailansicht.
- `app/test/core/tag_contrast_test.dart`: 4 Tests. `contrastRatio` an den Enden 1 und 21, `readableOn` mit
  Serverwert und ohne, Widget-Test für weiß auf gelb (vorher 1,07:1, rot) und für einen lesbaren Serverwert, in Hell
  und Dunkel.
- `app/test/features/labels/labels_a11y_test.dart`: 1 Test mit `labeledTapTargetGuideline`,
  `androidTapTargetGuideline`, `iOSTapTargetGuideline` und `textContrastGuideline`.
- `.github/tests/test_ios_backup.py`: 3 Tests (Attribut gesetzt, Aufruf in `didFinishLaunchingWithOptions`,
  Ordnernamen stimmen mit `offline_storage.dart`/`cache_db.dart` überein).

Die vorherigen Tests wurden nicht abgeschwächt oder entfernt. Rot/Grün jeweils direkt geprüft (`git checkout` der
Fixdatei, Test rot, Fix wieder angewandt, Test grün), außer beim statischen iOS-Test (dort gibt es keinen Vorher-Zustand).

## 5. Testergebnisse

| Prüfung | vorher (5a878e7) | nachher (`audit/pre-release-2`) |
| --- | --- | --- |
| `flutter analyze` | No issues found | No issues found |
| `flutter test` | 469 bestanden, 28 übersprungen | **476 bestanden, 28 übersprungen** |
| `flutter test test/live` (nur lesend, echter Paperless 3.6.2) | – | 11 bestanden |
| Push-Server `pytest` | 149 bestanden | 149 bestanden |
| Hosted-Push `pytest` | 60 bestanden | 60 bestanden |
| `ruff check` / `format --check` (beide Server) | ok | ok |
| `.github/tests` | 8 bestanden | **11 bestanden** |
| `scripts/test_audit_csv.py` | 3 bestanden | 3 bestanden |
| actionlint (alle Workflows) | – | sauber |
| pip-audit (beide Server) | keine Schwachstellen | keine Schwachstellen |
| OSV (pubspec.lock 161 Pakete, uv.lock/requirements 30+39 und 51 Pakete) | 0 | 0 |
| trivy fs (vuln, misconfig, secret) | 0 / 0 / 0 | 0 / 0 / 0 |
| semgrep (p/default, p/python, p/secrets) | 41 Treffer | 36 Treffer (5× `dependabot-missing-cooldown` weg; Rest geprüft, nur Falsch-Positive PDA-16…19, 24) |
| bandit | nur Falsch-Positive | unverändert |
| gitleaks (Historie + Verzeichnis) | nur Test-Fixtures | unverändert |

**CI:**

- PR-Run `52653169447` auf `22fc5aa`: **success** – `release-tools`, `analyze-test` (476 Tests) und `android` (beide
  Debug-APKs gebaut, damit ist `MainActivity.kt` kompiliert).
- Manueller Lauf `52653185223` (`workflow_dispatch`, `ios=true`): `release-tools`, `analyze-test` und `android` grün,
  `ios` **rot** mit `The sandbox is not in sync with the Podfile.lock` (PDA-25, bestand unabhängig von dieser Runde).

- PR-Run `52654510998` auf `5309adb` (letzter Commit mit Bericht, CHANGELOG und Dependabot): **success** –
  `release-tools`, `analyze-test` und `android` grün.

- PR-Run `52653169447` auf `22fc5aa`: **success** – `release-tools`, `analyze-test` (476 Tests) und `android` (beide
  Debug-APKs gebaut, damit ist `MainActivity.kt` kompiliert).

**Performanz:** keine Codeänderung mit messbarem Effekt; siehe Abschnitt 6.

## 6. Performance

Keine messbare Optimierung, und ich behaupte auch keine. Die Durchsicht ergab keinen neuen Engpass:

- Listen laden weiterhin nur die nötigen Felder (`fields=…`), die Offline-Synchronisierung blättert mit fester
  Seitengröße und prüft die Gesamtzahl, bevor sie löscht.
- ZIP-Export und Bildverarbeitung laufen in Isolates; der Push-Server begrenzt Zustellung und FCM nebenläufig
  (`fcm_concurrency`).
- Zwei Punkte sind als Restrisiko notiert, nicht geändert: ein Upload liest die Datei vollständig in den Speicher
  (`UploadFile.read()` → `bytes`), und „In Downloads speichern" liest die Datei vor `FilePicker.saveFile` ebenfalls
  komplett ein. Für sehr große Dateien ist das speicherhungrig; eine Streaming-Lösung wäre eine eigene Änderung.

Profiling auf dem Gerät (Startzeit, RAM, Jank) und Lasttests der Server habe ich **nicht** durchgeführt.

## 7. Offene Risiken und bekannte Einschränkungen

- **PDA-25 (P3, iOS):** `flutter build ios --no-codesign` scheitert in der CI an „The sandbox is not in sync with the
  Podfile.lock". Flutter meldet, dass alle iOS-Plugins Swift Packages sind, das Projekt aber noch CocoaPods nutzt.
  Kein `Podfile.lock` im Repo. Vorschlag: `pod deintegrate` in `app/ios`, `Podfile` entfernen, nur SPM nutzen, auf
  macOS bauen. Bis dahin ist der Swift-Fix aus PDA-08 nicht kompiliert und jeder iOS-Release blockiert.
- **PDA-15:** die zwei Dependabot-Branches für AGP 9.5.3 und Gradle Wrapper 9.9.4 liegen ohne PR herum.
- **PDA-09:** `CLAUDE.md` beschreibt noch das Kotlin-`android/`-Projekt; Vorschlag in Abschnitt 9.
- **PDA-10 (akzeptiert):** eigene Zusatz-Header folgen Cross-Origin-Redirects; `Authorization`/`Cookie` entfernt
  `dart:io` selbst (im SDK geprüft).
- **PDA-11 (akzeptiert):** der Push-Server darf als angemeldeter Nutzer beliebige URLs abrufen (gewollt).
- **PDA-14 (akzeptiert):** `HP_INTEGRITY_MODE=off` ist möglich; auf dem VPS ist read-only `play` gesetzt.
- `pdfrx` 3.8.2 → 3.9.1 weiterhin zurückgestellt (Engine-Wechsel, braucht Gerätetest).
- Die offenen Draft-PRs #30–#33 waren nicht Teil dieses Audits; geprüft wurde `main`/v0.1.19.

## 8. Nicht überprüfte Bereiche

- Android- und iOS-Builds lokal (kein Gradle/Xcode hier). Der Android-Build lief über die CI; der iOS-Build
  scheitert vor dem Kompilieren (PDA-25).
- Gerätetests: Backup/Restore auf iOS, TalkBack/VoiceOver, Scanner, Push-Zustellung (FCM/UnifiedPush/APNs), App-Sperre,
  Updater-Installation, Bildschirmgrößen, Dark Mode, Teilen großer Dateien (PDA-12).
- Barrierefreiheit: nur Login und Labels-Screen laufen unter den Guideline-Matchern; kein Kontrast-Audit aller Screens.
- Aktive Angriffstests gegen laufende Instanzen: nur Code-Review und die bestehenden TestClient-/Unit-Tests; der
  `test/live`-Lauf war ausschließlich lesend gegen den echten Paperless-Server.
- Play Integrity und FCM live, Lasttests des Relays, Website, `review-demo`.

## 9. Empfohlene nächste Schritte

1. Draft-PR #35 reviewen, auf dem letzten Commit die CI abwarten, dann mergen (erst mit deiner Freigabe).
2. Die drei Android-Punkte kurz auf dem Gerät prüfen: großer Share wird übersprungen (PDA-12), Tag mit weißem Text auf
   gelb ist lesbar (PDA-13), ein ungültiger Dokument-Link landet in der Liste (PDA-21).
3. iOS-Build reparieren (PDA-25), dann `App CI` mit `ios=true` starten; erst danach gilt PDA-08 als verifiziert.
4. `CLAUDE.md` freigeben (PDA-09). Vorschlag:
   - **Layout:** `app/` ist die Flutter-App (Android und iOS). `lib/app`, `lib/core/*`, `lib/features/*`, Texte in
     `lib/l10n/parts/*.{en,de}.json`; `android/` hat die Flavors `github` und `play`, `ios/`.
   - **Commands:** `cd app && dart run tool/merge_arb.dart && flutter gen-l10n && flutter analyze && flutter test`;
     Server: `uv run --extra dev pytest -q && uv run --extra dev ruff check . && uv run --extra dev ruff format --check .`;
     `python3 -m unittest discover -s .github/tests`.
5. Dependabot-Branches neu erzeugen lassen (`@dependabot recreate`) und mit grüner CI einzeln mergen.
6. Optional: `pdfrx` auf 3.9.1 mit Gerätetest; Streaming beim Upload/Speichern großer Dateien.

## 10. Changelog für den nächsten Release

Steht unter `[Unreleased]` in `CHANGELOG.md` und `CHANGELOG.de.md`:

- **Security:** iOS nimmt Offline-Dokumente und wartende Uploads nicht in iCloud-/Finder-Backups auf.
- **Fixed:** Tag-Chips und Labels bleiben bei kontrastarmen Server-Farben lesbar; ein Dokument-Link mit ungültiger
  Kennung öffnet die Dokumentenliste; sehr große geteilte Dateien (über 200 MB) füllen den Cache nicht mehr.
- **Changed:** Dependabot wartet eine Woche vor neuen Abhängigkeitsversionen (Sicherheits-Updates nicht verzögert).

## 11. Empfehlung

**GO für Android und die Server, NO-GO für iOS.**

- Es gibt keine bekannten P0- oder P1-Blocker. Alle lokalen Gates sind grün, der PR-Run ist grün (inkl.
  Android-Build mit der Kotlin-Änderung), Scanner und Abhängigkeitsprüfungen melden nichts Neues.
- **Android-Release (nächste Version):** GO, sobald der letzte Commit auf dem PR grün ist. Zusätzlich empfohlen: der
  kurze Gerätetest aus Schritt 2.
- **iOS:** NO-GO. Der Build läuft nicht durch (PDA-25), und damit ist auch PDA-08 nicht kompiliert oder geprüft. iOS
  wird derzeit nicht ausgeliefert.
- **Server:** keine Änderung am Laufzeitverhalten, ein Deploy ist nicht nötig.

Veröffentlicht oder gemergt habe ich nichts; der Branch liegt als Draft-PR #35.
