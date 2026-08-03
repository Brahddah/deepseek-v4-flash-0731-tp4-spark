#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env.tp4}"
COMPOSE_FILE="${COMPOSE_FILE:-$SCRIPT_DIR/docker-compose.tp4.yml}"
PROJECT_NAME="${PROJECT_NAME:-deepseek-v4-tp4}"

if [ ! -f "$ENV_FILE" ]; then
  echo "Missing $ENV_FILE. Copy .env.tp4.example to .env.tp4 and edit it." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

required=(NODE_RANK MASTER_ADDR VLLM_HOST_IP NCCL_IB_HCA NCCL_SOCKET_IFNAME TP_SOCKET_IFNAME GLOO_SOCKET_IFNAME NCCL_IB_GID_INDEX HF_CACHE_PATH MODEL_CACHE_PATH DSPARK_TMP_PATH)
for name in "${required[@]}"; do
  if [ -z "${!name:-}" ]; then
    echo "Required value is empty: $name" >&2
    exit 1
  fi
done

if ! [[ "$NODE_RANK" =~ ^[0-3]$ ]]; then
  echo "NODE_RANK must be 0, 1, 2, or 3." >&2
  exit 1
fi

if grep -Eq '(^|=)(HEAD_NODE_IP|THIS_NODE_ROCE_IP|ROCE_HCA_NAME|ROCE_INTERFACE_NAME|ROCE_GID_INDEX|NODE_RANK_0_TO_3)$' "$ENV_FILE"; then
  echo "Replace all uppercase placeholders in $ENV_FILE before startup." >&2
  exit 1
fi

mkdir -p "$HF_CACHE_PATH" "$MODEL_CACHE_PATH" "$DSPARK_TMP_PATH"

compose=(docker compose -p "$PROJECT_NAME" --env-file "$ENV_FILE" -f "$COMPOSE_FILE")
"${compose[@]}" config --quiet

if [ "${1:-}" = "--check" ]; then
  echo "Rank $NODE_RANK configuration is valid."
  exit 0
fi
if [ "$#" -ne 0 ]; then
  echo "Usage: $(basename "$0") [--check]" >&2
  exit 2
fi

echo "Starting local TP4 rank $NODE_RANK (master $MASTER_ADDR:${MASTER_PORT:-25000})..."
"${compose[@]}" up -d
"${compose[@]}" ps
