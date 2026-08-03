#!/usr/bin/env bash
set -euo pipefail

API_BASE="${API_BASE:-http://127.0.0.1:8888}"
MODEL="${SERVED_MODEL_NAME:-milky-way}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

curl -fsS --max-time 10 "$API_BASE/health" >/dev/null
curl -fsS --max-time 10 "$API_BASE/v1/models" >/dev/null

payload="$(MODEL="$MODEL" "$PYTHON_BIN" -c 'import json, os; print(json.dumps({"model": os.environ["MODEL"], "messages": [{"role": "user", "content": "Reply with exactly: OK"}], "temperature": 0, "max_tokens": 32}))')"
response="$(curl -fsS --max-time 120 "$API_BASE/v1/chat/completions" -H 'Content-Type: application/json' -d "$payload")"

RESPONSE="$response" "$PYTHON_BIN" -c 'import json, os; data=json.loads(os.environ["RESPONSE"]); assert data.get("choices"), "response has no choices"; print("Generation smoke passed for", data.get("model", "unknown model"))'
