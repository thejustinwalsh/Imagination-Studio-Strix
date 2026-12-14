#!/bin/bash
# The Imagination Studio container's entrypoint for AMD Strix Halo (ROCm).
# Installed as /usr/local/bin/imagination-studio. The base image's CMD
# (/bin/bash, which Distrobox relies on) is kept; this is the explicit Studio
# command scripts/strix-container-run.sh passes.
#
#   imagination-studio                 # seed /data, configure, run the Studio
#   imagination-studio --prepare-only  # seed and configure, do not run (smoke/tests)
#
# Environment (defaults from the image's ENV; the run helper and the operator can
# override each):
#   PREFIX (default /data/prefix: venv link, seeded ComfyUI, logs, caches)
#   SPARK_MODELS (/data/models), STUDIO_HOME (/data/studio), HF_HOME (/data/hf-cache)
#   HOST (0.0.0.0), PORT (7870)
#
# What it preserves, per docs/strix-halo-container-handoff.md:
#   - the inherited GPU-enabled PyTorch (/opt/venv is linked, never replaced),
#   - Studio-owned scheduling and the ComfyUI lifecycle (spark/comfy.sh is the
#     only manager; nothing here starts a second ComfyUI),
#   - the memory guards (spark/memory_guard.py stands beside ComfyUI whenever
#     spark/comfy.sh starts it; /data/prefix and the mounts are the guard's
#     state),
#   - the access key, memory admission and runtime floors (app/access.py and the
#     queue run unchanged; the key lives in the persistent STUDIO_HOME mount),
#   - the ROCm settings the base image's login shell would source from
#     /etc/profile.d/01-rocm-envs.sh, which a non-login entrypoint must set
#     deliberately. PyTorch TunableOp is never enabled (it changes the picture).
set -euo pipefail

PREFIX="${PREFIX:-/data/prefix}"
SPARK_MODELS="${SPARK_MODELS:-/data/models}"
STUDIO_HOME="${STUDIO_HOME:-/data/studio}"
HF_HOME="${HF_HOME:-/data/hf-cache}"
export PREFIX SPARK_MODELS STUDIO_HOME HF_HOME
export HOST="${HOST:-0.0.0.0}"
export PORT="${PORT:-7870}"

STUDIO_DIR="${STUDIO_DIR:-/opt/studio}"
SEED_DIR="${STUDIO_SEED:-/opt/studio-seed}"

# The ROCm settings from the base image's /etc/profile.d/01-rocm-envs.sh (a login
# shell sources them; this entrypoint is not one). AOTriton for torch, and the
# hipBLASLt preference the gfx1151 performance notes ask for. TunableOp stays off.
export TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1
export TORCH_BLAS_PREFER_HIPBLASLT=1

# Caches and compile state stay under PREFIX (a persistent mount): triton's JIT
# cache, torch's hub cache, matplotlib's config.
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$PREFIX/cache}"
export TRITON_CACHE_DIR="${TRITON_CACHE_DIR:-$PREFIX/cache/triton}"
export MPLCONFIGDIR="${MPLCONFIGDIR:-$PREFIX/config/matplotlib}"

# Voice (Fish Audio Drama 3) looks in ~/models/drama-3 by default; in the
# container the models live on the models mount. An explicit setting wins.
export DRAMA3_CUDA_MODEL="${DRAMA3_CUDA_MODEL:-$SPARK_MODELS/drama-3}"

say() { echo "[strix] $*"; }

for DIR in "$PREFIX" "$SPARK_MODELS" "$STUDIO_HOME" "$HF_HOME" "$XDG_CACHE_HOME"; do
  if ! mkdir -p "$DIR" 2>/dev/null || [ ! -w "$DIR" ]; then
    say "cannot use $DIR: not writable. With rootless Podman the bind mount must be owned by the user running the container (scripts/strix-container-run.sh creates it)."
    exit 1
  fi
done

# The inherited GPU environment: linked, never replaced or reinstalled into.
if [ ! -e "$PREFIX/venv" ]; then
  ln -s /opt/venv "$PREFIX/venv"
fi
if [ ! -x "$PREFIX/venv/bin/python" ]; then
  say "no python at $PREFIX/venv/bin/python: the base image's venv is missing"
  exit 1
fi

# The Studio-managed ComfyUI: seeded from the image's pinned checkout on first
# run, kept across restarts, refreshed when a new image changes the pin (user
# data, renders and custom nodes are preserved). The base image's own
# /opt/ComfyUI is left alone: the Studio queue manages this instance only.
PIN_SEED="$(cat "$SEED_DIR/COMFYUI_PIN" 2>/dev/null || echo unknown)"
PIN_KEPT="$(cat "$PREFIX/COMFYUI_PIN" 2>/dev/null || echo none)"
if [ ! -f "$PREFIX/ComfyUI/main.py" ]; then
  say "seeding $PREFIX/ComfyUI from the image (pin $PIN_SEED)"
  rm -rf "$PREFIX/ComfyUI.tmp"
  cp -a "$SEED_DIR/ComfyUI" "$PREFIX/ComfyUI.tmp"
  mv "$PREFIX/ComfyUI.tmp" "$PREFIX/ComfyUI"
  printf '%s\n' "$PIN_SEED" > "$PREFIX/COMFYUI_PIN"
