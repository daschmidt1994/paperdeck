# Paperdeck Push-Server – Selbsthosting-Anleitung

*English: [push-server.en.md](push-server.en.md)*

Der Push-Server ist **optional**. Die Paperdeck-App funktioniert auch ohne ihn vollständig; der Server ergänzt nur
Push-Benachrichtigungen (neue Dokumente, Tag-Änderungen, fehlgeschlagene Importe, fällige Rechnungen, Erinnerungen,
Paperless nicht erreichbar …), während die App geschlossen ist.

Was er tut:

- überwacht einen oder mehrere deiner Paperless-ngx-Server (Polling, optional zusätzlich ein Webhook über einen
  Paperless-Workflow),
- wertet deine Regeln und Erinnerungen aus,
- sendet **datensparsame** Push-Nachrichten (nur IDs und Ereignistyp, keine Titel oder Inhalte, außer du aktivierst das
  pro Gerät) über APNs, FCM, **UnifiedPush** (verschlüsseltes WebPush) oder ein einfaches **ntfy**-Topic an dein Handy.

Er speichert keine Kopie deiner Dokumente, hat keine Telemetrie und stellt nur Verbindungen zu deinen Paperless-Servern,
konfigurierten Apple-/Google-Diensten, deinen Push-Endpunkten bzw. deinem ntfy-Server und – optional – zur GitHub-Releases-API (Hinweis auf neue App-Version)
her. `PAPERDECK_UPDATE_CHECK=false` schaltet Letzteres ab.

## 1. Wie der Push zum Handy kommt

### Nativer Push (optional)

Nur der Betreiber richtet die Zugangsdaten über Umgebungsvariablen am Push-Server ein. Binde Schlüsseldateien
unter dem angegebenen Containerpfad schreibgeschützt und für UID 10001 lesbar ein. Starte den Server neu.
Signaturschlüssel und Dienstkonten gehören weder in die App noch in die Geräteanmeldung.

- **iOS** — Aktiviere Push-Benachrichtigungen für die App-ID und das Bereitstellungsprofil. Setze
  `PAPERDECK_APNS_KEY_FILE` (Apple-Datei .p8) oder `PAPERDECK_APNS_KEY` (PEM-Inhalt) sowie
  `PAPERDECK_APNS_KEY_ID`, `PAPERDECK_APNS_TEAM_ID` und `PAPERDECK_APNS_TOPIC` (Bundle-ID,
  Standard `at.daschmidt.paperdeck`). Entwicklung nutzt die Sandbox, TestFlight und App Store die Produktion.
- **Android** — Aktiviere FCM HTTP v1 und hinterlege ein Dienstkonto mit Sendeberechtigung über
  `PAPERDECK_FCM_SERVICE_ACCOUNT_FILE` oder `PAPERDECK_FCM_SERVICE_ACCOUNT_JSON`. Die Projekt-ID steht im JSON.
  Übergib beim Bau der Android-App die Werte der Android-App desselben Projekts mit je einem
  `--dart-define=NAME=Wert` für `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_PROJECT_ID` und
  `FIREBASE_SENDER_ID`. Ohne diese Werte wähle UnifiedPush. Eine google-services.json ist nicht erforderlich.

Unter **Push-Einstellungen** siehst du die verfügbaren Transportwege. Der Server speichert Gerätetokens
verschlüsselt. Apple oder Google erhält die gewählten Nutzdaten, bei voller Anzeige auch Dokumenttitel.
Bei ausgeblendeten Inhalten entfallen Dokument-IDs und Titel. Kopple jedes Paperless-Konto einzeln.
Beim Erstellen einer Instanz fragt die App vor der Weitergabe des Paperless-API-Tokens nach deiner Zustimmung.

### UnifiedPush (Android)

```
Paperless-ngx ──(Polling / Webhook)──▶ Paperdeck Push-Server ──(verschlüsseltes WebPush)──▶ Push-Endpunkt ──▶ Distributor-App ──▶ Paperdeck-App
```

