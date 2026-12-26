# Paperdeck Hosted Push – Betrieb auf einem VPS

Zwei Container: `hosted-push` (Dienst) und `caddy` (TLS). Alle Befehle laufen in diesem Verzeichnis.

## Erwartungen an den VPS
- Linux x86_64, 2 vCPU / 2 GB RAM genügen; etwa 1 GB Swap ist empfohlen.
- Docker Engine mit Compose-Plugin, automatische Sicherheitsupdates.
- Firewall: nur 80/tcp, 443/tcp, 443/udp und SSH (nur Schlüssel-Login).
- Ein DNS-Eintrag (A und ggf. AAAA) für `HP_DOMAIN` zeigt auf den Server, bevor Caddy startet.
- Optional: Projektseite. `HP_SITE_DOMAIN` setzen (A/AAAA für die Domain, `www` als CNAME darauf) und das Verzeichnis `website/` aus dem Repository nach `./website` kopieren. Ohne `HP_SITE_DOMAIN` antwortet Caddy dafür nur auf `localhost`.
- Das Subnetz `172.31.250.0/24` ist frei (sonst in `compose.yaml` an beiden Stellen ändern).

## Erster Start
1. Firebase-Projekt, Dienstkonto („Firebase Cloud Messaging API Admin“) und in der Play Console die
   Play-Integrity-API mit demselben Cloud-Projekt verknüpfen und aktivieren.
2. Dieses Verzeichnis (`compose.yaml`, `Caddyfile`, `site/`, `backup.sh`, `.env.example`) auf den Server kopieren.
3. `cp .env.example .env && chmod 600 .env`, jedes `XXX` ersetzen.
4. JSON-Schlüssel als `secrets/fcm.json` ablegen:
   `sudo chown 10001 secrets/fcm.json && sudo chmod 400 secrets/fcm.json`
5. In `site/privacy.html` (`/privacy`) alle Betreiber-Platzhalter `XXX` ersetzen und den Text rechtlich prüfen
   lassen. Es ist eine Kopie der Entwürfe `docs/legal/privacy-hosted-push.{de,en}.md`; Änderungen an beiden Stellen
   nachziehen.
6. `docker compose up -d`, dann `docker compose ps` (beide „healthy“) und
   `curl https://<domain>/healthz`.

Das Image wird von GitHub Actions nach GHCR gebaut. Ist das Paket privat, vorher `docker login ghcr.io`.
Datenbankmigrationen laufen beim Start automatisch.

## Updates
```sh
./backup.sh
docker compose pull
docker compose up -d
docker image prune -f
```
Es wird genau **ein** Prozess unterstützt (Rate-Limits und Hintergrundschleifen liegen im Speicher): den Dienst
nicht skalieren und `--workers` nicht erhöhen.

## Verwaltung
```sh
docker compose exec hosted-push python -m hosted_push.cli stats
docker compose exec hosted-push python -m hosted_push.cli block-instance <id oder 8-Zeichen-Präfix aus dem Log>
docker compose exec hosted-push python -m hosted_push.cli unblock-instance <id>
docker compose exec hosted-push python -m hosted_push.cli delete-installation <id>
docker compose exec hosted-push python -m hosted_push.cli purge
docker compose logs -f hosted-push
```
Metriken (nur mit `HP_METRICS_TOKEN`, nicht öffentlich erreichbar):
`docker compose exec hosted-push python -c "import os,urllib.request as u; r=u.Request('http://127.0.0.1:8080/metrics', headers={'Authorization':'Bearer '+os.environ['HP_METRICS_TOKEN']}); print(u.urlopen(r).read().decode())"`

## Backup und Wiederherstellung
`./backup.sh` erstellt eine geprüfte Online-Kopie in `BACKUP_DIR` und behält `BACKUP_KEEP` Stück.
Per Cron täglich ausführen und die Dateien verschlüsselt außerhalb des Servers ablegen.
Die Aufbewahrungsdauer der Backups gehört in die Datenschutzerklärung: gelöschte Daten bleiben bis dahin in
alten Kopien.

Wiederherstellen (ersetzt den aktuellen Stand):
```sh
docker compose stop hosted-push
docker compose run --rm --no-deps -T hosted-push sh -c \
  'rm -f /data/hosted-push.sqlite3-wal /data/hosted-push.sqlite3-shm && cat > /data/hosted-push.sqlite3' \
  < backups/hosted-push-<Zeitstempel>.sqlite3
docker compose up -d
```
Ohne Backup richten Nutzer Push in der App neu ein; Dokumente oder Paperless-Daten gehen nie verloren.

## `HP_ENC_KEY` lässt sich nicht wechseln
Der Schlüssel verschlüsselt die FCM-Token in der Datenbank. Es gibt **keine** Umschlüsselung. Wird er geändert
oder geht er verloren, kann kein gespeichertes Token mehr entschlüsselt werden: Es kommen keine
Benachrichtigungen an, bis jedes Gerät sein Token neu gemeldet hat. Deshalb getrennt vom Server sicher
aufbewahren (nicht im selben Backup wie die Datenbank).

Ist der Schlüssel kompromittiert: Dienst stoppen, Datenbankvolume löschen
(`docker compose down && docker volume rm paperdeck-hosted-push_hp-data`), neuen Schlüssel setzen, starten.
Alle Nutzer richten Push dann neu ein.

## Dienstkonto-Schlüssel wechseln
Neuen JSON-Schlüssel erzeugen, `secrets/fcm.json` ersetzen, `docker compose restart hosted-push`,
alten Schlüssel in der Google-Konsole löschen.
