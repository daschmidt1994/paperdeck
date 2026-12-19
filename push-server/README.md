# Paperdeck Push Server

Optional, self-hosted push backend for the Paperdeck Android client. It watches one or more Paperless-ngx
instances, evaluates notification rules and reminders and delivers privacy-preserving push messages via
UnifiedPush (WebPush encrypted) or a plain ntfy topic. It never stores a copy of your documents.

- Install and operate: [`docs/selfhosting/push-server.en.md`](../docs/selfhosting/push-server.en.md)
  ([Deutsch](../docs/selfhosting/push-server.de.md))
- App API: [`docs/dev/push-server-api.md`](../docs/dev/push-server-api.md)
- Implementation spec: [`docs/dev/push-server-spec.md`](../docs/dev/push-server-spec.md)

## Development

```sh
uv run --extra dev pytest -q
uv run --extra dev ruff check .
uv run python -m app.cli --help
uv run uvicorn app.main:create_app --factory --reload   # needs PAPERDECK_DATA_DIR (and alembic upgrade head)
```

Regenerate the pinned `requirements.txt` and the exported OpenAPI file after changing dependencies or the API:

```sh
uv lock && uv export --no-dev --no-hashes --no-emit-project -o requirements.txt
uv run python ../scripts/export-openapi.py
```

License: GPL-3.0-only.
