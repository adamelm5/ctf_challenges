#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f .env ] || { echo "missing .env (cp .env.example .env)"; exit 1; }
docker compose build
