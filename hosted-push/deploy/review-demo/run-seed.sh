#!/bin/bash
# Usage: run-seed.sh [--reset demo]
set -euo pipefail
cd /opt/paperdeck-demo
set -a; . ./.env; set +a
docker compose exec -T -e DEMO_REVIEW_PASSWORD -e DEMO_ADMIN_PASSWORD paperless python3 /seed/seed.py "$@"
