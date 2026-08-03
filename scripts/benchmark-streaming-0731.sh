#!/usr/bin/env bash
set -euo pipefail

API_BASE="${API_BASE:-http://127.0.0.1:8888}"
SERVED_MODEL_NAME="${SERVED_MODEL_NAME:-milky-way}"
PROMPT_TOKENS="${PROMPT_TOKENS:-8192}"
CONCURRENCY="${CONCURRENCY:-1}"
MIN_TOKENS="${MIN_TOKENS:-128}"
MAX_TOKENS="${MAX_TOKENS:-128}"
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
integer_in_range MIN_TOKENS "$MIN_TOKENS" 1 "$MAX_TOKENS"
integer_in_range REQUEST_TIMEOUT "$REQUEST_TIMEOUT" 1 1800

API_BASE="$API_BASE" SERVED_MODEL_NAME="$SERVED_MODEL_NAME" \
  PROMPT_TOKENS="$PROMPT_TOKENS" CONCURRENCY="$CONCURRENCY" \
  MIN_TOKENS="$MIN_TOKENS" MAX_TOKENS="$MAX_TOKENS" \
  REQUEST_TIMEOUT="$REQUEST_TIMEOUT" \
  "$PYTHON_BIN" - <<'PY'
import json
import os
import statistics
import sys
import threading
import time
import urllib.error
import urllib.request


api_base = os.environ["API_BASE"].rstrip("/")
model = os.environ["SERVED_MODEL_NAME"]
prompt_target = int(os.environ["PROMPT_TOKENS"])
concurrency = int(os.environ["CONCURRENCY"])
min_tokens = int(os.environ["MIN_TOKENS"])
max_tokens = int(os.environ["MAX_TOKENS"])
request_timeout = int(os.environ["REQUEST_TIMEOUT"])
prompt = ("context datum " * max(1, prompt_target // 3)) + (
    "\nGenerate a plain-text continuation long enough to reach the requested "
    "minimum output length. Do not answer with a short acknowledgement."
)
payload = {
    "model": model,
    "messages": [{"role": "user", "content": prompt}],
    "temperature": 0,
    "min_tokens": min_tokens,
    "max_tokens": max_tokens,
    "ignore_eos": True,
    "stream": True,
    "stream_options": {"include_usage": True},
}
request_body = json.dumps(payload, separators=(",", ":")).encode()
start_gate = threading.Barrier(concurrency + 1)
results = []
errors = []
results_lock = threading.Lock()


def run_request(request_id: int) -> None:
    try:
        start_gate.wait()
        started = time.perf_counter()
        first_token_at = None
        prompt_tokens = None
        completion_tokens = None
        request = urllib.request.Request(
            f"{api_base}/v1/chat/completions",
            data=request_body,
            headers={"Content-Type": "application/json"},
        )
        try:
            response_context = urllib.request.urlopen(request, timeout=request_timeout)
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")[:500]
            raise RuntimeError(f"HTTP {error.code}: {detail}") from error

        with response_context as response:
            if response.status != 200:
                raise RuntimeError(f"HTTP {response.status}")
            for raw_line in response:
                line = raw_line.decode("utf-8", errors="replace").strip()
                if not line or not line.startswith("data:"):
                    continue
                data = line[5:].strip()
                if data == "[DONE]":
                    continue
                event = json.loads(data)
                usage = event.get("usage") or {}
                prompt_tokens = usage.get("prompt_tokens", prompt_tokens)
                completion_tokens = usage.get("completion_tokens", completion_tokens)
                choices = event.get("choices") or []
                if not choices:
                    continue
                delta = choices[0].get("delta") or {}
                token_text = delta.get("content") or delta.get("reasoning_content") or ""
                if token_text and first_token_at is None:
                    first_token_at = time.perf_counter()

        ended = time.perf_counter()
        if first_token_at is None:
            raise RuntimeError("stream ended before the first generated token")
        if prompt_tokens is None or completion_tokens is None:
            raise RuntimeError("stream did not include usage data")
        ttft_seconds = first_token_at - started
        decode_seconds = ended - first_token_at
        result = {
            "request": request_id,
            "prompt_tokens": int(prompt_tokens),
            "completion_tokens": int(completion_tokens),
            "ttft_seconds": ttft_seconds,
            "effective_prefill_tokens_per_second": int(prompt_tokens) / ttft_seconds,
            "decode_tokens_per_second": int(completion_tokens) / decode_seconds
            if decode_seconds > 0
            else 0.0,
            "total_seconds": ended - started,
        }
        with results_lock:
            results.append(result)
    except Exception as error:  # noqa: BLE001 - report every concurrent request failure
        with results_lock:
            errors.append(f"request {request_id}: {error}")


threads = [threading.Thread(target=run_request, args=(request_id,)) for request_id in range(1, concurrency + 1)]
for thread in threads:
    thread.start()
start_gate.wait()
for thread in threads:
    thread.join()

if errors:
    print("Streaming benchmark failed:", file=sys.stderr)
    for error in errors:
        print(f"- {error}", file=sys.stderr)
    sys.exit(1)

results.sort(key=lambda result: result["request"])
print(
    f"Streaming benchmark passed: model={model} prompt_target={prompt_target} "
    f"concurrency={concurrency} min_tokens={min_tokens} max_tokens={max_tokens}"
)
print(
    "| Request | Prompt tokens | Completion tokens | TTFT (s) | "
    "Effective prefill (tok/s) | Decode / stream (tok/s) | Total (s) |"
)
print("| ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
for result in results:
    print(
        f"| {result['request']} | {result['prompt_tokens']} | {result['completion_tokens']} | "
        f"{result['ttft_seconds']:.2f} | {result['effective_prefill_tokens_per_second']:.2f} | "
        f"{result['decode_tokens_per_second']:.2f} | {result['total_seconds']:.2f} |"
    )

if len(results) > 1:
    print(
        f"| median | {int(statistics.median(result['prompt_tokens'] for result in results))} | "
        f"{int(statistics.median(result['completion_tokens'] for result in results))} | "
        f"{statistics.median(result['ttft_seconds'] for result in results):.2f} | "
        f"{statistics.median(result['effective_prefill_tokens_per_second'] for result in results):.2f} | "
        f"{statistics.median(result['decode_tokens_per_second'] for result in results):.2f} | "
        f"{statistics.median(result['total_seconds'] for result in results):.2f} |"
    )
PY
