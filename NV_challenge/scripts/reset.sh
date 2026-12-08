#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f .env ] || { echo "missing .env"; exit 1; }
docker compose down -v --remove-orphans || true
docker compose up -d --build
