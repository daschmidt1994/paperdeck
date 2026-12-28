# Google Play Console – Antworten für die Pflichtformulare (Paperdeck, Play-Flavor)

Stand 26.12.2026. Grundlage: `app/android/app/src/main/AndroidManifest.xml` (Berechtigungen CAMERA, INTERNET,
POST_NOTIFICATIONS, USE_BIOMETRIC; im Play-Flavor **kein** REQUEST_INSTALL_PACKAGES), `docs/dev/hosted-push-api.md`,
Datenschutz `https://push.paperdeck.de/privacy`.

## App-Zugriff (App access)
„Alle oder einige Funktionen sind eingeschränkt“ → Anleitung für die Prüfung:
- Eigene Demo-Instanz mit erfundenen Daten: `https://demo.paperdeck.de`, Benutzer `review`, Passwort aus
  `PAPERDECK_DEMO_REVIEW_PASSWORD` (nicht im Repo; Aufbau: `hosted-push/deploy/review-demo/`). Die öffentliche
  Paperless-Demo steht hinter einer Cloudflare-Botprüfung und funktioniert mit der App nicht.
- Text: „Paperdeck is a client for the self-hosted document server Paperless-ngx. On the first screen enter the
  server address https://demo.paperdeck.de and sign in with the username and password above. The demo server
  contains fictitious sample documents only.“

## Werbung
Nein.

## Inhaltseinstufung (IARC)
Kategorie „Dienstprogramm, Produktivität, Kommunikation oder Sonstiges“. Alle Fragen zu Gewalt, Sexualität, Sprache,
Drogen, Glücksspiel: Nein. Nutzerinteraktion/Teilen von Inhalten mit anderen Nutzern: Nein (Freigabelinks erzeugt der
eigene Paperless-Server des Nutzers). Standortweitergabe: Nein. → erwartet: PEGI 3 / USK 0.

## Zielgruppe
18 Jahre und älter. Nicht für Kinder bestimmt.

## Nachrichten-Apps / Gesundheit / Finanzen / Behörden
Keine dieser Kategorien. Finanzfunktionen: keine.

## Datensicherheit (Data safety)
- Werden Nutzerdaten erhoben oder geteilt? **Ja** (nur wenn „Paperdeck Push“ eingeschaltet wird).
- Werden alle Daten bei der Übertragung verschlüsselt? **Ja** (HTTPS).
- Können Nutzer das Löschen ihrer Daten beantragen? **Ja** – in der App (Paperdeck Push abmelden / Gerät entfernen) und
  per E-Mail an paperdeck@daschmidt.at.
- Daten, die an den eigenen Paperless-Server des Nutzers gehen, gelten nicht als vom Entwickler erhoben
  (Google: Daten, die nur an vom Nutzer gewählte Server gehen, sind keine „Erhebung“ durch den Entwickler).

Erhobene Datentypen:
| Datentyp | Erhoben | Geteilt | Optional | Zweck |
|---|---|---|---|---|
| Geräte- oder andere IDs (Installations-ID, FCM-Push-Token) | Ja | Nein | Ja (nur mit Paperdeck Push) | App-Funktionalität |
| App-Aktivität → Sonstige Aktionen (Dokumentnummern und Zeitpunkte für Benachrichtigungen/Erinnerungen) | Ja | Nein | Ja | App-Funktionalität |

Nicht erhoben: Name, E-Mail, Standort, Kontakte, Fotos/Dateien (Scans gehen nur an den eigenen Server), Finanzdaten,
Gesundheit, Absturzberichte, Diagnosedaten, Analysedaten, Werbe-ID.
„Geteilt“: Nein – Google (FCM, Play Integrity) und netcup handeln als Dienstleister/Auftragsverarbeiter.

Datenschutzerklärung-URL: `https://push.paperdeck.de/privacy` (deckt App + Push ab); Website: `https://paperdeck.de`.

## Kontakt im Store
E-Mail `paperdeck@daschmidt.at`, Website `https://paperdeck.de`.

## Kategorie
Produktivität. Tags: Dokumente, Produktivität.
