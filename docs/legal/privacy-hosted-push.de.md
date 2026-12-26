# Datenschutzerklärung – Paperdeck Push

> **ENTWURF – vor Veröffentlichung vom Betreiber zu prüfen und zu vervollständigen (alle `XXX`).**
> Keine Rechtsberatung.

Stand: XXX

## 1. Verantwortlicher
XXX (Name), XXX (Anschrift), Österreich. E-Mail: XXX

## 2. Worum es geht
Paperdeck Push stellt Benachrichtigungen („neues Dokument“, Erinnerungen) an die App Paperdeck zu. Die Nutzung ist
freiwillig. Die Adresse deines Paperless-ngx, Zugangsdaten, Dokumenttitel, -inhalte, Korrespondenten, Tags und
Erinnerungstexte erhält der Dienst **nicht**.

## 3. Welche Daten verarbeitet werden
| Daten | Zweck | Speicherdauer |
|---|---|---|
| Zufällige Installations-ID, Prüfwert (Hash) des Geräteschlüssels, Plattform, Sprache, Zeitpunkt der Anlage und der letzten Nutzung | Gerät wiedererkennen und authentifizieren | bis zur Abmeldung; sonst 90 Tage nach der letzten Nutzung |
| Push-Token von Firebase Cloud Messaging (verschlüsselt gespeichert), Zeitpunkt, seit dem es ungültig ist | Zustellung | wie oben; bei ungültigem Token Löschung nach 30 Tagen |
| Zufällige Instanz-ID, Hash des Webhook-Schlüssels, Zufallswert (Salt), Zeitpunkte, Sperrvermerk | Zuordnung der Meldungen deines Paperless | bis 7 Tage nachdem kein Gerät mehr verbunden ist |
| Mit dem Salt gebildeter Prüfwert (HMAC) deines Paperless-Benutzernamens, Aktiv-Schalter, Ruhezeiten mit Zeitzone | Zustellung an die richtige Person zur gewünschten Zeit | bis zur Abmeldung bzw. Löschung des Geräts |
| Erinnerungen: von der App gebildeter Schlüssel, Dokumentnummer, Zeitpunkt, Sendestatus | Erinnerung zum Zeitpunkt auslösen | bis die App sie entfernt; 7 Tage nach dem Senden |
| Ereignisse: Dokumentnummer, Art, Zeitpunkt, Instanz | Doppelte Meldungen verhindern | 7 Tage |
| Einmalwert (Nonce, als Hash) bei der Registrierung | Schutz vor Wiederholung | höchstens etwa 1 Stunde |
| IP-Adresse | Schutz vor Missbrauch (Begrenzung der Anfragen) | nur im Arbeitsspeicher, nicht in der Datenbank oder in Protokollen |
| Technische Protokolle mit gekürzten Kennungen (8 Zeichen), Fehlerarten | Betrieb und Fehlersuche | rotierend, höchstens 30 MB je Dienst |
| Sicherungskopien der Datenbank | Wiederherstellung | XXX Tage (Voreinstellung: 14 tägliche Kopien) |

**Benutzernamen im Klartext:** Dein Paperless und die App übermitteln den Benutzernamen (bei Meldungen: den des
Dokumentbesitzers, auch wenn diese Person die App nicht nutzt). Er wird im Arbeitsspeicher sofort in den Prüfwert
umgerechnet und weder gespeichert noch protokolliert. Aus einer erratenen Schreibweise könnte mit Zugriff auf die
Datenbank geprüft werden, ob sie zu einem Prüfwert passt (pseudonyme Daten).

## 4. Rechtsgrundlagen
- Art. 6 Abs. 1 lit. b DSGVO: Bereitstellung der von dir eingerichteten Benachrichtigungen.
- Art. 6 Abs. 1 lit. f DSGVO: Sicherheit und Missbrauchsschutz (Integritätsprüfung, Anfragebegrenzung,
  Protokolle, Sicherungen) sowie die kurzzeitige Verarbeitung von Benutzernamen anderer Personen deines
  Paperless, um sie von deinen Meldungen zu unterscheiden.

## 5. Empfänger und Auftragsverarbeiter
- **Google – Firebase Cloud Messaging** (Google Ireland Ltd. / Google LLC): Push-Token und eine Datennachricht mit
  Art der Meldung, Instanz-ID, Ereignis-ID, Dokumentnummer und ggf. Erinnerungsschlüssel.
- **Google – Play Integrity API**: bei der Registrierung ein von Google auf deinem Gerät erzeugtes Prüf-Token, mit
  dem Echtheit von App und Gerät festgestellt wird.
- **netcup GmbH**, Deutschland: Hosting des Servers.

Bei Google kann eine Übermittlung in die USA stattfinden, gestützt auf das EU-US Data Privacy Framework bzw.
Standardvertragsklauseln (XXX: vom Betreiber zu bestätigen). Darüber hinaus werden keine Daten weitergegeben. Es
gibt keine Werbung, keine Analyse- oder Trackingdienste und keine automatisierte Entscheidung mit rechtlicher
Wirkung.

## 6. Löschen
Meldest du Push in der App ab, werden Abonnement und Erinnerungen der Instanz gelöscht; das Löschen der
Installation entfernt alle Gerätedaten sofort (Sicherungskopien laufen wie oben aus). Entferne zusätzlich den
Workflow „Paperdeck Push“ in Paperless, damit keine Meldungen mehr gesendet werden. Nur das Deinstallieren der App
löscht nicht sofort; dann greifen die Fristen aus Abschnitt 3.

## 7. Deine Rechte
Auskunft, Berichtigung, Löschung, Einschränkung, Datenübertragbarkeit und Widerspruch (gegen Verarbeitungen nach
lit. f). Wende dich an die oben genannte Adresse. Da der Dienst keine Namen kennt, brauchen wir zur Zuordnung in
der Regel deine Installations-ID (Art. 11 DSGVO).

Du kannst dich bei der **Österreichischen Datenschutzbehörde** beschweren (Barichgasse 40–42, 1030 Wien,
dsb@dsb.gv.at, https://www.dsb.gv.at).
