# Credits and attribution

This standalone TP4 recipe adapts the public Compose and launch lineage from:

- [MiaAI-Lab/DeepSeek-v4-Flash-DSpark-2x-DGX-Spark](https://github.com/MiaAI-Lab/DeepSeek-v4-Flash-DSpark-2x-DGX-Spark)

The upstream repository's repo-local scripts and documentation are MIT
licensed. Its copyright and license text are preserved in `LICENSE`.

The upstream work credits these additional foundations:

- [drowzeys/Keys-Concurrency-Patch-for-DSpark-DeepSeek-V4-Flash](https://github.com/drowzeys/Keys-Concurrency-Patch-for-DSpark-DeepSeek-V4-Flash)
- [Rafael Caricio's DSpark vLLM integration](https://github.com/rafaelcaricio/vllm/pull/1)
- [Fraser Price's DSpark vLLM work](https://github.com/fraserprice/dspark-vllm)
- [TonyD2Wild's NVFP4 recipe lineage](https://github.com/tonyd2wild/DeepSeek-v4-Flash-DSpark-1M-NVFP4-KV-2x-DGX-Spark)
- vLLM, FlashInfer, NVIDIA CUDA/NCCL/Blackwell tooling, DeepSeek V4 Flash,
  and DeepSeek-AI DeepSpec/DSpark research

This repository's TP4-specific Compose settings, per-node lifecycle scripts,
bounded checks, and public-safety validation are an adaptation, not an upstream
four-node release or an upstream performance claim. No upstream overlay source,
benchmark result, journal, or cluster deployment material is included.

The container image, model weights, vLLM-derived code, CUDA/NCCL, FlashInfer,
TileLang, Triton, and other runtime artifacts remain subject to their respective
licenses and terms.
