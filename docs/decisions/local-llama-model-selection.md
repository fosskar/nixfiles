# local llama.cpp model selection

nixbox runs the `llama.cpp` router (`nixfiles.features.llama-cpp`, `modules/features/services/llama-cpp.nix`) on an NVIDIA RTX PRO 4000 Blackwell SFF Edition (24467 MiB VRAM), a Ryzen 7 5700X (8 cores, PCIe 4.0) and 64 GB RAM. the GPU is shared with resident `stt-server` and `tts-server`. nixworker exposes its Intel Arc Pro B50 to the router over `ggml` RPC (`nixfiles.features.llama-cpp-rpc-server`, `ggml-rpc-server` on Vulkan, port 50052, reachable only from nixbox).

## workload

- `hermes` and `hermina` (`inventory/apps.nix`) default to hosted `deepseek-v4.1-flash` through `opencode-go` with `reasoning_effort = "none"`. `hermes` keeps `providers.local.enable = true`, which adds the router as the `local` provider for fallback.
- `silo` uses `qwen4-35b-a3b-mtp` for chat (deepseek flash dropped subtitle lines) and `qwen3-embedding-0.6b` for recommendations.
- caddy leaves `/v1/*` and `/health` open to LAN clients. tinyauth allows only group `admin` into the web UI and model management.

## decision

default preset `unsloth/Qwen4-35B-A3B-GGUF:Q4_K_M` (alias `qwen4-35b-a3b-mtp`, `load-on-startup`):

- model `UD-Q4_K_M`, engram `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file` passed as `ple`
- `ctx-size = 122880`, `parallel = 2`, `kv-unified = true`: two slots share one 122880-token KV pool
- `cpu-moe = true`, `moe-cache-mib = 8300`, `fit = "off"`, `n-gpu-layers = 999`: experts live in system RAM with the most used ones cached in 8300 MiB of VRAM. the remaining weights are on the GPU
- `override-tensor = "per_layer_token_embd=CPU"`
- `load-mode = "mmap"`, `lazy-mode = "on"`: the 11.5 GB engram table is read from disk on demand instead of sitting in host RAM
- `mmproj-offload = false`: the ~861 MiB `mmproj-F16.gguf` runs on the CPU and leaves that VRAM for KV and the expert cache; `image-min-tokens = 1024`
- `ubatch-size = 2048`: fewer PCIe copies of CPU-resident expert weights per prompt
- `spec-type = "draft-mtp"`, `spec-draft-n-max = 2`, `spec-draft-sampling = "probabilistic"`
- `reasoning = "on"` with `chat-template-kwargs` `reasoning_effort = "low"` and `preserve_thinking = false`
- sampling: `temp = 1.0`, `top-p = 0.95`, `top-k = 20`, `min-p = 0.00`, `presence-penalty = 0.0`

global preset defaults (`*`): `flash-attn = "on"`, `q8_0` K and V cache, `ctx-size = 32768`, `load-mode = "none"`. the router keeps up to 2 models loaded (`models-max = 2`).

secondary presets run on the nixworker Arc B50 (`rpc = "<nixworker lan>:50052"`, `device = "RPC0"`, `n-gpu-layers = 999`):

| preset                                | alias                  | files                                      | use                                                                   |
| ------------------------------------- | ---------------------- | ------------------------------------------ | --------------------------------------------------------------------- |
| `LiquidAI/d1-2B-GGUF:Q8_0`            | `d1`                   | `d1-2B-Q8_0.gguf`, `mmproj-d1-2B-F16.gguf` | decision model with image and video input (`/v1/systemone`, `ffmpeg`) |
| `Qwen/Qwen3-Embedding-0.6B-GGUF:Q8_0` | `qwen3-embedding-0.6b` | `Qwen3-Embedding-0.6B-Q8_0.gguf`           | embeddings, `pooling = "last"`                                        |

both use `ctx-size`, `batch-size`, and `ubatch-size` of 8192 with `parallel = 1`. d1 reads a question in one batch, and a pooled embedding needs its whole input in one ubatch.

`llama-cpp-models.service` downloads every file from a pinned Hugging Face revision into `/var/lib/llama-cpp-models` and checks its sha256. files that left the manifest are pruned.

## why qwen4-35b-a3b with cpu-moe and engram

the previous default was `unsloth/Qwen3.6-35B-A3B-MTP-GGUF:Q4_K_XL` (alias `qwen3.6-35b-a3b-mtp`) at `ctx-size = 245760`. it first used `--fit`, which moved 12 expert layers to system RAM. reasons for each step since then, from the commits on `llama-cpp.nix`:

- `cpu-moe` with a VRAM expert cache replaced fit's static offload on Qwen3.6: 113-121 t/s against 86-97 t/s in an assistant benchmark. a 13500 MiB cache ran out of memory on a 4k image, so it started at 11500 MiB.
- `stt-server` and bf16 `tts-server` became resident in VRAM. the expert cache was cut step by step to keep ~4 GiB free for them. on Qwen4 with 6500 MiB, the model used 19.8 GiB and left 714 MiB.
- the default moved to `Qwen4-35B-A3B` with built-in MTP. the commit doesn't record a benchmark for the model change itself.
- `UD-Q4_K_M` over `UD-Q4_K_XL`: ~1.06 GB smaller with the same 93.20% top-1 agreement.
- the Q8_0 engram replaced the bundled IQ4_NL one (~6% lower KLD). `mmap` plus `lazy-mode` follows Unsloth's Qwen4 guide and keeps the 11.5 GB table out of host RAM.
- `ctx-size` went from 245760 to 122880 to free KV and indexer VRAM for the expert cache, which then grew from 3000 to 7500 MiB.
- `mmproj` moved to the CPU to raise the expert cache from 7500 to 8300 MiB.
- probabilistic draft sampling raises MTP acceptance at `temp = 1.0`.
- MTP against a DFlash2 draft head, A/B on nixbox with `cpu-moe`: MTP 58.0 t/s at 19.7 GiB VRAM, DFlash2 35.3 t/s at 20.4 GiB with 8-17% acceptance. the DFlash2 preset was dropped.

the Qwen3.6 `UD-Q6_K` preset and the dense 27B presets are gone.

## accepted tradeoffs

- context per request is capped by the shared 122880-token pool, half of the Qwen3.6 setup.
- image encoding runs on the CPU. on Qwen3.6 this was measured at ~106 s for a 4k image against ~10 s on the GPU and was rejected then. it was not measured again for Qwen4.
- all experts live in system RAM. nixbox caps the ZFS ARC at 8 GiB (`zfs.arcMaxBytes`) to leave room for them.
- no like-for-like decode benchmark between the Qwen3.6 and Qwen4 setups exists in the repo.
