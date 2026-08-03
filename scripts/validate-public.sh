#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON_BIN="${PYTHON_BIN:-python3}"
cd "$ROOT"

required=(README.md LICENSE CREDITS.md .gitignore .env.tp4.example docker-compose.tp4.yml scripts/start.sh scripts/status.sh scripts/stop.sh scripts/smoke-0731.sh scripts/benchmark-0731.sh scripts/benchmark-streaming-0731.sh scripts/validate-public.sh)
for path in "${required[@]}"; do
  [ -f "$path" ] || { echo "Missing required public file: $path" >&2; exit 1; }
done

for script in scripts/*.sh; do
  bash -n "$script"
done

"$PYTHON_BIN" -c 'import json, re; text=open("docker-compose.tp4.yml", encoding="utf-8").read(); match=re.search(r'"'"'SPECULATIVE_CONFIG="((?:\\.|[^"])*)";'"'"', text); assert match, "speculative JSON not found"; escaped=match.group(1); assert "$${MTP_NUM_TOKENS:-5}" in escaped, "MTP value is not deferred to container runtime"; value=json.loads(escaped.replace("\\\"", "\"").replace("$${MTP_NUM_TOKENS:-5}", "5")); assert value == {"method": "dspark", "num_speculative_tokens": 5, "draft_sample_method": "probabilistic"}'

if command -v docker >/dev/null 2>&1; then
  docker compose -p deepseek-v4-tp4-check --env-file .env.tp4.example -f docker-compose.tp4.yml config --quiet
else
  echo "Docker unavailable; skipping Compose render check."
fi

fixed_compose_tokens=(
  'ghcr.io/anemll/dspark-vllm-gx10:0.1.1'
  'deepseek-ai/DeepSeek-V4-Flash-0731'
  '9e165c30e2704aec5d9d593cce3eebd58bbef1cb'
  '--tensor-parallel-size 4'
  '--distributed-executor-backend mp'
  '--nnodes 4'
  '--kv-cache-dtype nvfp4_ds_mla'
  '--moe-backend flashinfer_b12x'
  '--enable-prefix-caching'
  '--enable-chunked-prefill'
  '--async-scheduling'
  'DSPARK_ENCODING_FILE: "${DSPARK_ENCODING_FILE:-}"'
  'MTP_NUM_TOKENS: "${MTP_NUM_TOKENS:-5}"'
  'models--deepseek-ai--DeepSeek-V4-Flash-0731/snapshots/*/encoding/encoding_dsv4.py'
  '/usr/local/lib/python3.12/dist-packages/vllm/tokenizers/deepseek_v4_encoding.py'
  'elif reasoning_effort == \"high\"'
  'soft: 1048576'
  'hard: 1048576'
)
for token in "${fixed_compose_tokens[@]}"; do
  grep -Fq -- "$token" docker-compose.tp4.yml || { echo "Compose invariant missing: $token" >&2; exit 1; }
done

fixed_env_tokens=(
  'MAX_MODEL_LEN=524288'
  'MAX_NUM_SEQS=6'
  'MAX_NUM_BATCHED_TOKENS=8192'
  'SERVED_MODEL_NAME=milky-way'
  'VLLM_USE_BREAKABLE_CUDAGRAPH=0'
  'MTP_NUM_TOKENS=5'
  'DSPARK_ENCODING_FILE='
)
for token in "${fixed_env_tokens[@]}"; do
  grep -Fq -- "$token" .env.tp4.example || { echo "Environment invariant missing: $token" >&2; exit 1; }
done

if find . -mindepth 1 -path './.git' -prune -o \( -name '.env.tp4' -o -iname '*evidence*' -o -iname '*journal*' \) -print -quit | grep -q .; then
  echo "Private or generated material is present in the public package." >&2
  exit 1
fi

text_files="$(find . -path './.git' -prune -o -type f ! -path './scripts/validate-public.sh' -print)"
if grep -EIn '([A-Za-z]:\\Users\\[^\\[:space:]]+|(^|[^0-9])10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|(^|[^0-9])100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}|(^|[^0-9])192\.168\.[0-9]{1,3}\.[0-9]{1,3}|(^|[^0-9])172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3})' $text_files; then
  echo "A private path or private/overlay address was found." >&2
  exit 1
fi

if grep -EIn '(api[_-]?key|token|password|secret)[[:space:]]*=[[:space:]]*[^[:space:]#]+' $text_files; then
  echo "A credential-like assignment was found." >&2
  exit 1
fi

echo "Public-safety validation passed."