**UnifiedPush benötigt eine Distributor-App auf dem Handy**, zum Beispiel die **ntfy**-App (F-Droid oder Google Play)
oder einen anderen UnifiedPush-Distributor. Installiere sie zuerst und wähle sie in der Paperdeck-App aus. Ohne
Distributor kann der UnifiedPush-Transport nicht funktionieren. Wenn du nur die ntfy-App direkt nutzen willst, wähle über die
Geräte-API den einfachen **ntfy-Transport** (Topic-basiert, nur durch HTTPS geschützt).

Den Push-Endpunkt stellt der Server des Distributors bereit: entweder das öffentliche `ntfy.sh` (oder ein anderer
öffentlicher UnifiedPush-Server) oder dein eigener ntfy-Server (Abschnitt 8).

### Android-Einschränkungen

- **Beenden erzwingen (Force Stop)**: Wenn du die App per *Einstellungen > Apps > Paperdeck > Beenden erzwingen*
  stoppst (oder manche Hersteller-Oberflächen mit „Alle schließen“), sperrt Android ihre Empfänger, bis du sie wieder
  öffnest. In der Zwischenzeit kommen keine Pushes an (der Server wiederholt mit Backoff eine begrenzte Zahl von
  Versuchen und gibt dann für diese Benachrichtigung auf; sie bleibt im Verlauf). Das Wegwischen aus der Übersicht ist
  bei Standard-Android unproblematisch; manche Hersteller behandeln es wie Force Stop.
- **Akku-Optimierung**: Nimm die Distributor-App (ntfy) und Paperdeck von der Akku-Optimierung aus
  (*Einstellungen > Apps > … > Akku > Unbeschränkt*), sonst verzögern oder verwerfen Doze und Hersteller-Taskkiller Pushes.
  Geräteabhängige Hinweise: <https://dontkillmyapp.com>.
- Die Distributor-App hält selbst eine Verbindung (bzw. nutzt vorhandene Fallbacks). Mit eigenem ntfy-Server ohne
  Google-Dienste ist das die dauerhafte Benachrichtigung der ntfy-App – das ist normal.

## 2. Voraussetzungen

- Ein Host mit Docker (Engine 24+ und Compose-Plugin v2.24 oder neuer) – x86-64 oder ARM64 (Raspberry Pi 4/5 u. a.). Das
  Image gibt es für beide Architekturen.
- Der Server muss deinen Paperless-ngx-Server erreichen (HTTP/HTTPS). Für Webhooks muss auch Paperless den Push-Server
  erreichen; Polling allein braucht nur die erste Richtung.
- Dein Handy muss den Push-Server erreichen (die App spricht direkt mit ihm) – öffentliches HTTPS, VPN oder Tailscale.
- Etwa 100 MB RAM. Standard-Datenbank ist SQLite; PostgreSQL ist optional.
- Pro Instanz ein Paperless-ngx-API-Token (*Paperless > Mein Profil > API-Auth-Token*). Empfohlen: ein eigener Benutzer
  mit möglichst wenigen Rechten. Zum Anlegen des Workflows aus Paperdeck heraus braucht er das Recht, Workflows zu
  bearbeiten (sonst manuell anlegen, siehe 7).

## 3. Schnellstart (Docker Compose)

```sh
git clone https://github.com/daschmidt1994/paperdeck.git
cd paperdeck
cp .env.example .env
$EDITOR .env                # mindestens PAPERDECK_PUBLIC_URL setzen
docker compose up -d
docker compose logs push
```

- Beim ersten Start wird der Benutzer `admin` angelegt. Ist `PAPERDECK_ADMIN_PASSWORD` leer, wird ein zufälliges
  Passwort in `/data/initial-admin-password.txt` geschrieben (im Log steht nur der Pfad):
  `docker compose exec push cat /data/initial-admin-password.txt`. Anmelden, Passwort ändern, Datei löschen.
- Öffne `http://<host>:8080` (oder deine HTTPS-Adresse, Abschnitt 6). Der Compose-Healthcheck nutzt `/readyz`.
- Datenbankmigrationen laufen bei jedem Containerstart automatisch.

`docker/compose.yml` ist derselbe Dienst für die Verwendung mit `-f`; `docker/compose-ntfy.yml` ergänzt einen eigenen
ntfy-Server (Abschnitt 8). Image: `ghcr.io/daschmidt1994/paperdeck-push` (Tags `latest` und Release-Versionen, wie vom
CI des Projekts veröffentlicht). Selbst bauen: `docker build -t paperdeck-push push-server`; diesen Namen dann in der
Compose-Datei eintragen.

