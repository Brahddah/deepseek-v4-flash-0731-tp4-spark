#!/usr/bin/env bash
set -euo pipefail

API_BASE="${API_BASE:-http://127.0.0.1:8888}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-milky-way}"
PROMPT_TOKENS="${PROMPT_TOKENS:-8192}"
CONCURRENCY="${CONCURRENCY:-1}"
MAX_TOKENS="${MAX_TOKENS:-32}"
REQUEST_TIMEOUT="${REQUEST_TIMEOUT:-300}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

integer_in_range() {
  local name="$1" value="$2" minimum="$3" maximum="$4"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || (( value < minimum || value > maximum )); then
    echo "$name must be an integer from $minimum through $maximum (got $value)." >&2
    exit 2
  fi
}

integer_in_range PROMPT_TOKENS "$PROMPT_TOKENS" 1 128000
integer_in_range CONCURRENCY "$CONCURRENCY" 1 6
integer_in_range MAX_TOKENS "$MAX_TOKENS" 1 128
integer_in_range REQUEST_TIMEOUT "$REQUEST_TIMEOUT" 1 1800

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

PROMPT_TOKENS="$PROMPT_TOKENS" SERVED_MODEL_NAME="$SERVED_MODEL_NAME" MAX_TOKENS="$MAX_TOKENS" \
  "$PYTHON_BIN" -c 'import json, os; target=int(os.environ["PROMPT_TOKENS"]); prompt=("context datum " * max(1, target // 3)) + "\nReply with OK."; print(json.dumps({"model": os.environ["SERVED_MODEL_NAME"], "messages": [{"role": "user", "content": prompt}], "temperature": 0, "max_tokens": int(os.environ["MAX_TOKENS"])}))' \
  >"$work_dir/request.json"

started="$(date +%s)"
pids=()
for request_id in $(seq 1 "$CONCURRENCY"); do
  curl -fsS --max-time "$REQUEST_TIMEOUT" \
    -o "$work_dir/response-$request_id.json" \
    -w '%{http_code} %{time_total}\n' \
    "$API_BASE/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    --data-binary "@$work_dir/request.json" \
    >"$work_dir/metrics-$request_id.txt" &
  pids+=("$!")
done

failed=0
for pid in "${pids[@]}"; do
  wait "$pid" || failed=1
done
if [ "$failed" -ne 0 ]; then
  echo "At least one request failed." >&2
  exit 1
fi

for response in "$work_dir"/response-*.json; do
  RESPONSE_FILE="$response" "$PYTHON_BIN" -c 'import json, os; data=json.load(open(os.environ["RESPONSE_FILE"], encoding="utf-8")); assert data.get("choices"), "response has no choices"'
done

elapsed="$(( $(date +%s) - started ))"
echo "Bounded benchmark passed: model=$SERVED_MODEL_NAME prompt_target=$PROMPT_TOKENS concurrency=$CONCURRENCY max_tokens=$MAX_TOKENS wall_seconds=$elapsed"
cat "$work_dir"/metrics-*.txt