elif [ "$PIN_KEPT" != "$PIN_SEED" ]; then
  say "updating $PREFIX/ComfyUI to the image's pin $PIN_SEED (was $PIN_KEPT)"
  rsync -a --delete \
    --exclude user/ --exclude output/ --exclude custom_nodes/ --exclude extra_model_paths.yaml \
    "$SEED_DIR/ComfyUI/" "$PREFIX/ComfyUI/"
  printf '%s\n' "$PIN_SEED" > "$PREFIX/COMFYUI_PIN"
fi

# Link the image's optional node packs into fresh and existing prefixes.
# A locally installed override is kept.
for node in "$SEED_DIR"/extra-nodes/*; do
  [ -d "$node" ] || continue
  dest="$PREFIX/ComfyUI/custom_nodes/${node##*/}"
  if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
    mkdir -p "$PREFIX/ComfyUI/custom_nodes"
    ln -s "$node" "$dest"
  fi
done

# Some upstream names differ from the names Studio checks. Keep the host
# downloads in their original layout and expose the expected names in place.
link_model() {
  local source="$SPARK_MODELS/$1" dest="$SPARK_MODELS/$2"
  if [ -s "$source" ] && [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
    mkdir -p "$(dirname "$dest")"
    ln -sr "$source" "$dest"
  fi
}
link_model Sound-Comfy/stable-audio-open-1.0/model.safetensors Sound-Comfy/checkpoints/stable_audio_open_1.0.safetensors
link_model Sound-Comfy/stable-audio-open-1.0/text_encoder/model.safetensors Sound-Comfy/text_encoders/stable_audio_open_t5_base.safetensors
link_model Workflows-Comfy/minimax_h3_latent_upscaler_3d_conv_v1/minimax_h3_latent_upscaler_3d_conv_v1_bf16.safetensors \
  Workflows-Comfy/latent_upscale_models/minimax_h3_latent_upscaler_3d_bf16.safetensors
link_model Action-LoRAs/production/video-upscaler/lora/h3upscale_v2_x2.safetensors \
  Action-LoRAs/production/video-upscaler/h3upscale_v2_x2.safetensors

# ComfyUI finds the models under SPARK_MODELS: the block docs/rocm-setup-recipe.md
# section 3 writes, rewritten at every start so a moved models mount is picked up.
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

if [ "${1:-}" = "--prepare-only" ]; then
  say "prepared $PREFIX (ComfyUI pin $PIN_SEED, models at $SPARK_MODELS)"
  exit 0
fi

if ! timeout -k 5 20 bash "$STUDIO_DIR/scripts/setup-motion.sh" --models-only --verify > "$PREFIX/motion-bootstrap.log" 2>&1; then
  if ! timeout -k 5 70 bash "$STUDIO_DIR/scripts/setup-motion.sh" --models-only >> "$PREFIX/motion-bootstrap.log" 2>&1; then
    say "Motion Previs model setup is incomplete; see $PREFIX/motion-bootstrap.log."
  fi
fi

# shellcheck source=container/agent-env.sh
. "$STUDIO_DIR/container/agent-env.sh"
if ! timeout -k 5 120 imagination-studio-agent bootstrap > "$PREFIX/agent-bootstrap.log" 2>&1; then
  say "Agent setup did not finish; see $PREFIX/agent-bootstrap.log. Studio will retry on the next start."
fi

# Reuse a verified install on restart. Keep first-run npm work bounded and
# leave the rest of Studio available if the package registry is unreachable.
GRAPHICS_LOG="$PREFIX/graphics-bootstrap.log"
if ! timeout -k 5 20 bash "$STUDIO_DIR/scripts/setup-graphics.sh" --verify > "$GRAPHICS_LOG" 2>&1; then
  say "setting up Graphics in the runtime prefix (log: $GRAPHICS_LOG)"
  if timeout -k 5 180 bash "$STUDIO_DIR/scripts/setup-graphics.sh" --no-test >> "$GRAPHICS_LOG" 2>&1 &&
     timeout -k 5 20 bash "$STUDIO_DIR/scripts/setup-graphics.sh" --verify >> "$GRAPHICS_LOG" 2>&1; then
    say "Graphics is ready"
  else
    say "Graphics setup did not finish; see $GRAPHICS_LOG. Studio will retry on the next start."
  fi
fi

say "Imagination Studio (Strix Halo container): http://${HOST}:${PORT}"
say "data: models $SPARK_MODELS · projects/renders $STUDIO_HOME · caches $HF_HOME · runtime $PREFIX"

cd "$STUDIO_DIR"
bash "$STUDIO_DIR/scripts/app.sh" &
SERVER=$!
trap 'kill -TERM "$SERVER" 2>/dev/null || true' TERM INT

# Wait out the server (re-waiting after a forwarded signal), then stop ComfyUI
# even if the server did not: the recipe's systemd ExecStopPost, kept.
RC=0
while kill -0 "$SERVER" 2>/dev/null; do
  wait "$SERVER" && RC=0 || RC=$?
done

bash "$STUDIO_DIR/spark/comfy.sh" stop >/dev/null 2>&1 || true
exit "$RC"
