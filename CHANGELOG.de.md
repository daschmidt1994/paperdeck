# Änderungsprotokoll

Dieses Projekt orientiert sich an [Keep a Changelog](https://keepachangelog.com/de/1.1.0/)
und [Semantic Versioning](https://semver.org/lang/de/). Die Daten geben die Veröffentlichung an.

## [Unreleased]

### Hinzugefügt

- Paperdeck in der Android-Dateiauswahl: Öffne in einer beliebigen App das Seitenmenü der Dateiauswahl und wähle
  Paperdeck. Dort durchsuchst du zuletzt hinzugefügte Dokumente, Posteingang, Offline-Kopien, Tags, Korrespondenten,
  Dokumenttypen und gespeicherte Ansichten und hängst ein Dokument direkt an. Abschalten kannst du das unter
  Einstellungen › Sicherheit. Solange die biometrische Sperre aktiv ist, bleibt Paperdeck dort ausgeblendet, weil die
  Dateiauswahl dich nicht zum Entsperren auffordern kann.
- Erst scannen, dann anhängen: Ein in Paperdeck gescanntes Dokument steht sofort in der Android-Dateiauswahl unter
  „Zuletzt verwendet“ und im Seitenmenü unter Paperdeck › Letzte Scans, 12 Stunden lang und auch bevor Paperless es
  verarbeitet hat. Andere Apps und Webformulare müssen nicht mehr im Hintergrund warten, während die Kamera läuft.

### Behoben

- Aus Paperdeck auswählen: Hat die andere App den Scan nicht bekommen (Android kann Chrome im Hintergrund beenden,
  während die Kamera läuft; Chrome meldet dann „Zu wenig Speicher für vorherige Operation“ und lädt die Seite neu),
  wähle einfach wieder Paperdeck: Die Scans der letzten 12 Stunden stehen oben und lassen sich mit einem Tipp
  übergeben, ohne neu zu scannen und auch bevor Paperless sie fertig verarbeitet hat. Außerdem gibt Paperdeck vor dem
  Scannen Bildspeicher frei.

## [0.1.20] - 2026-12-31

### Hinzugefügt

- Aus Paperdeck auswählen (Android): Wenn eine andere App oder ein Webformular eine Datei verlangt, wählst du in der
  Dateiauswahl Paperdeck und übergibst das Dokument direkt, ohne es vorher herunterzuladen. Oder du tippst dort auf
  „Scannen“: Der Scan wird zu Paperless hochgeladen und in einem Schritt an die andere App übergeben. Ohne Verbindung
  wartet er in der Upload-Warteschlange, bis du Paperdeck öffnest.

### Behoben

- Eine gezoomte Vorschau lässt sich wieder seitlich verschieben. Bisher wechselte das Wischen stattdessen den Tab;
  solange die Vorschau gezoomt ist, wechselst du die Tabs jetzt per Antippen.
- Mit zwei Fingern lässt sich die Vorschau wieder zoomen, zusätzlich zu den Lupen-Tasten. Bisher wechselte die
  Geste stattdessen den Tab.

## [0.1.19] - 2026-12-29

### Sicherheit

- Android nimmt die Daten von Paperdeck nicht mehr in Google-Backups oder in die Übertragung auf ein neues Gerät auf.
  Bisher konnten Offline-Dokumente, der lokale Cache und die Upload-Warteschlange in der Cloud-Sicherung landen. Nach
  einem Handywechsel meldest du dich neu an (das war für die gespeicherten Zugangsdaten ohnehin nötig).

### Behoben

- Screenreader sagen jetzt die Schalter zum Anzeigen von Passwort und Token, das Entfernen eigener Header, die
  Seitenknöpfe im Papierkorb und das Leeren der Suche in der Schnellbearbeitung an.

### Geändert

- Die Bibliotheken archive, dio und image sind aktualisiert. Push-Server und Paperdeck-Push-Relay werden bei jeder
  Änderung auf Formatierung und bekannte Schwachstellen im Image geprüft.

## [0.1.18] - 2026-12-28

### Hinzugefügt

- Offline-Ansichten: Unter Einstellungen › Synchronisierung & Speicher › Offline-Ansichten wählst du gespeicherte
  Ansichten, deren Dokumente auf dem Gerät bleiben. Die Synchronisierung lädt neue Treffer und löscht die Kopie
  wieder, sobald ein Dokument aus allen gewählten Ansichten herausfällt, etwa wenn ein Workflow den Tag eines
  abgelaufenen Tickets entfernt. Was du „offline verfügbar“ gemacht hast, bleibt immer. Für einen Tag legst du einfach
  eine Ansicht mit diesem Tag als Filter an.

## [0.1.17] - 2026-12-28

### Hinzugefügt

- „Offline verfügbar machen“ im Menü eines Dokuments speichert genau dieses Dokument auf dem Gerät, auch ohne
  automatische Downloads. Offline-Dokumente sind in der Liste markiert, und unter Einstellungen › Synchronisierung &
  Speicher › Offline-Dokumente siehst du sie mit ihrer Größe und kannst sie wieder entfernen. Die Synchronisierung hält sie aktuell.

## [0.1.16] - 2026-12-28

### Hinzugefügt

- In der GitHub-Version findest du unter Einstellungen › Hilfe & Info „Paperdeck unterstützen“; das öffnet die
  PayPal-Seite des Entwicklers. Play-Store- und iOS-Version haben wegen der Store-Regeln keinen Spendenlink.

### Geändert

- Das Image des Push-Servers läuft jetzt mit Python 3.15, der Android-Build nutzt Kotlin 2.4.21.

## [0.1.15] - 2026-12-26

### Hinzugefügt

- Du kannst die Sprache (Systemstandard, Deutsch, English) schon vor der Anmeldung wählen, ab Android 13 auch unter
  Android-Einstellungen › Apps › Paperdeck › Sprache. Beide Stellen bleiben gleich, und Home-Screen-Widgets und
  Benachrichtigungen folgen deiner Wahl.
- Paperdeck ist jetzt auch für Google Play vorbereitet. Diese Variante hat keinen eigenen Updater (der Store
  übernimmt die Updates); die APK aus den GitHub-Releases behält ihn.
- „Was ist neu“ zeigt die Versionshinweise einmal nach einem Update und bleibt unter Einstellungen › Hilfe & Info
  erreichbar.
- Die GitHub-Variante fragt einmal nach der Berechtigung für Benachrichtigungen, damit Update-Benachrichtigungen
  erscheinen können.
- **Paperdeck Push**: optionales zentrales Push-Relay (`hosted-push/`) für die Play-Store-Variante. Neue Dokumente und
  Erinnerungen kommen an, ohne dass du einen eigenen Push-Server betreibst; das Relay erfährt nur Dokumentnummern,
  die Titel werden von deinem eigenen Paperless geladen. Der selbst gehostete Push-Server wird weiterhin voll
  unterstützt und kann jetzt parallel dazu am selben Paperless laufen.
- Android-Benachrichtigungen werden pro Kategorie mit einer Zusammenfassung gebündelt („3 neue Dokumente“).
- Eine neue App-Version wird einmal per Benachrichtigung in einem eigenen Kanal „App-Updates“ angekündigt (geprüft
  beim Start und beim Zurückkehren in die App, nur bei aktivierter automatischer Update-Prüfung).

### Geändert

- Ist dein Gerät auf eine andere Sprache als Deutsch oder Englisch eingestellt, erscheint Paperdeck jetzt auf
  Englisch statt auf Deutsch.
- Tippst du auf eine Benachrichtigung, wird sie entfernt und das Ereignis als gelesen markiert; liest du es im
  Benachrichtigungsverlauf, verschwindet die Benachrichtigung ebenfalls.

### Behoben

- Push-Server: Ein neues Dokument im Posteingang erzeugt jetzt nur noch eine Benachrichtigung statt zwei.

## [0.1.14] - 2026-12-24

### Hinzugefügt

- Dokumente in frei gewählter Reihenfolge zusammenführen sowie öffentliche Links mit optionalem Ablaufdatum
  erstellen, teilen und widerrufen.
- Seiten von PDF-Dokumenten bearbeiten: drehen, löschen, umsortieren und teilen, dann das Dokument ersetzen oder neue
  speichern (ab Paperless-ngx 2.18).
- Ein oder mehrere Dokumente neu verarbeiten (Texterkennung und automatische Zuordnung erneut ausführen).

### Geändert

- Abhängigkeiten aktualisiert: pdfrx 3.8.2 (Fehlerbehebungen im PDF-Viewer), image 4.14, archive 4.8; im Push-Server
  FastAPI 0.168.4, Starlette 1.11.2, psycopg 3.3.11; Android Gradle Plugin 9.5.3, Gradle 9.9.4, desugar_jdk_libs
  2.1.5. Ein OSV-Audit aller festgeschriebenen pub-, PyPI-, Maven- und GitHub-Actions-Abhängigkeiten ergab keine
  bekannten Sicherheitslücken.
- Die ungenutzte Abhängigkeit `cupertino_icons` entfernt (kleinere App).

### Sicherheit

- GitHub Actions sind auf vollständige Commit-SHAs festgelegt, und der Download des Gradle-Wrappers wird anhand seiner
  SHA-256-Prüfsumme verifiziert.
- Dependabot fasst Minor-/Patch- und Sicherheitsupdates je Ökosystem zusammen.
- Image des Push-Servers: pip wurde aus dem Laufzeit-Image entfernt. Die darin mitgelieferten Kopien von urllib3,
  msgpack und setuptools hatten bekannte Sicherheitslücken mit Einstufung HIGH (der Server selbst nutzte bereits
  korrigierte Versionen). Die CI schlägt jetzt fehl, wenn das gebaute Image eine behebbare Sicherheitslücke der Stufe
  HIGH oder CRITICAL enthält.

## [0.1.13] - 2026-12-23

### Geändert

- Scanner: Die Modi „Farbe“ und „Dokument“ bereinigen die Papierstruktur jetzt zu reinem Weiß (wie spezielle
  Scanner-Apps), sodass Scans keinen blassen Grauschleier mehr zeigen; schwacher Bleistift und Stempelfarbe bleiben
  sichtbar.

## [0.1.12] - 2026-12-22

### Hinzugefügt

- Bezahlen per GiroCode: „Überweisen (GiroCode)“ im Dokumentmenü erzeugt einen EPC-QR-Code für eine
  SEPA-Überweisung, den Banking-Apps scannen, um die Überweisung vorauszufüllen. Empfänger, IBAN, BIC, Betrag und
  Zahlungsreferenz werden aus zugeordneten benutzerdefinierten Feldern übernommen oder im OCR-Text erkannt (IBANs per
  Modulo 97 geprüft, deine eigenen IBANs ignoriert) und lassen sich prüfen und ändern; alle Felder kannst du kopieren
  und den Code als Bild teilen. Feldzuordnung und eigene IBANs stellst du je Konto in den Einstellungen ein.
- Erinnerungen & Fristen: Verwalte die Erinnerungen des Push-Servers in der App (Einstellungen → Benachrichtigungen →
  „Erinnerungen & Fristen“): fällige bzw. überfällige Rechnungen, Vertragsende und Kündigungsfrist aus einem
  benutzerdefinierten Datumsfeld, zu lange im Posteingang liegende Dokumente sowie eigene einmalige oder
  wiederkehrende Erinnerungen, mit Priorität, Wiederholungsintervall und Dokumentfiltern.
- „Erinnern…“ im Dokumentmenü (morgen, in 3 Tagen, 1 Woche, 1 Monat oder an einem gewählten Datum); das Dokument
  zeigt einen Chip mit der nächsten anstehenden Erinnerung.
- Benachrichtigungszentrale: Erinnerungen haben eigene Symbole.

## [0.1.11] - 2026-12-21

### Hinzugefügt

- Teilen-Ziel: Paperdeck erscheint im Android-Menü „Teilen“ für PDFs, Bilder und die weiteren Dateitypen, die
  Paperless-ngx verarbeitet (Office/OpenDocument, CSV, RTF, E-Mail). Geteilte Dateien durchlaufen für das aktive
  Konto und nach der App-Sperre dasselbe Metadaten-Formular und dieselbe Upload-Warteschlange wie eine ausgewählte
  Datei; du kannst mehrere Dateien auf einmal teilen.

## [0.1.10] - 2026-12-21

### Behoben

- Der Update-Bildschirm (geöffnet über die Benachrichtigung „Update verfügbar“ oder das Banner) zeigte „Kein Update
  verfügbar“, weil er nur das Ergebnis der letzten automatischen Prüfung verwendete; jetzt fragt er bei jedem Öffnen
  bei GitHub nach.

### Geändert

- Benachrichtigungszentrale: Benachrichtigungen zu Dokumenten, die gelöscht oder in den Papierkorb verschoben wurden,
  sagen das jetzt, statt nur „Dokument #id“ anzuzeigen.
- Der Update-Bildschirm zeigt die installierte Version an, wenn kein Update verfügbar ist.

## [0.1.9] - 2026-12-21

### Geändert

- Schnellzugriff-Widget für eine einzelne Zeile neu gestaltet: links runde Schaltflächen für Scannen und Suchen,
  rechts die Anzahl der Dokumente im Posteingang (Antippen öffnet den Posteingang). Beschriftungen werden nicht mehr
  abgeschnitten.

## [0.1.8] - 2026-12-21

### Hinzugefügt

- Zweites Startbildschirm-Widget „Paperdeck Schnellzugriff“: eine 4x1-Leiste mit Scannen, Suchen und Posteingang (mit
  Zähler für Ungelesenes), jeweils nur einen Tipp entfernt.

## [0.1.7] - 2026-12-20

### Hinzugefügt

- Android-Startbildschirm-Widget (Größe von 2x1 bis 5x3 anpassbar): Anzahl im Posteingang und Anzahl der Dokumente,
  bis zu drei der neuesten Titel aus dem Posteingang (ausblendbar unter Einstellungen › Darstellung ›
  Startbildschirm-Widget), Schaltflächen zum Scannen und Hochladen; Antippen öffnet den Posteingang oder das Dokument.
  Die App aktualisiert es, wenn Daten geladen werden, nach Uploads, bei Push-Benachrichtigungen, beim Kontowechsel
  und beim Abmelden.

### Geändert

- Neues App-Symbol: gestapelte Dokumente auf dem Paperdeck-Blau (adaptives Symbol mit einfarbiger Variante für
  Designsymbole ab Android 13, iOS-Symbolsatz); der App-Name wird als „Paperdeck“ angezeigt.

## [0.1.6] - 2026-12-20

### Geändert

- Scanner: Ränder, die nach dem automatischen Zuschnitt übrig bleiben (Tisch, Schattenkeile), werden abgeschnitten;
  neue Bildmodi Dokument (Standard: Schatten entfernt, weißes Papier, schwarzer Text), Schwarz-Weiß, Farbe und
  Original, wählbar für den gesamten Scan und pro Seite mit Live-Vorschau; Seitenansicht im Vollbild mit Zoom; Fotos
  lassen sich in den Scanner importieren. Die Voreinstellungen findest du unter Einstellungen › Scanner & Upload.
- Gescannte PDFs erhalten echte Seitengrößen (A4/Letter oder aus 300 dpi abgeleitet) statt pixelgroßer Seiten mit
  72 dpi, mit bis zu 3508 px pro Seite, damit die Texterkennung in Paperless besser funktioniert.

### Behoben

- Das Update in der App verweigerte die Installation, weil `SHA256SUMS` die Einträge als `./name` auflistete;
  Versionshinweise stellen umbrochene Listenpunkte jetzt richtig dar und blenden HTML-Kommentare aus.

## [0.1.5] - 2026-12-20

### Geändert

- Die Benachrichtigungszentrale zeigt den Paperless-Titel des betreffenden Dokuments statt „Dokument #id“ (live
  nachgeschlagen; offline wird die Nummer angezeigt).
- README mit Screenshots der echten App-Bildschirme (Demodaten), Badges und aktueller Funktionsliste;
  Issue-Vorlagen und Leitfaden für Mitwirkende.

## [0.1.4] - 2026-12-20

### Hinzugefügt

- Updates in der App (Android): Paperdeck prüft die GitHub-Releases (automatisch höchstens alle 12 Stunden oder
  manuell unter Einstellungen › Hilfe & Info), zeigt ein Banner auf der Startseite und einen Punkt am
  Einstellungssymbol, stellt die Versionshinweise dar und lädt die APK für die ABI des Geräts herunter, prüft sie
  (SHA256SUMS) und installiert sie. Die Benachrichtigung „Update verfügbar“ des Push-Servers öffnet den
  Update-Bildschirm.
- Benachrichtigungszentrale: Glocke mit Zähler für Ungelesenes in der oberen Leiste; Verlauf der
  Push-Benachrichtigungen des gekoppelten Push-Servers, nach Tagen gruppiert, Filter für Ungelesene, als gelesen
  markieren / alle als gelesen markieren, Antippen öffnet das Dokument; aktualisiert sich, wenn bei geöffneter App ein
  Push eintrifft; die letzte Seite wird für die Offline-Nutzung zwischengespeichert. Das Antippen einer
  Systembenachrichtigung markiert ihr Ereignis als gelesen.
- Kassenbon-Scanner unter „Dokument hinzufügen“: Links zu digitalen Belegen (PDF/Bild werden ohne
  Paperless-Zugangsdaten heruntergeladen) und österreichische RKSV-Belegcodes (werden in ein einseitiges PDF mit
  Datum, Kasse, Belegnummer und Beträgen je Steuersatz umgewandelt). Prüfen vor dem Upload; Standard-Tags,
  Korrespondent und Dokumenttyp unter Einstellungen › Scanner & Upload.

## [0.1.3] - 2026-12-20

### Hinzugefügt

- Die Release-APKs werden mit Firebase Cloud Messaging gebaut: Push-Benachrichtigungen kommen direkt in Paperdeck an,
  ohne zusätzliche Distributor-App (UnifiedPush bleibt verfügbar).

### Behoben

- Der Push-Server meldet in /healthz und in der Admin-Oberfläche die Release-Version statt immer 0.1.0.

## [0.1.2] - 2026-12-20

### Behoben

- Push-Server: Das Erstellen eines Kopplungstokens auf der Webseite (App-Kopplung) schlug mit einem internen
  Serverfehler fehl.

## [0.1.1] - 2026-12-20

### Hinzugefügt

- Schnell bearbeiten: Ein Tipp auf die Tag-Zeile oder die Korrespondenten-Zeile einer Dokumentkarte (Dokumente,
  Posteingang, Suche) oder auf den Kopf der Dokumentansicht öffnet ein Blatt mit allen Tags, Korrespondenten und
  Dokumenttypen als Chips. Jeder Tipp wird sofort gespeichert; die Suche zeigt Treffer aus allen dreien und bietet an,
  ein fehlendes Tag anzulegen.

## [0.1.0] - 2026-12-20

Erste Testversion. Android ist die Hauptplattform; iOS-Builds erfolgen ohne Gewähr.

### Hinzugefügt

- Nativer Flutter-Client für einen bestehenden Paperless-ngx-Server (API v3–v10), auf Deutsch und Englisch, mit hellem
  und dunklem Design.
- Anmeldung mit Benutzername/Passwort (wird gegen das API-Token getauscht) oder API-Token; mehrere
  Paperless-Instanzen; Geheimnisse im Android Keystore / iOS-Schlüsselbund; zusätzliche Request-Header, eigene CA,
  Client-Zertifikate (mTLS) und ausdrückliche Freigabe des Fingerabdrucks eines selbstsignierten Zertifikats.
- Startseite mit Dokument- und Posteingangszählern, Dokumenttypen, gespeicherten Ansichten mit Anzahl und Statistik
  zu Dateitypen.
- Dokumente: seitenweise geladene Liste (ausführlich, kompakt, Raster), Suche, Filter, Sortierung, gespeicherte
  Ansichten, Massenaktionen per Mehrfachauswahl, Volltextsuche mit Vorschlägen und Hervorhebungen, Detailansicht mit
  integriertem PDF-Viewer, Metadaten, OCR-Text und Notizen, Bearbeiten inkl. aller Typen benutzerdefinierter Felder,
  Löschen, Herunterladen und Teilen.
- Labels: Tags (Farben, Posteingangs-Tag, übergeordnete Tags), Korrespondenten, Dokumenttypen, Speicherpfade und
  benutzerdefinierte Felder verwalten.
- Posteingang mit Wischen zum Erledigen (mit Rückgängig), Löschen und „Alle als erledigt markieren“.
- Upload von Dateien und Kamera-Scans mit automatischer Kantenerkennung, Zusammenstellen mehrseitiger PDFs,
  Metadaten-Formular, Verfolgung der Verarbeitungsaufgaben, Offline-Upload-Warteschlange und Aufgabenbildschirm.
- Einstellungen: Konten, Darstellung, Scanner, Offline-Synchronisierung mit Downloads nur über WLAN, Speicherbelegung,
  ZIP-Export, Papierkorb, biometrische App-Sperre, Screenshot-Schutz (Android) und Hilfe.
- Push-Benachrichtigungen über den selbst gehosteten Push-Server: Kopplung per QR-Code, FCM oder UnifiedPush unter
  Android, APNs unter iOS, Regeln, Verlauf; ein Tipp auf eine Benachrichtigung öffnet das Dokument.
- Push-Server (FastAPI, Docker, amd64/arm64): Benutzer, Geräte, Paperless-Instanzen, Erkennung per Webhook und
  Polling, Regeln, Erinnerungen, Deduplizierung, Zustellung über APNs/FCM/UnifiedPush/ntfy, Admin-Oberfläche,
  Health-Checks.
- GitHub Actions: Prüfungen für App und Server, signierte Android-APKs/AAB, optional iOS-Archiv/IPA/TestFlight,
  Multi-Arch-Image in der GHCR mit SBOM, Provenance und Trivy-Scan, Dependabot, CodeQL.
