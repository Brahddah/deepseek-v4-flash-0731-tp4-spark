# DeepSeek V4 Flash 0731 on 4x DGX Spark (TP4)

A small, owner-operated recipe for serving the pinned DeepSeek V4 Flash 0731
checkpoint across four NVIDIA DGX Spark nodes. It uses the validated prebuilt
Anemll image and does not include an image build, runtime overlay, cluster
inventory, credentials, or remote-control automation.

This TP4 adaptation builds on the public work from [MiaAI-Lab's DeepSeek V4
Flash DSpark recipe](https://github.com/MiaAI-Lab/DeepSeek-v4-Flash-DSpark-2x-DGX-Spark).
See [`CREDITS.md`](CREDITS.md) for the full attribution and lineage.

## Pinned configuration

- Image: `ghcr.io/anemll/dspark-vllm-gx10:0.1.1`
- Checkpoint: `deepseek-ai/DeepSeek-V4-Flash-0731`
- Revision: `9e165c30e2704aec5d9d593cce3eebd58bbef1cb`
- Native vLLM multiprocessing (`mp`), tensor parallel size 4, four nodes
- NVFP4 DS-MLA KV cache, DSpark speculative decoding with MTP5, FlashInfer B12X
- Prefix caching, chunked prefill, async scheduling, and regular CUDA graphs
- `nofile` soft/hard limit of `1048576`
- Public starting profile: 524,288 max model length, 6 sequences, and 8,192
  batched tokens

`SERVED_MODEL_NAME` is a stable API alias only. It does not rename, convert, or
otherwise change the underlying pinned checkpoint identity. Change the alias
if a client should see the checkpoint name instead.

## Network requirement

Tensor-parallel traffic must use a dedicated RoCE/RDMA fabric. Set
`MASTER_ADDR`, `VLLM_HOST_IP`, `NCCL_IB_HCA`, `NCCL_SOCKET_IFNAME`,
`TP_SOCKET_IFNAME`, `GLOO_SOCKET_IFNAME`, and `NCCL_IB_GID_INDEX` from that
fabric on every node. Do not use management-plane or overlay-network addresses
for TP traffic.

Four-node throughput and latency are fabric-dependent. Link topology, HCA/GID
selection, MTU, switch configuration, and congestion all matter. This TP4
adaptation is not guaranteed to match results in the upstream TP2 README.

## RoCE/RDMA setup and verification

This recipe consumes an existing RoCE/RDMA fabric. It does not configure QSFP
cabling, switch ports, IP addressing, MTU, GID selection, PFC/ECN, or firewall
rules. Start with the platform documentation for the topology you are using:

- [NVIDIA Sync Cluster Assistant](https://docs.nvidia.com/sync/latest/cluster-assistant.html): supported two-to-four-node DGX Spark and GB10 topology setup.
- [NVIDIA DGX Spark Connect Two Sparks playbook](https://github.com/NVIDIA/dgx-spark-playbooks/blob/main/nvidia/connect-two-sparks/README.md): ConnectX-7 interface discovery, addressing, and node preparation.
- [NVIDIA DGX Spark NCCL playbook](https://build.nvidia.com/spark/nccl/stacked-sparks): NCCL environment setup and collective validation.

Before filling in `.env.tp4`, verify the local fabric on every node:

```bash
ibdev2netdev
ip -br link
ip -br addr
show_gids
```

Confirm that the selected Ethernet/RoCE interfaces are up, the peer addresses
are mutually reachable, and `NCCL_IB_GID_INDEX` selects the same routable GID
family on every node. For NCCL diagnostics, temporarily use
`NCCL_DEBUG=INFO` with `NCCL_DEBUG_SUBSYS=INIT,NET` and confirm the logs report
`NET/IB`, not `NET/Socket`.

## Prerequisites

Each of four DGX Spark nodes needs:

- Docker Engine with the Compose plugin and NVIDIA Container Toolkit
- Access to `/dev/infiniband`
- The same container image and complete pinned model snapshot
- A dedicated, mutually reachable RoCE address and correct local HCA/GID
- This directory at any local path; the path may differ by node

Pull the image on every node:

```bash
docker pull ghcr.io/anemll/dspark-vllm-gx10:0.1.1
```

If the model is not already cached, allow Hugging Face access during the first
load by setting `HF_HUB_OFFLINE=0` and `TRANSFORMERS_OFFLINE=0`. For repeatable
offline operation, pre-populate the pinned revision on every node and restore
both values to `1`.

## Configure all four nodes

On each node:

```bash
cp .env.tp4.example .env.tp4
chmod +x scripts/*.sh
```

Edit `.env.tp4` independently. Use ranks `0`, `1`, `2`, and `3`; rank 0 is the
head. All nodes use the same `MASTER_ADDR` and ports, while each node has its
own `VLLM_HOST_IP`, interface names, HCA, GID index, and local storage paths.
Replace every uppercase placeholder before startup.

Validate the publishable package from any copy:

```bash
./scripts/validate-public.sh
```

Validate each node's rendered configuration without starting it:

```bash
./scripts/start.sh --check
```

## Exact four-node startup

Start workers first, one command on each indicated node:

```bash
# Node with NODE_RANK=3
./scripts/start.sh

# Node with NODE_RANK=2
./scripts/start.sh

# Node with NODE_RANK=1
./scripts/start.sh

# Head node with NODE_RANK=0, after ranks 1-3 are waiting
./scripts/start.sh
```

Startup is asynchronous because model loading and CUDA graph capture can take
time. Follow status on each node:

```bash
./scripts/status.sh
docker compose -p deepseek-v4-tp4 --env-file .env.tp4 -f docker-compose.tp4.yml logs -f --tail=100
```

## Health, model, and generation validation

Run these on the head after the API is ready:

```bash
export API_BASE=http://127.0.0.1:8888
curl -fsS "$API_BASE/health"
curl -fsS "$API_BASE/v1/models"
./scripts/smoke-0731.sh
```

The model response should expose the configured served alias. The generation
smoke sends a bounded 32-token OpenAI-compatible request and writes no prompt or
response data to the repository.

## Bounded long-context and concurrency checks

The benchmark script deliberately caps prompt target, concurrency, output, and
request timeout. Defaults are small enough for a smoke run:

```bash
API_BASE=http://127.0.0.1:8888 \
PROMPT_TOKENS=8192 CONCURRENCY=2 MAX_TOKENS=32 \
./scripts/benchmark-0731.sh
```

Bounded long-context check:

```bash
API_BASE=http://127.0.0.1:8888 \
PROMPT_TOKENS=128000 CONCURRENCY=1 MAX_TOKENS=32 \
REQUEST_TIMEOUT=900 ./scripts/benchmark-0731.sh
```

Bounded concurrency check:

```bash
API_BASE=http://127.0.0.1:8888 \
PROMPT_TOKENS=2048 CONCURRENCY=6 MAX_TOKENS=64 \
REQUEST_TIMEOUT=300 ./scripts/benchmark-0731.sh
```

For timing data, use the streaming benchmark. It records first-token latency
(TTFT), effective prefill throughput, per-stream decode throughput, and total
request time.
The effective prefill value is `prompt_tokens / TTFT`, so it includes any queueing
before prefill begins. With concurrency greater than one, the script prints one
row per request and a median row:

```bash
API_BASE=http://127.0.0.1:8888 \
PROMPT_TOKENS=128000 CONCURRENCY=1 MIN_TOKENS=128 MAX_TOKENS=128 \
REQUEST_TIMEOUT=900 ./scripts/benchmark-streaming-0731.sh
```

These checks establish functional behavior on the owner's fabric; they are not
universal performance claims. Raise bounds only after measuring KV headroom and
fabric behavior locally.

## Recorded TP4 performance

The following measurements were recorded on 2026-08-03 using four DGX Spark
nodes and the pinned 512K profile after jumbo-MTU RoCE tuning. No input exceeded
128,000 tokens. The serving stack was healthy and all requests returned HTTP 200.
Results are specific to this hardware and fabric configuration:

| Prompt target | Actual prompt tokens | Concurrency | Completion tokens | TTFT (s) | Effective prefill (tok/s) | Decode / stream (tok/s) | Total (s) |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8,192 | 5,488 | 1 | 128 | 3.30 | 1,661.54 | 135.98 | 4.24 |
| 32,768 | 21,872 | 1 | 128 | 15.01 | 1,456.95 | 98.30 | 16.31 |
| 128,000 | 85,360 | 6 | 128 | 37.41 | 2,281.78 | 71.22 | 39.21 |

The 128,000-token row reports the median across six concurrent requests. TTFT,
prefill, decode, and total values are per-request metrics; aggregate throughput
is not reported in this table. The exact published Hugging Face model-ID default
was used for this run and each request generated the full 128-token minimum.
Results vary with cache resolution, fabric tuning, and node load.

## Exact four-node status and stop

Run status on every node:

```bash
./scripts/status.sh
```

Stop the head first, then ranks 1, 2, and 3, by running this once on each node:

```bash
./scripts/stop.sh
```

No script uses SSH or changes another node. Each owner explicitly operates the
local Compose project.

## Parameter reference

All host-specific values live in `.env.tp4` and are documented in
`.env.tp4.example`. Important overrides include:

- Cluster: `NODE_RANK`, `MASTER_ADDR`, `MASTER_PORT`, `VLLM_HOST_IP`
- Fabric: `NCCL_IB_HCA`, `NCCL_SOCKET_IFNAME`, `TP_SOCKET_IFNAME`,
  `GLOO_SOCKET_IFNAME`, `NCCL_IB_GID_INDEX`
- Storage: `HF_CACHE_PATH`, `MODEL_CACHE_PATH`, `DSPARK_TMP_PATH`
- API: `VLLM_HOST`, `VLLM_PORT`, `SERVED_MODEL_NAME`
- Runtime: `DSPARK_VLLM_IMAGE`, `DSPARK_MODEL`, `MODEL_REVISION`
- Capacity: `MAX_MODEL_LEN`, `MAX_NUM_SEQS`, `MAX_NUM_BATCHED_TOKENS`,
  `GPU_MEMORY_UTILIZATION`

The defaults intentionally retain regular CUDA graphs. The environment disables
the experimental breakable graph mode, and the command does not enable eager
execution.

## Upstream and license

This is a TP4 adaptation of public packaging and launch work from
[MiaAI-Lab/DeepSeek-v4-Flash-DSpark-2x-DGX-Spark](https://github.com/MiaAI-Lab/DeepSeek-v4-Flash-DSpark-2x-DGX-Spark).
The upstream repository's MIT license is preserved in `LICENSE`; detailed
lineage is in `CREDITS.md`.

This package contains newly adapted documentation, Compose configuration, and
shell scripts only. It does not copy the upstream overlay/build tree. The image,
model weights, vLLM, CUDA/NCCL, FlashInfer, and other runtime components are
separate artifacts governed by their own licenses and terms.
