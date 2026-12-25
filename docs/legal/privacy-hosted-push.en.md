# Privacy Policy – Paperdeck Push

> **DRAFT – to be reviewed and completed by the operator before publication (every `XXX`).** Not legal advice.

Last updated: XXX

## 1. Controller
XXX (name), XXX (address), Austria. E-mail: XXX

## 2. What this is about
Paperdeck Push delivers notifications ("new document", reminders) to the Paperdeck app. Using it is optional. The
service does **not** receive the address of your Paperless-ngx, credentials, document titles or contents,
correspondents, tags or reminder texts.

## 3. Data we process
| Data | Purpose | Retention |
|---|---|---|
| Random installation id, hash of the device secret, platform, language, time of creation and last use | recognise and authenticate the device | until you sign off; otherwise 90 days after last use |
| Firebase Cloud Messaging push token (stored encrypted), time since which it is invalid | delivery | as above; deleted 30 days after it became invalid |
| Random instance id, hash of the webhook secret, random salt, timestamps, block flag | assign the messages of your Paperless | until 7 days after no device is connected |
| Salted keyed hash (HMAC) of your Paperless user name, enabled switch, quiet hours with time zone | deliver to the right person at the right time | until you sign off or the device is deleted |
| Reminders: key built by the app, document number, time, send status | trigger the reminder on time | until the app removes them; 7 days after sending |
| Events: document number, type, time, instance | suppress duplicate messages | 7 days |
| One-time value (nonce, hashed) during registration | replay protection | about 1 hour at most |
| IP address | abuse protection (request limits) | in memory only, not in the database or logs |
| Technical logs with shortened ids (8 characters), error types | operation and troubleshooting | rotating, at most 30 MB per service |
| Database backups | recovery | XXX days (default: 14 daily copies) |

**User names in clear text:** your Paperless and the app send the user name (for document messages: that of the
document owner, even if that person does not use the app). It is turned into the hash in memory immediately and is
neither stored nor logged. Someone with access to the database could test whether a guessed name matches a hash
(pseudonymous data).

## 4. Legal basis
- Art. 6(1)(b) GDPR: providing the notifications you set up.
- Art. 6(1)(f) GDPR: security and abuse protection (integrity check, request limits, logs, backups) and the brief
  processing of user names of other people on your Paperless in order to tell their documents from yours.

## 5. Recipients and processors
- **Google – Firebase Cloud Messaging** (Google Ireland Ltd. / Google LLC): the push token and a data message with
  message type, instance id, event id, document number and, where applicable, the reminder key.
- **Google – Play Integrity API**: at registration, a token created by Google on your device that attests that app
  and device are genuine.
- **netcup GmbH**, Germany: server hosting.

Google may transfer data to the USA, based on the EU-US Data Privacy Framework or standard contractual clauses
(XXX: to be confirmed by the operator). No other data is passed on. There is no advertising, analytics or tracking,
and no automated decision with legal effect.

## 6. Deletion
Signing off from push in the app deletes the subscription and reminders of the instance; deleting the installation
removes all device data immediately (backups expire as above). Also remove the "Paperdeck Push" workflow in
Paperless so that no more messages are sent. Merely uninstalling the app does not delete at once; the periods in
section 3 then apply.

## 7. Your rights
Access, rectification, erasure, restriction, data portability and objection (to processing under (f)). Contact the
address above. As the service knows no names, we usually need your installation id to find your data (Art. 11 GDPR).

You may lodge a complaint with the **Austrian Data Protection Authority** (Datenschutzbehörde, Barichgasse 40–42,
1030 Vienna, dsb@dsb.gv.at, https://www.dsb.gv.at).
