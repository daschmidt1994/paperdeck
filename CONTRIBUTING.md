# Contributing to Paperdeck

Start with the [architecture](docs/dev/app-architecture.md). Keep a pull request
focused on one change. Describe the affected platforms, visible behaviour,
upgrade steps, and the checks you ran. Use English identifiers and imperative
English commit subjects. Include only synthetic data in examples and screenshots.

## App

Follow the [Flutter setup](app/README.md). Keep API calls in `PaperlessClient`
and check requests against the [Paperless-ngx schema](docs/research/paperless-ngx-3.6.2-openapi.json).
Keep credentials in secure storage and scope cached data by account.
Use Riverpod overrides and `app/test/helpers/fake_adapter.dart` for tests.
Add English and German translations and regenerate the ARBs before analysis.
Limit formatting changes to touched code.
Screenshots for the README are generated from the real screens with synthetic data,
see [screenshots](docs/dev/screenshots.md).

## Changelog

Write every changelog entry in English and German: `CHANGELOG.md` and
`CHANGELOG.de.md`, with the same version headings, dates and subsections
(Added/Hinzugefügt, Changed/Geändert, Fixed/Behoben, Security/Sicherheit,
Removed/Entfernt). The German text addresses the reader as "du". The app bundles
both files for "What's new" and shows English when the German section is missing.
`app/test/whatsnew` fails when a released version is missing in German
(`[Unreleased]` is exempt from that check, but translate its entries right away).

## Push service

Use Python 3.13 and uv. From the repository root, run the same checks as CI.

```sh
cd push-server
uv run --locked --extra dev ruff check .
uv run --locked --extra dev pytest -q
docker build -t paperdeck-push:ci .
```

Update `uv.lock` with dependency changes. For API changes, check the
[REST contract](docs/dev/push-server-api.md) and regenerate the schema with
`uv run python ../scripts/export-openapi.py` from `push-server/`.
Include migration tests when changing persistent data.

## Automation

Run `actionlint .github/workflows/*.yml`, `shellcheck .github/scripts/*.sh scripts/bump-version.sh`
and `python3 -m unittest discover -s .github/tests` from the root. Review trigger
filters and permissions, including private-repository behaviour. Test signing with
isolated development credentials. Only maintainers publish release tags.

Report sensitive issues through the [security policy](SECURITY.md). Contributions
are distributed under the project's [GPL-3.0-only license](LICENSE).