### Konfiguration

Alle Einstellungen sind Umgebungsvariablen; `.env.example` dokumentiert jede einzelne. Die wichtigsten:

| Variable | Bedeutung |
| --- | --- |
| `PAPERDECK_PUBLIC_URL` | HTTPS-Adresse des Servers, wie sie App und Paperless sehen (Webhook-URL, Kopplungs-QR) |
| `PAPERDECK_ADMIN_USER` / `PAPERDECK_ADMIN_PASSWORD` | erstes Admin-Konto (zufälliges Passwort, wenn leer) |
| `PAPERDECK_SECRET_KEY` | Schlüssel für gespeicherte Tokens (wird nach `/data/secret.key` erzeugt, wenn leer) |
| `DATABASE_URL` | z. B. `postgresql+psycopg://user:pass@db:5432/paperdeck`; Standard: SQLite in `/data` |
| `PAPERDECK_TRUSTED_PROXIES` | Proxys, deren `X-Forwarded-For` vertraut wird (Rate-Limiting) |
| `PAPERDECK_NTFY_URL`, `PAPERDECK_NTFY_TOKEN` | Standard-ntfy-Server für den ntfy-Transport |
| `PAPERDECK_DEFAULT_POLL_SECONDS` | Abfrageintervall für Instanzen ohne eigenes (Standard 300) |
| `PAPERDECK_UPDATE_CHECK` | `false` schaltet die GitHub-Release-Prüfung ab |

**Sichere `/data` (Datenbank + `secret.key`) und deinen `PAPERDECK_SECRET_KEY` in deinen Backups**: Gespeicherte
Paperless-Tokens sind mit dem Schlüssel verschlüsselt und ohne ihn nicht wiederherstellbar.

## 4. Erste Schritte in der Weboberfläche

1. **Instanzen > Hinzufügen**: Name, Paperless-Basis-URL (z. B. `https://paperless.example.com`), API-Token. Optional:
   zusätzliche HTTP-Header (z. B. für einen authentifizierenden Reverse Proxy), eigenes CA-Zertifikat, „TLS prüfen“.
   *Verbindung testen* zeigt Paperless-Version und Latenz. Das Webhook-Geheimnis wird nach dem Anlegen **einmalig**
   angezeigt.
2. **App-Kopplung** (`/tokens`): zeigt einen QR-Code `paperdeck://push-pair?url=…&token=…`. In der Paperdeck-App
   scannen (Push-Server-Einstellungen) oder URL und Token einfügen. Tokens lassen sich jederzeit widerrufen.
3. Registriere das Handy in der App als Gerät (APNs, FCM oder UnifiedPush). Es erscheint unter **Geräte**; mit *Test*
   sendest du eine Benachrichtigung.
4. **Regeln**: Ereignisse wählen (neues Dokument, Posteingang, Tag hinzugefügt, Import fehlgeschlagen, …), Bedingungen
   (Tags beliebig/alle/keiner, Korrespondent, Dokumenttyp, Speicherpfad, benutzerdefinierte Felder; UND/ODER-Gruppen)
   und Priorität. Jede neue Instanz erhält eine Regel „Default“ für die üblichen Dokumentereignisse. Namen von Tags,
   Korrespondenten usw. werden live aus Paperless geladen.
5. **Erinnerungen**: Datumsfelder (fällig in N Tagen, überfällig, Vertrag endet, Kündigungsfrist), Posteingangs-
   dokumente älter als N Tage oder eigene einmalige/wiederkehrende Erinnerungen.
6. **Verlauf**, **Fehlerprotokoll**, **Push-Einstellungen** (Standard-ntfy-Server, VAPID-Schlüssel),
   **Export / Import** (Einstellungen als JSON; Geheimnisse nur verschlüsselt und nur mit Passphrase).

## 5. Hinweise je Plattform

### Portainer
Siehe `docker/examples/portainer.md`: Stack aus der `docker-compose.yml` im Hauptverzeichnis anlegen, Umgebungsvariablen
im Stack-Formular eintragen, deployen.

