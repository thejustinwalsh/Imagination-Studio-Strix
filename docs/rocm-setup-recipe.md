# Imagination Studio on AMD Strix Halo (ROCm): a setup recipe

A complete, reproducible install of Imagination Studio on an AMD Ryzen AI Max+ 395 with a Radeon 8060S
(Strix Halo, `gfx1151`), running Linux and ROCm 7.2. Every command and path below was checked against one
tested machine. Other AMD GPUs, other ROCm releases and discrete cards with their own VRAM have not been
tried.

This is a port in progress. The CUDA installer (`oneshot-setup.sh`, `oneshot-setup-spark.sh`) installs a
CUDA build of PyTorch and must not be run here. The steps in this page replace it.

The recommended build is this fork's [`rocm-final`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/tree/rocm-final)
branch at [`869b450`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/commit/869b45008df1b9ad8397e0363e65a09b304c1d74). It is upstream `main` (`16f00b4`)
with the heads of all thirteen pull requests below merged in stack order (#307, #308, #310, #309, #312, #317,
#311, #320, #315, #319, #314, #316, #318), without conflicts. Its code is the same as the earlier
[`rocm-round3`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/tree/rocm-round3) build at
[`76a653d`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/commit/76a653d905bc5fd583486d854fc2f2c84f89d7e5), which ran the tests and the 60-second
production run on the machine below; `rocm-final` adds the updated #309 page and #307's test. Those pull
requests had not merged into upstream `main` when this page was updated (4 Dec 2026); merging them is the
upstream maintainer's call. #313 is not one of them: it does not exist as a pull request or an issue upstream.

| PR | Branch | What it does |
|---|---|---|
| [#307](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/307) | `rocm-attention-default` | `spark/comfy.sh` defaults to `--use-pytorch-cross-attention` when the venv's torch is a ROCm build |
| [#308](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/308) | `rocm-gpu-labels` | The machine banner names the AMD GPU and reports the engine as ROCm |
| [#309](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/309) | `rocm-docs` | Shorter measured-times page, `docs/rocm-linux.md` |
| [#310](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/310) | `rocm-music-label` | Music tab label and the measured 9.4× rate on ROCm |
| [#311](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/311) | `rocm-memory-guard-pr` | Memory guard: do not treat a weight-load's fast drop in free memory as the machine running out |
| [#312](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/312) | `rocm-voice-pr` | Fish Audio Drama 3 on ROCm (stacked on #310) |
| [#314](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/314) | `rocm-qwen-vision-conv-pr` | Qwen vision patch embedding as a matmul, not MIOpen's Conv3d (avoids a SIGSEGV) |
| [#315](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/315) | `rocm-comfy-log-keep-pr` | Keep ComfyUI's log across restarts, and copy it aside at a crash |
| [#316](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/316) | `rocm-engine-label-pr` | Job logs name the engine `rocm` on a ROCm torch |
| [#317](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/317) | `rocm-voice-stall-pr` | Voice: keep the draws a stall replaced, in `rejected/` beside the take |
| [#318](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/318) | `rocm-draft-darkness-pr` | Keep FastH3's sparse attention at every size (dark 480p drafts) |
| [#319](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/319) | `rocm-guard-log-label-pr` | Label a memory-guard stop's log as `comfy-guard`, not `comfy-crash` |
| [#320](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/320) | `rocm-memory-rate-confirm-pr` | Hold a rate-of-fall stop until it has lasted 0.5 s |

[#312](https://github.com/Keys-Wasserman/Imagination-Studio-by-keys-Wasserman/pull/312) should be merged after
#310. A shorter companion to this recipe is
[docs/rocm-linux.md](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/blob/rocm-docs/docs/rocm-linux.md)
on the `rocm-docs` branch (#309); that page is not on `main` yet.

## Tested machine

| | |
|---|---|
| Computer | ASUS ROG Flow Z13 (GZ302EA), firmware GZ302EA.311 (1 Aug 2025) |
| APU | AMD Ryzen AI Max+ 395 with Radeon 8060S (Strix Halo, `gfx1151`), unified memory |
| Memory | 128 GB specified; the OS saw 121.5 GB. The kernel's GPU-visible pool (GTT) was 96 GiB (`amdgpu.gttsize=98304`). The firmware's VRAM carve-out was 4 GiB (`mem_info_vram_total` 4294967296); FastH3 and Drama 3 live in GTT. TODO: the name of the firmware setting that sets the carve-out was not read (it needs the firmware setup screen); 4 GiB worked and nothing here needed more. |
| OS | Arch-based Linux (Omarchy 4.5.0), kernel 7.2.15-4-omarchy, linux-firmware 20260916-1, x86_64 |
| Kernel command line (memory) | `amdgpu.gttsize=98304 ttm.pages_limit=25165824` (and `zswap.enabled=0`, which was there for other reasons and is not needed by the Studio) |
| ROCm | 7.2.4 in `/opt/rocm` (`/opt/rocm/.info/version`) |
| Python and torch | Python 3.12.16 in the Studio venv (the system's Python was 3.14 and is not used). PyTorch 2.14.1+rocm7.2, torchvision 0.29.1+rocm7.2, torchaudio 2.11.0+rocm7.2, HIP 7.2.53211, triton 3.8.0, transformers 5.24.1 |
| ComfyUI | the commit the CUDA installer pins, `b9b290e43f1eb379946dfeb013faf9bbefa1a618` (leave it there: the later MiniMax-H3-Image pin is a Mac path and was not used) |
| Studio | 4.5.0, serving `http://127.0.0.1:7870`, with ComfyUI started on demand at `http://127.0.0.1:8190` |

The account that runs the Studio had no passwordless `sudo`. Steps that need root are marked **(needs root)** and
were already done on the tested machine; this recipe does not perform them.

## Prerequisites

### ROCm 7.2.x **(needs root to install or upgrade)**

The tested machine already had ROCm 7.2.4. Installing or upgrading the driver is not covered here; use AMD's
current ROCm 7.2 documentation for your distribution. After it is installed, as your own user:

```bash
cat /opt/rocm/.info/version          # 7.2.4 on the tested machine
which rocminfo                       # typically /opt/rocm/bin/rocminfo
rocminfo | grep -E 'Marketing Name|Name:.*gfx'
```

You should see the Radeon 8060S and `gfx1151`. `torch` later reports the same GPU through `torch.cuda`, which is
the HIP device on a ROCm build.

The user that runs the Studio was in the `video` and `render` groups. Confirm you can read the compute device:

```bash
ls -l /dev/kfd /dev/dri/renderD*
```

### GTT size **(needs root to change)**

FastH3 held about 70 to 77 GB of GPU-visible memory. Two kernel parameters were already on the tested
machine's command line: `amdgpu.gttsize=98304` (96 GiB of GTT) and `ttm.pages_limit=25165824` (the memory
manager's page limit, 25,165,824 pages of 4 KiB = 96 GiB, so it does not cap GTT below that). Check, without root
(`/sys/module/amdgpu/parameters/gttsize` was not readable by a normal user on the tested machine):

```bash
tr ' ' '\n' < /proc/cmdline | grep -E 'gttsize|pages_limit'   # amdgpu.gttsize=98304, ttm.pages_limit=25165824
cat /sys/module/ttm/parameters/pages_limit                    # 25165824
cat /sys/class/drm/card*/device/mem_info_gtt_total            # 103079215104 (96 GiB, in bytes)
```

If either is missing or GTT is smaller, ask an administrator to add
`amdgpu.gttsize=98304 ttm.pages_limit=25165824` to the bootloader and reboot. This recipe cannot do that without
root. `scripts/verify-rocm-recipe.sh` (section 6) checks all three.

### Tools, disk, and what not to run

You need `git`, `ffmpeg` and [`uv`](https://docs.astral.sh/uv/), all as your own user. The tested machine had
git 2.56.0, ffmpeg n9.0.2 and uv 0.13.10. The system's Python may be newer than 3.12; `uv` will fetch 3.12 for
the venv.

Disk, measured on the tested machine:

| Tree | Measured size | Default path |
|---|---|---|
| Prefix (venv + ComfyUI checkout) | 17 GB | `~/.local/opt/tensorfold-studio` |
| FastH3 + Qwen-Image 2.1 Turbo + MiniMax Music 3 | 112.4 GB | `~/spark-studio-models` |
| Fish Audio Drama 3 | 38.7 GB | `~/models/drama-3` |
| **Total of those** | **about 168 GB** | |

Leave headroom for caches and renders. Plan for roughly 200 GB free. Do **not** run `oneshot-setup.sh` or
`oneshot-setup-spark.sh` on this machine: they install the CUDA 13 build of PyTorch.

Read each model's licence on its Hugging Face page before you download. Qwen-Image 2.1 Turbo is under the Qwen
Research License (non-commercial). FastH3 is under the MiniMax H3 Community License (territory limits). Music 3
and Drama 3 have their own community licences in the repositories; the Studio also reports Music 3's terms at
`GET /api/music/state`.

## 1. Clone the Studio

Until the open pull requests merge into upstream `main`, use this fork and check out the
recommended build, `rocm-final` at `869b450`. That branch already contains #307–#312 and
#314–#320. (`rocm-round3` at `76a653d` is the same code and is the rollback; an earlier version of this
recipe merged #307–#312 by hand off `main`.) After the pull requests merge upstream, `git clone` of
`Keys-Wasserman/Imagination-Studio-by-keys-Wasserman` and `git checkout main` is enough.

```bash
git clone https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman.git ~/imagination-studio
cd ~/imagination-studio
git checkout rocm-final
# 869b450 — Merge #318 (rocm-draft-darkness-pr @ aaaf127) into rocm-final
```

To pin it: `git checkout 869b450`. The earlier tested build is `git checkout rocm-round3` (`76a653d`). Do not
force-push.

Export the same paths the service uses (the tested unit file used these values):

```bash
export PREFIX="$HOME/.local/opt/tensorfold-studio"
export SPARK_MODELS="$HOME/spark-studio-models"
export STUDIO_HOME="$HOME/ImaginationStudio"
mkdir -p "$PREFIX" "$SPARK_MODELS" "$STUDIO_HOME"
```

## 2. Python 3.12 and the ROCm build of PyTorch

The constraints file stops later installs (ComfyUI's requirements, and so on) from replacing the ROCm wheel with
a CPU or CUDA build.

```bash
uv venv "$PREFIX/venv" --python 3.12 --seed
printf 'torch==2.14.1+rocm7.2\ntorchvision==0.29.1+rocm7.2\n' > "$PREFIX/rocm-constraints.txt"
pipi() { uv pip install --python "$PREFIX/venv/bin/python" \
  --index-url https://download.pytorch.org/whl/rocm7.2 \
  --extra-index-url https://pypi.org/simple \
  --index-strategy unsafe-best-match \
  -c "$PREFIX/rocm-constraints.txt" "$@"; }
pipi torch==2.14.1 torchvision==0.29.1 torchaudio==2.11.0
```

The tested venv resolved those pins to `2.14.1+rocm7.2`, `0.29.1+rocm7.2` and `2.11.0+rocm7.2`. Check:

```bash
"$PREFIX/venv/bin/python" -c 'import torch; print(torch.__version__, torch.version.hip, torch.cuda.get_device_name(0))'
```

That must print a `+rocm` version, a HIP version (7.2.53211 on the tested machine) and `AMD Radeon 8060S`. If
`torch.version.hip` is `None`, stop: you have a CUDA or CPU wheel.

## 3. ComfyUI at the pinned commit

```bash
git clone https://github.com/comfyanonymous/ComfyUI "$PREFIX/ComfyUI"
git -C "$PREFIX/ComfyUI" checkout b9b290e43f1eb379946dfeb013faf9bbefa1a618
pipi -r "$PREFIX/ComfyUI/requirements.txt" huggingface_hub==1.33.0 fastapi==0.142.2 uvicorn==0.54.0 \
  python-multipart==0.0.32 pillow==12.3.0
pipi faster-whisper==1.2.1 cryptography pywebpush transformers==5.24.1
```

`transformers==5.24.1` is what the Drama 3 engine imported on the tested machine (ComfyUI's file only asks for
`transformers>=4.50.3`). `faster-whisper` is the Studio's word check; `cryptography` and `pywebpush` are for
phone notifications and can be omitted if you do not use those. After this, the tested venv also had
comfy-kitchen 0.2.39 and comfy-aimdo 0.5.6, pulled in by ComfyUI's requirements, and triton 3.8.0, pulled in by
the ROCm torch wheel. The ComfyUI checkout itself was about 190 MB; the 17 GB is almost all the venv.

Do not move ComfyUI to the later MiniMax-H3-Image pin (`02457b8c`). That path is documented for Mac installs and
was not used here.

Write `$PREFIX/ComfyUI/extra_model_paths.yaml` so ComfyUI finds the models under `$SPARK_MODELS`. This is the
block `oneshot-setup-cuda.sh` writes, with `base_path` set to your models directory:

```bash
cat > "$PREFIX/ComfyUI/extra_model_paths.yaml" <<YAML
studio:
  base_path: $SPARK_MODELS
  diffusion_models: |
    FastH3-Comfy/diffusion_models
    Qwen-Image-2.1-Comfy/diffusion_models
    MiniMax-H3-Comfy/diffusion_models
    FLUX3-K-Comfy/diffusion_models
    MOSS-Image-Comfy/diffusion_models
    MiniMax-H3-Image-Comfy/diffusion_models
    MiniMax-Music3-Comfy/diffusion_models
  text_encoders: |
    FastH3-Comfy/text_encoders
    Qwen-Image-2.1-Comfy/text_encoders
    FLUX3-K-Comfy/text_encoders
    MOSS-Image-Comfy/text_encoders
    MiniMax-H3-Image-Comfy/text_encoders
    MiniMax-Music3-Comfy/text_encoders
    Sound-Comfy/text_encoders
  vae: |
    FastH3-Comfy/vae
    Qwen-Image-2.1-Comfy/vae
    FLUX3-K-Comfy/vae
    MOSS-Image-Comfy/vae
    MiniMax-H3-Image-Comfy/vae
    MiniMax-Music3-Comfy/vae
  loras: |
    loras
    MiniMax-H3-Comfy/loras
  checkpoints: |
    Workflows-Comfy/checkpoints
    Sound-Comfy/checkpoints
  latent_upscale_models: |
    Workflows-Comfy/latent_upscale_models
  mmaudio: |
    Sound-Comfy/mmaudio
YAML
```

Folders you have not downloaded can stay listed; ComfyUI ignores missing directories. Do not set
`SPARK_COMFY_ARGS`: with a ROCm torch, `spark/comfy.sh` already defaults to `--use-pytorch-cross-attention`
(#307). `--use-ck-attention` is CUDA-only and will not start.

## 4. Model downloads

Use the venv's `hf` (`huggingface_hub` 1.33.0). These repositories were public when the files were fetched.
Read each licence first. If a licence gate appears, accept it in the browser; do not work around it.

Sizes below are bytes on disk on the tested machine, also shown as GiB (1024³). The CUDA installer's "about N GB"
figures are a little higher and are noted where they differ.

### Qwen-Image 2.1 Turbo — pictures — 22.6 GiB

Repository: [`Comfy-Org/Qwen-Image-2.1`](https://huggingface.co/Comfy-Org/Qwen-Image-2.1). Destination:
`$SPARK_MODELS/Qwen-Image-2.1-Comfy`. The 8-step Turbo checkpoint only. The 14.2 GB 40-step full transformer
(`qwen_image_2.1_bf16.safetensors`) was not installed and was not tried.

```bash
"$PREFIX/venv/bin/hf" download Comfy-Org/Qwen-Image-2.1 \
  diffusion_models/qwen_image_2.1_turbo_bf16.safetensors \
  text_encoders/qwen3vl_8b_int8_convrot.safetensors \
  vae/qwen_image_2.1_vae_bf16.safetensors \
  --local-dir "$SPARK_MODELS/Qwen-Image-2.1-Comfy"
```

| File | Bytes | GiB |
|---|---:|---:|
| `diffusion_models/qwen_image_2.1_turbo_bf16.safetensors` | 14,230,280,616 | 13.3 |
| `text_encoders/qwen3vl_8b_int8_convrot.safetensors` | 9,350,798,360 | 8.7 |
| `vae/qwen_image_2.1_vae_bf16.safetensors` | 675,509,688 | 0.6 |
| **Total** | **24,256,588,664** | **22.6** (installer says about 24 GB) |

### FastH3 8-Step V2 — video with sound — 69.5 GiB

Repository: [`FastVideo/FastVideo-FastH3-Comfy`](https://huggingface.co/FastVideo/FastVideo-FastH3-Comfy).
Destination: `$SPARK_MODELS/FastH3-Comfy`.

```bash
"$PREFIX/venv/bin/hf" download FastVideo/FastVideo-FastH3-Comfy \
  diffusion_models/fastvideo_fasth3_8step_v2_pruned_bf16.safetensors \
  text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors \
  vae/minimax_h3_video_vae_int8_convrot.safetensors \
  vae/minimax_h3_audio_vae_fp32.safetensors \
  --local-dir "$SPARK_MODELS/FastH3-Comfy"
```

| File | Bytes | GiB |
|---|---:|---:|
| `diffusion_models/fastvideo_fasth3_8step_v2_pruned_bf16.safetensors` | 44,079,246,824 | 41.1 |
| `text_encoders/qwen3vl_32b_minimax_h3_int8_convrot.safetensors` | 27,141,342,152 | 25.3 |
| `vae/minimax_h3_video_vae_int8_convrot.safetensors` | 2,811,065,184 | 2.6 |
| `vae/minimax_h3_audio_vae_fp32.safetensors` | 605,254,808 | 0.6 |
| **Total** | **74,636,908,968** | **69.5** (installer says about 75 GB) |

### MiniMax Music 3 — the Music tab — 20.3 GiB

Repository: [`Comfy-Org/MiniMax-Music-3`](https://huggingface.co/Comfy-Org/MiniMax-Music-3). Destination:
`$SPARK_MODELS/MiniMax-Music3-Comfy`. The pinned ComfyUI already has `comfy_extras/nodes_minimax_music.py`.

```bash
"$PREFIX/venv/bin/hf" download Comfy-Org/MiniMax-Music-3 \
  diffusion_models/minimax_music3_dit_fp16.safetensors \
  text_encoders/minimax_music3_text_encoder_pruned_bf16.safetensors \
  vae/minimax_music3_dav.safetensors \
  --local-dir "$SPARK_MODELS/MiniMax-Music3-Comfy"
```

| File | Bytes | GiB |
|---|---:|---:|
| `diffusion_models/minimax_music3_dit_fp16.safetensors` | 4,914,197,682 | 4.6 |
| `text_encoders/minimax_music3_text_encoder_pruned_bf16.safetensors` | 16,706,629,398 | 15.6 |
| `vae/minimax_music3_dav.safetensors` | 216,696,128 | 0.2 |
| **Total** | **21,837,523,208** | **20.3** |

### Fish Audio Drama 3 — the Voice tab — 38.7 GiB

Repository: [`fishaudio/drama-3`](https://huggingface.co/fishaudio/drama-3). Destination: `~/models/drama-3`,
which is the Studio's default for `DRAMA3_CUDA_MODEL`. The ROCm engine (#312) loads `codec.pth` from that
folder itself; do not run the CUDA voice builder (`scripts/setup-voice.sh` / `spark/build-drama3.sh`).

```bash
mkdir -p "$HOME/models"
"$PREFIX/venv/bin/hf" download fishaudio/drama-3 --local-dir "$HOME/models/drama-3"
```

The checkpoint is eight shards, `model.safetensors.index.json`, `config.json`, the tokenizer files, and
`codec.pth` (1,871,099,728 bytes, 1.7 GiB). The tree measured 41,502,600,520 bytes (38.7 GiB). There should be
no `.incomplete` files. On first run the engine may write helper sources under `$PREFIX/drama3-rocm/codec-src`.

## 5. systemd user service on 127.0.0.1:7870

The tested unit is a user service (no root). It matches this file, with the clone at `~/imagination-studio`.
If you cloned somewhere else, change `WorkingDirectory` and `ExecStart` to match.

```ini
# ~/.config/systemd/user/imagination-studio.service
[Unit]
Description=Imagination Studio by keys+Wasserman (AMD/ROCm; web UI on 127.0.0.1:7870, ComfyUI on demand at 127.0.0.1:8190)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=%h/imagination-studio
Environment=PREFIX=%h/.local/opt/tensorfold-studio
Environment=SPARK_MODELS=%h/spark-studio-models
Environment=STUDIO_HOME=%h/ImaginationStudio
Environment=HOST=127.0.0.1
Environment=PORT=7870
Environment=PATH=/usr/local/bin:/usr/bin:/opt/rocm/bin
ExecStart=%h/.local/opt/tensorfold-studio/venv/bin/python %h/imagination-studio/app/server.py
ExecStopPost=-/bin/bash %h/imagination-studio/spark/comfy.sh stop
Restart=on-failure
RestartSec=10
TimeoutStopSec=60

[Install]
WantedBy=default.target
```

If another service on the same machine holds the GPU or port 8190, add a `Conflicts=` line so they cannot run at
the same time. The tested unit's `PATH` also included a user Node install, used by the Graphics tab, which was
not part of this verification; the features below do not need Node.

```bash
systemctl --user daemon-reload
systemctl --user enable --now imagination-studio.service
systemctl --user is-active imagination-studio.service    # active
```

`loginctl enable-linger "$USER"` keeps the user service after logout. That may need root; the tested machine
already had linger on. After a code change, restart only this unit:

```bash
systemctl --user restart imagination-studio.service
```

`ExecStopPost` stops ComfyUI so a shutdown frees the models. You can also run `bash spark/comfy.sh stop` by
hand. ComfyUI is started on demand at `127.0.0.1:8190` by the first picture, video or music job.

## 6. Check that it is up

```bash
curl -s http://127.0.0.1:7870/api/state | python3 -c \
  'import json,sys; d=json.load(sys.stdin); print(d.get("platform_label"), d.get("engine"), d.get("version"))'
curl -s http://127.0.0.1:7870/api/voice/state | python3 -c \
  'import json,sys; d=json.load(sys.stdin); print(d["backend"], d["label"], d["available"])'
curl -s http://127.0.0.1:7870/api/music/state | python3 -c \
  'import json,sys; d=json.load(sys.stdin); print(d["route"], d["label"], d["available"], d.get("rtf"))'
```

On the tested machine, after #307–#312, those printed:

- `ROCM · AMD RADEON 8060S GRAPHICS · H3-ROCM` and `ROCm · ComfyUI` and `4.5.0`
- `rocm` / `PyTorch ROCm · AMD GPU` / `True`
- `comfy` / `ComfyUI · AMD GPU (ROCm)` / `True` / `9.4`

Open `http://127.0.0.1:7870` in a browser on the same machine. The checks below were run through the HTTP API;
they were not repeated in a browser.

### The whole recipe in one read-only check

`scripts/verify-rocm-recipe.sh` (on this fork's `main`) checks every step above without changing anything: ROCm
and `gfx1151`, `/dev/kfd`, the kernel parameters and GTT, the venv's Python and ROCm torch, the constraints
file, the ComfyUI pin and model paths, each model file, the clone and the #307/#314 changes, the user service
and that neither it nor a running ComfyUI has TunableOp, `/api/state`, Voice and Music, the newest finished
clip's log (`engine: rocm`, `sparse attention 0.8`), and the temperatures and free memory now. Each line is PASS,
WARN or FAIL; the exit status is 1 if anything failed. No root, no jobs, no restarts.

```bash
bash scripts/verify-rocm-recipe.sh       # PREFIX, SPARK_MODELS, DRAMA3_CUDA_MODEL, STUDIO_URL, CLONE override the defaults
```

On the tested machine (4 Dec 2026) it printed 32 PASS, 0 FAIL and one WARN on the `rocm-final` build just after
a service restart: no finished clip yet, because the queue starts empty. Run once more after a clip; on the
earlier build, with clips in the queue, the clip-log checks passed too (`engine: rocm`, `sparse attention 0.8`).

## 7. Per-feature verification

Times and temperatures are from the tested machine, through the Studio's queue. In these short runs the GPU edge
peaked at 77 to 87 °C. In a later 60-second production run (41 clips over eight hours, see
[docs/rocm-linux.md](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/blob/rocm-docs/docs/rocm-linux.md)) the edge reached 86 °C and Tctl 95 °C, and an
external runner had to pause or cancel four times at an edge of 85 °C. Free system memory stayed above the
12 GB floor; the lowest was 18.1 GiB (see the memory guard section).

### Pictures (Qwen-Image 2.1 Turbo)

```bash
curl -s http://127.0.0.1:7870/api/jobs -H 'Content-Type: application/json' -d '{
  "kind": "scout",
  "title": "recipe check",
  "params": {
    "prompt": "a yellow kayak on a calm mountain lake at dawn, mist on the water, photograph",
    "count": 1, "width": 1344, "height": 768, "image_model": "qwen", "seed": 31
  }
}'
```

Follow `GET /api/jobs/{id}`. At 1344×768 and 8 steps (the model's default):

| When | Job time | Notes |
|---|---|---|
| Models already loaded | about 31 to 40 s | earlier runs 37 to 40 s; later warm runs about 31 to 32 s (about 3.1 s a step) |
| Including a ComfyUI start | about 49 to 53 s | 53 s was measured after Voice and Music work |

The picture should match the prompt. GPU around 76 to 80 °C; ComfyUI holds on the order of 24 to 30 GB when the
image model is loaded. The 40-step full Qwen checkpoint was not installed.

### Video (FastH3, ComfyUI blocks)

TensorFold's H3 engine (`libtf_h3.so`) is CUDA-only and is not present. The Studio chooses ComfyUI's blocks on
its own (`--engine comfy`). Queue a short clip with `POST /api/jobs` and `"kind": "video"`, FastH3 at 8 steps.
Measured on this machine (seed 43):

| Job | Time | Notes |
|---|---|---|
| 864×480, 2 s (56 frames), first run after a start | 183 s total, 13.3 s a step | |
| 864×480, 5 s (124 frames), dense attention, models loaded | 389 s total, 36.7 s a step | |
| 864×480, 5 s, sparse attention 0.8, first run after a start | 370 s total, 35.8 s a step | about 3% quicker; a different but equally clean clip |
| 1344×768, 3 s (73 frames), sparse attention 0.8, first run after a start | 480 s total, 53.0 s a step | |

The same 864×480, 5 s clip is estimated at 118 s on a DGX Spark's ComfyUI blocks and 73 s on its TensorFold
engine (the Studio's own figures). So on this APU, video took about three times as long as a Spark's ComfyUI
blocks, and five times as long as its TensorFold engine. A clip held about 70 to 77 GB of GPU-visible memory.
Sparse attention (`BlockSparseAttention`) runs through comfy-kitchen's `hip` backend and is already turned on
by the Studio at 700,000 pixels and above.

### Music (MiniMax Music 3)

```bash
curl -s http://127.0.0.1:7870/api/music/takes -H 'Content-Type: application/json' -d '{
  "title": "recipe check",
  "caption": "warm acoustic folk, fingerpicked guitar, soft male vocal",
  "lyrics": "[Verse]\nMorning on the harbour wall",
  "seconds": 20, "seed": 9
}'
```

Default sampling is 30 steps, `dit_cfg` 1.7, `ar_cfg` 1.5, `top_k` 50. The route is ComfyUI (`rtf` 9.4).
Measured:

| Ask | Audio | Job time | RTF |
|---|---|---|---|
| 12 s line | 12 s | 106.5 s | 8.9 |
| 20 s instrumental | 20.0 s | 180.5 s | 9.0 |
| 20 s song with lyrics, weights already in the page cache (after #311) | 20.0 s | 199 s | 9.7 |
| 45 s song with `[Verse]` / `[Chorus]` | 43.8 s (ended itself) | 410.6 s | 9.4 |

Peak GPU-visible memory about 30 to 31 GB; GPU 82 to 87 °C. Without #311, a load from a warm page cache twice
stopped the job in about ten seconds while 90 GB was still free; see [The memory guard](#the-memory-guard-311).
The Studio's Whisper check on a 20 s lyric take scored 86 (19 of 22 words). YuE2 was not tried.

### Voice (Fish Audio Drama 3, ROCm engine)

```bash
curl -s http://127.0.0.1:7870/api/voice/takes -H 'Content-Type: application/json' -d '{
  "title": "recipe check",
  "seed": 11,
  "text": "[a calm, low female narrator in her forties, unhurried, warm and slightly husky, close to the microphone] The storm had passed by morning. Along the harbour wall, fishermen untangled their nets while gulls argued over the scraps, and the old ferry, patient as ever, waited for the tide to turn."
}'
```

The Voice tab should show "PyTorch ROCm · AMD GPU". A reference clip for cloning needs the consent box (the API
field `"consent": true`) and `ref_text`. Use only a clip you generated yourself. Measured through
`POST /api/voice/takes`:

| Take | Audio | Job wall | Engine | Load | RTF | Peak in torch | GPU |
|---|---|---|---|---|---|---|---|
| Narrator, described voice, first load after a start | 15.7 s | 48 s | 19 s | 24 s | 1.21 | 41 GB | 77 °C |
| Clone of that take as the reference | 16.1 s | 46 s | 21.6 s | 20 s | 1.35 | 41.0 GB | 77 °C |
| Engine already loaded | 10.3 s | 20 s (includes a brief thermal wait) | 12.8 s | — | 1.24 | 39.9 GB | 81 °C |
| Another short line, first load after a restart | 7.3 s | 39 s | 10.2 s | 23 s | 1.39 | 39.35 GB | 78 °C |

Decode ran at about 21.8 frames a second (real time is 21.5). The Studio's Whisper check heard every word of
those four takes (score 100). Levels were about −21 to −13 dBFS, not silence or noise. The weights occupy
37.9 GB on the device (the FP8 experts are 30 GB of that). The very first process start compiles the kernels
and took about 75 s; later loads are 20 to 30 s. Each part's PCM is written when the part is done, so live
playback has nothing to play until then.

## The memory guard (#311)

`spark/memory_guard.py` watches MemAvailable next to ComfyUI and stops the render under a floor of one tenth of
the machine (12,440 MB here, never under 8 GB). It also stops the render if available memory is falling so fast
that it would be under a third of the floor within a second, extrapolated from the last 0.25 s.

That rate rule, by itself, treats a model loading its weights from a warm page cache as the machine running
out: 22 GB leaving MemAvailable in 0.25 s looks like "90 GB a second". On this machine a MiniMax Music 3 job
was stopped twice in about ten seconds with about 90 GB still free, seven times the floor.

#311 keeps the absolute floor, the stall rule, the page-cache release, the poll (50 ms) and the window
unchanged. The rate rule now applies only when available memory is under four floors (`RATE_MARGIN = 4`, about
50 GB here). The same `verdict()` is used on Spark and CUDA and by LoRA training, on purpose: a unified-memory
weight load looks the same there. After #311, the 20 s Music 3 take with the weights still in the page cache
completed in 199 s, MemAvailable never went under 68.9 GB, and the guard only released page cache in the usual
way (it did not kill the process).

#320, which is in `rocm-round3`, additionally holds a rate-rule stop until it has stayed true for 0.5 s, so a
brief drop during a load is not enough to kill the job. The absolute floor still stops immediately.

**The lowest point seen, and why.** In the 60-second production run, MemAvailable fell once to 18.1 GiB
(19,011,684 kB at 2:28 PM ET on 4 Dec), still above the floor. That job was the first video after a Music 3 job
had been cancelled for heat: the same ComfyUI process still held the music models (a 15.9 GB text encoder among
them) when FastH3 loaded, and ComfyUI's log shows both loads with no restart between. The dip came at the end of
the prompt; the Studio then released ComfyUI (`released module=comfy`, 15,335 MB available). No other program
was involved. Running `bash spark/comfy.sh stop` between a music batch and a video batch avoids it.

See also [docs/memory-guard.md](memory-guard.md).

## Known gaps

- **Heat sets the pace.** On the Dust Run slate, Tctl reached about 95 °C and GPU edge 85 °C more than once; in
  the 60-second production run, edge reached 86 °C, Tctl was at or over 90 °C for about 8 minutes, and Music 3
  plateaued at 83–84 °C edge. An external runner that cancels a job when edge is at or above 85 °C throws away
  in-progress work. The Studio's own pre-start wait reads the hottest ACPI zone: on this machine that is
  `acpitz` (`thermal_zone1`), which follows the CPU's Tctl within about 2 °C (trip points 100 °C passive,
  120 °C critical), not the GPU. Without `nvidia-smi` the Studio has no GPU reading and no live stop. The fork
  branch [`rocm-amd-thermal`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/tree/rocm-amd-thermal) reads the amdgpu edge sensor for both (not upstream yet).
- **GPU ring timeout once.** On 3 Dec at 11:34 PM ET, after a day of renders, the kernel logged an amdgpu
  `ring gfx_0.0.0` timeout in the desktop compositor, not in the Studio. The machine recovered without a reboot.
  No amdgpu errors were logged during the production run on 4 Dec. Watch `journalctl -k | grep amdgpu`.
- **Slower than a DGX Spark.** On the same Dust Run slate, keepers were about 4.5× slower, music about 2.6×,
  stills about 3.7×. In the 60-second production run, keepers were 4.6× slower (13,135 s vs 2,844 s), drafts
  4.1× (3,612 s vs 878 s) and music about 4.5× (380 s vs 84 s for a 40 s take); the Spark used its TensorFold
  engine. The same seed does not give the same picture across the two machines.
- **Do not enable PyTorch TunableOp** (`PYTORCH_TUNABLEOP_ENABLED`). A same-seed draft was about 8% faster in
  job time, but the picture was not visually equivalent (PSNR about 18 dB versus the untuned take).
- **Music length can still differ from the Spark** on the same seed: this path uses ComfyUI (DiT fp16), the
  Spark uses TensorFold Music 3 (int8). That is not a one-line fix in this recipe.
- **MiniMax-H3-Image is a Mac-only path here.** It needs a newer ComfyUI pin (`02457b8c`). This install stays
  on `b9b290e4`. That model was not downloaded.
- **Three pre-existing test failures, all Windows-only.** `tests/test_windows_runtime.py::test_native_discovery_uses_runtime_image_inventory_and_powershell`,
  `test_native_discovery_never_starts_posix_scan_or_installer` and
  `tests/test_windows_install.py::test_dependency_probe_reads_metadata_without_importing_gpu_libraries` fail on
  Linux. They fail the same way on `rocm-round3` (`76a653d`). On `rocm-final` (`869b450`) the rest of the suite
  was 2,557 passed, 97 skipped (4 Dec 2026).
- **No TensorFold H3 or Music 3 CUDA binary.** Video and music go through ComfyUI. There is no HIP build of
  `libtf_h3.so`.
- **Voice is not real-time to the first sample.** A part plays only when it has finished. Prefill still uses
  transformers' slower fallbacks (about 2 s for a short line). The engine has no word check of its own; the
  app's Whisper check does that afterwards. Clone takes were checked for words, not for likeness to the
  reference.
- **Long videos were run only with the Segment fixes.** A 16 s take as two 8 s parts (864×480, FastH3 4 passes,
  Segment headings in the prompt) rendered on ROCm with the commits on this fork's
  [`fix/long-video-segment-beats`](https://github.com/smfworks/Imagination-Studio-by-keys-Wasserman/tree/fix/long-video-segment-beats)
  branch (not upstream yet): 356 s and 368 s per part, 725 s in all; part 2 opened on part 1's last frame, and the
  joined file was 383 frames (16.0 s) with sound. The GPU edge peaked at 84 °C. Upstream `main`'s long video was
  not run here.
- **The Qwen-Image 2.1 40-step full checkpoint, YuE2, SFX/Foley, LoRAs, reference-picture video (`--ref2va`),
  the video upscaler, SAM and the Nemotron Bolt brain were not tried on ROCm.**
- **Not browser-tested.** The figures above are from the HTTP API on this one machine. No NVIDIA card, no
  other AMD GPU, and no Windows ROCm path were run for this recipe.
- **Drama 3's licence naming.** The checkpoint has its own `LICENSE`; the Studio's credit text is "Built with
  Fish Audio". They were not reconciled here.

The earlier "engine: cuda in the job log" gap is fixed in #316 / `rocm-round3`: job logs now say `engine: rocm`
on a ROCm torch. `/api/state` already reported `ROCm · ComfyUI` after #308.

## Troubleshooting

| Symptom | What to check |
|---|---|
| `torch.version.hip` is `None`, or a later `pip` install "fixed" torch to a CUDA or CPU wheel | Recreate the venv, keep `$PREFIX/rocm-constraints.txt` on every `uv pip install`, and do not run the CUDA oneshot scripts. |
| ComfyUI fails to start and the log mentions `--use-ck-attention` | You are missing #307, or `SPARK_COMFY_ARGS` forces the CUDA kernel. Unset it. |
| `GET /api/voice/state` is not `available`, or the backend is `cuda` | Confirm #312 is on the tree, Linux, a ROCm torch in `$PREFIX/venv`, and `~/models/drama-3/config.json` plus `codec.pth` and `model.safetensors.index.json` exist. `DRAMA3_CUDA_BIN` forces the CUDA backend; leave it unset. |
| A Music 3 job dies in a few seconds with "falling by … MB a second" while tens of GB are still free | You are missing #311. The absolute floor is doing its job if MemAvailable is actually under about 12 GB. |
| First Voice take sits for about a minute with no audio | The first process start compiles the kernels (about 75 s once). Later loads are 20 to 30 s. Live playback waits until a part is finished. |
| Codec decode seems to hang for a minute or two | On this GPU, MIOpen's solver search made the DAC codec take about 100 s. The #312 engine turns that off for the codec (0.4 s for 104 frames). Use that engine, not a raw transformers loop. |
| Out of GPU memory on a FastH3 clip | Check GTT is 96 GiB. A 5 s 864×480 clip held 70 to 77 GB. Stop other GPU users (`bash spark/comfy.sh stop` only stops ComfyUI; the Studio unloads Voice when a picture or video job starts). |
| `GET /api/state` is unreachable | `systemctl --user status imagination-studio.service` and the journal (`journalctl --user -u imagination-studio.service`). Confirm port 7870 is free and `HOST=127.0.0.1`. |
| ComfyUI cannot see the models | `$PREFIX/ComfyUI/extra_model_paths.yaml` `base_path` must be your `$SPARK_MODELS`, and the file names above must sit in those subfolders. |
| User service dies after logout | Linger is off. `loginctl enable-linger "$USER"` may need root. |

## Rollback

Nothing in this recipe deletes files. To go back:

1. `systemctl --user stop imagination-studio.service` (this also runs `spark/comfy.sh stop`).
2. In `~/imagination-studio`, check out the revision you started from: `git checkout rocm-round3` (`76a653d`,
   the build tested before `rocm-final`), `git checkout rocm-round2` (`8336322`, the round-2 build), or
   `git checkout main` for upstream without the ROCm changes. Do not force-push.
3. If you edited the user unit, restore the previous file and run `systemctl --user daemon-reload`.
4. `systemctl --user start imagination-studio.service` only if you still want the Studio.

The venv, ComfyUI checkout and model trees are outside the git clone. Remove them only if you intend to; this
recipe does not.
