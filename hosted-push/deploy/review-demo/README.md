# Review demo (demo.paperdeck.de)

A small Paperless-ngx with fictitious sample documents, only for the Google Play / App Store review team. Normal users
always connect Paperdeck to their own Paperless-ngx; the credentials are handed out only in the store consoles
("App access"), never published.

- Runs on the hosted-push VPS next to that stack and joins its network `paperdeck-hosted-push_internal`. The
  hosted-push Caddy publishes it for `HP_DEMO_DOMAIN` (set `HP_DEMO_DOMAIN=demo.paperdeck.de` in the hosted-push
  `.env` and recreate caddy: `docker compose up -d --no-deps caddy`).
- DNS: `A`/`AAAA` for `demo.paperdeck.de` pointing at the VPS.
- SQLite, one worker, OCR skipped (the sample PDFs have a text layer): about 750 MB RAM.
- The `review` user has the normal document permissions but cannot manage users, groups or mail accounts.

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