### Unraid
Kopiere `docker/examples/unraid-template.xml` nach `/boot/config/plugins/dockerMan/templates-user/paperdeck-push.xml` und
füge den Container über *Docker > Add Container > Template* hinzu. Setze die öffentliche URL; der Appdata-Ordner muss
für UID 10001 beschreibbar sein (`chown -R 10001:10001 /mnt/user/appdata/paperdeck-push`). Betreibe den Container hinter
deinem Reverse Proxy (Nginx Proxy Manager, SWAG, Traefik).

### Proxmox (LXC + Docker)
Lege einen unprivilegierten Debian-12/13-LXC an (1 vCPU, 512 MB RAM, 4 GB Disk). Aktiviere in den Container-Optionen
**Nesting** (und `keyctl` für Docker in unprivilegierten LXC). Installiere darin Docker aus dem offiziellen Docker-apt-
Repository (<https://docs.docker.com/engine/install/debian/>) und folge dem Schnellstart. Feste IP bzw. DHCP-Reservierung
verwenden; den Container mit Proxmox Backup/vzdump sichern *und* mit `scripts/backup.sh` ein portables Archiv erzeugen.

### Synology
Siehe `docker/examples/synology.md` (Container-Manager-Projekt + DSM-Reverse-Proxy).

### Raspberry Pi / ARM64
Verwende ein 64-Bit-Betriebssystem (Raspberry Pi OS 64 Bit, Ubuntu Server). Das veröffentlichte Image enthält eine
`arm64`-Variante, der Schnellstart funktioniert also unverändert. `/data` am besten auf SSD oder einer guten SD-Karte;
die SQLite-Schreibzugriffe sind klein.

## 6. Reverse Proxy und HTTPS

Betreibe den Push-Server hinter einem Reverse Proxy mit TLS und verwende die HTTPS-Adresse als `PAPERDECK_PUBLIC_URL`.
Setze `PAPERDECK_TRUSTED_PROXIES` auf Adresse/Subnetz des Proxys, damit Login- und Webhook-Limits die echte Client-Adresse
sehen.

- **Traefik**: `docker/examples/traefik.yml` (Labels).
- **Caddy**: `docker/examples/Caddyfile` (automatische Zertifikate).
- **Nginx Proxy Manager**: `docker/examples/nginx-proxy-manager.md`.
- **Tailscale**: `docker/examples/tailscale.yml` betreibt den Server in deinem Tailnet mit HTTPS über `tailscale serve`.
  Das Handy braucht die Tailscale-App; Paperless-Webhooks funktionieren nur, wenn auch Paperless im Tailnet ist.
  Polling funktioniert immer, solange der Push-Server Paperless erreicht.

Biete den Server außerhalb vertrauenswürdiger Netze nie über unverschlüsseltes HTTP an: API-Tokens sind Bearer-Tokens.

## 7. Paperless-ngx anbinden

**Polling** funktioniert ohne Änderung in Paperless (Standard alle 5 Minuten je Instanz, einstellbar). Für sofortige
Benachrichtigungen richte einen **Webhook** ein:

- *Automatisch*: *Instanzen > (deine Instanz) > Paperless-Workflow anlegen / aktualisieren*. Paperdeck legt über die Paperless-API einen
  Workflow namens **Paperdeck Push (self-hosted)** an (erkannt wird er an seiner Webhook-URL; vorhandene werden nur in URL/Header geändert, ein alter Workflow „Paperdeck Push“ mit dieser URL wird umbenannt): Trigger *Dokument hinzugefügt* und
  *Dokument aktualisiert*, Aktion *Webhook* an `<PUBLIC_URL>/api/v1/hooks/paperless/<Instanz-ID>`, Header
  `X-Paperdeck-Secret`, Parameter `doc_id={{doc_id}}` und `doc_url={{doc_url}}`, **ohne** das Dokument anzuhängen.
  Jeder Durchlauf erzeugt zudem ein neues Webhook-Secret und trägt es in den Workflow ein; Änderungen, die du in Paperless am Workflow vorgenommen hast, bleiben erhalten.
- *Manuell*: *Paperless > Workflows > Hinzufügen*: Trigger „Dokument hinzugefügt“ (und ein zweiter für „Dokument
  aktualisiert“), Aktion **Webhook**, URL und Header wie oben, „Parameter als JSON senden“ an, Dokument anhängen **aus**.
  Der Webhook braucht nur die Dokument-ID; alles Weitere holt der Server selbst.
- Paperless muss die URL des Push-Servers erreichen können. Lehnt Paperless Webhooks an private oder interne Adressen ab,
  prüfe die Webhook-Einstellungen in der Paperless-ngx-Konfigurationsdokumentation (z. B.
  `PAPERLESS_WEBHOOKS_ALLOW_INTERNAL_REQUESTS`); Polling funktioniert trotzdem.

## 8. ntfy: eigener oder vorhandener Server

**Vorhandener Server** (öffentliches `ntfy.sh` oder einer, den du schon betreibst): ntfy-App installieren, bei eigenem
Server dessen Adresse als Standardserver eintragen und in Paperdeck als Distributor wählen. Auf dem Push-Server ist für
UnifiedPush nichts zu konfigurieren; für den einfachen ntfy-Transport trägst du Server-URL, Topic und Token pro Gerät ein
(oder setzt `PAPERDECK_NTFY_URL`/`PAPERDECK_NTFY_TOKEN` als Standard). Öffentliche Server sehen bei UnifiedPush nur
verschlüsselte Nutzdaten; beim einfachen ntfy-Transport sehen sie den Benachrichtigungstext – nutze für mehr als Tests
deinen eigenen Server.

**Eigener Server**: verwende `docker/compose-ntfy.yml`:

```sh
# 1. docker/ntfy/server.yml bearbeiten: base-url auf die öffentliche HTTPS-Adresse von ntfy setzen
docker compose -f docker/compose-ntfy.yml --env-file .env up -d
# 2. einmalige Zugriffsrechte (server.yml nutzt auth-default-access: deny-all)
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy access '*' 'up*' write-only
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy user add phone
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy access phone 'up*' read-only
```

Veröffentliche ntfy über deinen Reverse Proxy (WebSockets und lange Verbindungen müssen erlaubt sein; Beispiele in
`docker/examples/`). Trage in der ntfy-Android-App deine Adresse als Standardserver ein, füge den Benutzer `phone` hinzu
(*Einstellungen > Benutzer verwalten*) und wähle ntfy in Android/Paperdeck als UnifiedPush-Distributor.

`up*` ist das Topic-Präfix, das die ntfy-Dokumentation für UnifiedPush vorsieht; mit `deny-all` dürfen anonyme Clients nur
auf solche Topics senden (so liefert der Push-Server an deinen Endpunkt), das Abonnieren erfordert den Login. Die
Einstellungen in `docker/ntfy/server.yml` folgen <https://docs.ntfy.sh/config/> (`base-url`, `behind-proxy`, `cache-file`,
`auth-file`, `auth-default-access`).

