# Review demo (demo.paperdeck.de)

A small Paperless-ngx with fictitious sample documents, so the app can be tried without an own server. Real use is
always with your own Paperless-ngx. Two accounts, each with its own copy of the samples (they cannot see each other):

- `review` for the Google Play / App Store review teams. Its password is handed out only in the store consoles
  ("App access"), never published.
- `demo` / `paperdeck-demo`, public (README, website, store listing). Shared by everybody, so a cron job resets it every
  hour: `17 * * * * /bin/bash /opt/paperdeck-demo/run-seed.sh --reset demo` (deletes everything `demo` owns, sets the
  password again, drops TOTP, seeds afresh; takes about 2 minutes).

Neither account gets workflow permissions (webhook actions would let a user make the server send requests into the
VPS network), user/group/mail management, or (for `demo`) share links, which would turn the demo into public file
hosting.

- Runs on the hosted-push VPS next to that stack and joins its network `paperdeck-hosted-push_internal`. The
  hosted-push Caddy publishes it for `HP_DEMO_DOMAIN` (set `HP_DEMO_DOMAIN=demo.paperdeck.de` in the hosted-push
  `.env` and recreate caddy: `docker compose up -d --no-deps caddy`).
- DNS: `A`/`AAAA` for `demo.paperdeck.de` pointing at the VPS.
- SQLite, one worker, OCR skipped (the sample PDFs have a text layer): about 750 MB RAM.

## Setup

```sh
python3 make_samples.py seed/samples && cp seed.py seed/      # on a machine with reportlab
cp .env.example .env && chmod 600 .env                        # fill every XXX
docker compose up -d
set -a; . ./.env; set +a
docker compose exec -T -e DEMO_REVIEW_PASSWORD -e DEMO_ADMIN_PASSWORD paperless python3 /seed/seed.py
```

`seed.py` is idempotent (existing review user gets the password again, existing titles are skipped). To reset the
demo after a review, `docker compose down -v` and run the setup again.
