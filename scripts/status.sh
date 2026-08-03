#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env.tp4}"
COMPOSE_FILE="${COMPOSE_FILE:-$SCRIPT_DIR/docker-compose.tp4.yml}"
PROJECT_NAME="${PROJECT_NAME:-deepseek-v4-tp4}"

if [ ! -f "$ENV_FILE" ]; then
  echo "Missing $ENV_FILE." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

compose=(docker compose -p "$PROJECT_NAME" --env-file "$ENV_FILE" -f "$COMPOSE_FILE")
"${compose[@]}" ps

if [ "${NODE_RANK:-}" = "0" ]; then
  api_base="${API_BASE:-http://127.0.0.1:${VLLM_PORT:-8888}}"
  echo
  echo "Head API health: $api_base/health"
  curl -fsS --max-time 5 "$api_base/health"
  echo
  curl -fsS --max-time 5 "$api_base/v1/models"
  echo
fi