## 9. Backup, Wiederherstellung, Update

**Backup** (SQLite): `scripts/backup.sh [-d VERZEICHNIS] [-k ANZAHL] [-f COMPOSE_DATEI]` schreibt
`paperdeck-<UTC-Zeitstempel>.tar.gz` (konsistentes Online-SQLite-Backup + `secret.key` + Prüfsummen), prüft es und behält
die neuesten `ANZAHL` (Standard 14). Per Cron planen, z. B. `15 3 * * * cd /opt/paperdeck && scripts/backup.sh`.
Das Archiv enthält den Schlüssel – bewahre es so geschützt auf wie die Datenbank. Manuell:
`docker compose exec -T push python -m app.cli backup - > backup.tar.gz`.

**Wiederherstellen**: `scripts/restore.sh [-f COMPOSE_DATEI] backup.tar.gz` prüft das Archiv, stoppt den Dienst, stellt
Datenbank und Schlüssel wieder her (die alte Datenbank bleibt als `paperdeck.db.pre-restore-<Zeitstempel>` erhalten) und
startet ihn wieder. Verwaltest du den Schlüssel über `PAPERDECK_SECRET_KEY`, muss derselbe Wert auf dem neuen Host gesetzt
sein.

**PostgreSQL**: nutze `pg_dump --format=custom` / `pg_restore --clean --if-exists` für die Datenbank und sichere den
Schlüssel separat; `app.cli backup` verweigert bei PostgreSQL die Arbeit und sagt das auch.

**Update**: `docker compose pull && docker compose up -d`. Migrationen laufen beim Start. Bei Hauptversionen vorher ein
Backup machen. Wer nicht `latest` möchte, legt per `PAPERDECK_IMAGE_TAG` eine Version fest.

**CLI**: `docker compose exec push python -m app.cli create-user NAME [--admin]`, `reset-password NAME`,
`rotate-webhook-secret INSTANZ`, `migrate`. Passwortabfragen sind interaktiv; `--password-stdin` liest von stdin (dann
`exec -T` verwenden).

## 10. Fehlersuche

| Symptom | Prüfen |
| --- | --- |
| Container „unhealthy“ | `docker compose logs push`; `/readyz` nennt das Problem (Datenbank oder ein beendeter Hintergrundprozess) |
| Anmeldung nicht möglich | Passwort aus `/data/initial-admin-password.txt`; zurücksetzen mit `python -m app.cli reset-password admin`; zu viele Versuche werden einige Minuten gebremst |
| Instanz-Test schlägt fehl | URL vom **Container** aus erreichbar (nicht nur im Browser)? Token gültig? Selbstsigniertes Zertifikat: CA-PEM hinterlegen oder TLS-Prüfung für diese Instanz abschalten. Der Server nutzt die Paperless-ngx-REST-API Version 10 (entwickelt gegen Paperless-ngx 3.6.2); das Testergebnis zeigt die erkannte Version. |
| Gar keine Benachrichtigungen | *Test*-Knopf am Gerät. *Geräte* zeigt „Endpoint ungültig“ nach HTTP 404/410 vom Push-Dienst: in der App neu registrieren. Das Fehlerprotokoll zeigt Zustellfehler. Distributor installiert, nicht akku-beschränkt, App nicht per Force Stop beendet (Abschnitt 1)? |
| Benachrichtigungen verspätet | Abfrageintervall; Webhook einrichten (Abschnitt 7); Ruhezeiten am Gerät; Akku-Optimierung |
| Webhook kommt nie an | Paperless-**Workflow** aktiv? Erreicht der Paperless-Server die URL (DNS, Firewall, Webhook-Einschränkungen)? Falsches Geheimnis ergibt HTTP 401, Überflutung 429. *Instanzen* zeigt den Zeitpunkt des letzten Webhooks. |
| `secret.key` verloren | Gespeicherte Paperless-/ntfy-Tokens sind nicht mehr entschlüsselbar; in der Oberfläche neu eingeben (Benutzer, Regeln und Verlauf bleiben). |
| Hinter Proxy: alle teilen sich das Limit | `PAPERDECK_TRUSTED_PROXIES` auf das Proxy-Netz setzen |
| Logs | Standardmäßig JSON (`PAPERDECK_LOG_JSON=false` für Text). Tokens, Passwörter und Authorization-Header werden geschwärzt. Bei Bedarf kurzzeitig `PAPERDECK_LOG_LEVEL=DEBUG`. |

## 11. Sicherheitshinweise

- HTTPS verwenden; API-Tokens wie Passwörter behandeln (Widerruf unter *App-Kopplung*).
- Paperless-Tokens, ntfy-Tokens, Push-Schlüssel und zusätzliche Header liegen mit `PAPERDECK_SECRET_KEY` verschlüsselt in
  der Datenbank.
- Webhook-Geheimnisse werden nur als Hash gespeichert, in konstanter Zeit verglichen und sind jederzeit erneuerbar.
- Push-Nachrichten enthalten nur IDs und einen Ereignistyp. Die Datenschutzstufe `full` fügt Dokumenttitel hinzu, die über
  deinen Push-Dienst laufen: nur mit eigenem ntfy-Server oder UnifiedPush-Verschlüsselung verwenden.
- Der Container läuft als Nicht-Root (UID 10001); in den mitgelieferten Compose-Dateien mit schreibgeschütztem
  Root-Dateisystem.
