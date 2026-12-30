#!/bin/bash
# The Strix Halo Studio container's smoke check. Runs INSIDE the image, with no
# GPU or video generation models: it checks the inherited ROCm torch,
# the seeded ComfyUI, the Studio server and access key, CPU pose analysis,
# and a clean shutdown. CI runs it on the built image; operators run it on the
# target host with `podman run --rm <image> imagination-studio-smoke`.
#
# What this does NOT prove (docs/strix-halo-container.md "Test levels"):
#   - GPU operation: no /dev/kfd here. On the Strix Halo host run
#     imagination-studio-gpu-check inside the running container.
#   - a render through the queue: that needs the model files on the models mount.
set -u

SMOKE_PORT="${STRIX_SMOKE_PORT:-$(( (RANDOM % 20000) + 20000 ))}"
DATA="$(mktemp -d "${TMPDIR:-/tmp}/strix-smoke.XXXXXX")"
trap 'rm -rf "$DATA"' EXIT
export PREFIX="$DATA/prefix" SPARK_MODELS="$DATA/models" STUDIO_HOME="$DATA/studio" HF_HOME="$DATA/hf"
export HOST=127.0.0.1 PORT="$SMOKE_PORT"
STUDIO_DIR="${STUDIO_DIR:-/opt/studio}"
SEED_DIR="${STUDIO_SEED:-/opt/studio-seed}"

PASS=0 FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $1"; }
section() { echo "== $1"; }

section "prepare (entrypoint --prepare-only)"
mkdir -p "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/text_encoder"
printf 'test fixture\n' > "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/model.safetensors"
printf 'test fixture\n' > "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/text_encoder/model.safetensors"
if imagination-studio --prepare-only > "$DATA/prepare.log" 2>&1; then
  ok "entrypoint prepared the data folders"
else
  bad "entrypoint --prepare-only"
  sed 's/^/    /' "$DATA/prepare.log"
fi
for node in ComfyUI-H3-ContactSheet ComfyUI-H3-Video-Upsampler h3-relay ComfyUI-MMAudio; do
  if [ -f "$PREFIX/ComfyUI/custom_nodes/$node/__init__.py" ]; then ok "$node enabled in the runtime prefix"
  else bad "$node missing from the runtime prefix"; fi
done
if [[ "$SPARK_MODELS/Sound-Comfy/checkpoints/stable_audio_open_1.0.safetensors" -ef \
      "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/model.safetensors" &&
      "$SPARK_MODELS/Sound-Comfy/text_encoders/stable_audio_open_t5_base.safetensors" -ef \
      "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/text_encoder/model.safetensors" ]]; then
  ok "host-download layout is visible to the Stable Audio ComfyUI loaders"
else
  bad "Stable Audio model aliases"
fi
rm -f "$SPARK_MODELS/Sound-Comfy/stable-audio-open-1.0/"{model.safetensors,text_encoder/model.safetensors} \
  "$SPARK_MODELS/Sound-Comfy/"{checkpoints/stable_audio_open_1.0.safetensors,text_encoders/stable_audio_open_t5_base.safetensors}
if [ -x "$PREFIX/venv/bin/python" ]; then
  ok "venv python reachable through $PREFIX/venv"
else
  bad "venv python"
fi
if [ -f "$PREFIX/ComfyUI/main.py" ]; then
  ok "ComfyUI seeded into $PREFIX/ComfyUI"
else
  bad "ComfyUI seeded"
fi
PIN_SEED="$(cat "$SEED_DIR/COMFYUI_PIN" 2>/dev/null || echo)"
PIN_KEPT="$(cat "$PREFIX/COMFYUI_PIN" 2>/dev/null || echo)"
if [ -n "$PIN_SEED" ] && [ "$PIN_SEED" = "$PIN_KEPT" ]; then
  ok "ComfyUI pin $PIN_SEED"
else
  bad "ComfyUI pin marker ($PIN_KEPT, image says $PIN_SEED)"
fi
if grep -q "base_path: $SPARK_MODELS" "$PREFIX/ComfyUI/extra_model_paths.yaml" 2>/dev/null; then
  ok "extra_model_paths.yaml points at the models mount"
else
  bad "extra_model_paths.yaml"
fi

section "GPU packages (inherited from the base image, unchanged)"
PY="$PREFIX/venv/bin/python"
TORCH_LINE="$("$PY" -c 'import torch; print(torch.__version__, torch.version.hip)' 2>/dev/null || true)"
case "$TORCH_LINE" in
  ""|*None*) bad "torch import or HIP support: '${TORCH_LINE:-no output}'" ;;
  *) ok "torch $TORCH_LINE" ;;
esac
if [ -f "$STUDIO_DIR/container/gpu-packages.lock" ]; then
  if bash "$STUDIO_DIR/container/check-gpu-lock.sh" "$STUDIO_DIR/container/gpu-packages.lock" > "$DATA/lock.log" 2>&1; then
    ok "container/gpu-packages.lock matches the venv"
  else
    bad "container/gpu-packages.lock"
    sed 's/^/    /' "$DATA/lock.log"
  fi
else
  echo "  INFO no container/gpu-packages.lock recorded yet"
fi

section "Studio dependencies"
for MOD in fastapi uvicorn starlette yaml numpy PIL huggingface_hub; do
  if "$PY" -c "import $MOD" > /dev/null 2>&1; then ok "import $MOD"; else bad "import $MOD"; fi
done

section "process tools (spark/comfy.sh's lifecycle needs them)"
for TOOL in pgrep pkill ps awk find grep sed curl rsync; do
  if command -v "$TOOL" > /dev/null 2>&1; then ok "$TOOL"; else bad "$TOOL missing (the image installs procps-ng, findutils and gawk)"; fi
done

section "ffmpeg (the pinned build: libx264/libx265 are a hard gate)"
FFMPEG_PATH="$(command -v ffmpeg || true)"
if [ -n "$FFMPEG_PATH" ]; then
  ok "ffmpeg at $FFMPEG_PATH ($("$FFMPEG_PATH" -version 2>/dev/null | head -1 | awk '{print $3}'))"
else
  bad "no ffmpeg on PATH"
fi
# The Studio calls `ffmpeg -c:v libx264` by name (chain.py, finish.py, hlg.py,
# lineart.py), so libx264 and libx265 must be present EXACTLY. libopenh264 is not a
# substitute and must never satisfy this gate — that fuzzy match masked the gap once.
for ENC in libx264 libx265; do
  if ffmpeg -hide_banner -h "encoder=${ENC}" > /dev/null 2>&1; then
    ok "ffmpeg encoder ${ENC}"
  else
    bad "ffmpeg encoder ${ENC} missing — the Studio's concat/Finish/HDR/line-art paths need it"
  fi
done
# The pinned build must be the one on PATH (it shadows the base's ffmpeg-free).
case "$FFMPEG_PATH" in
  /usr/local/bin/ffmpeg) ok "ffmpeg is the pinned build (/usr/local/bin, ahead of the base's /usr/bin)" ;;
  "") ;;
  *) bad "ffmpeg resolves to $FFMPEG_PATH, not the pinned /usr/local/bin/ffmpeg" ;;
esac
# GPU decode/encode (VAAPI/AMF) is present for the Radeon 8060S but unused by the
# Studio's current CPU-encode paths; reported, not gated.
if ffmpeg -hide_banner -h decoder=h264_vaapi > /dev/null 2>&1; then
  echo "  INFO VAAPI decoders available (GPU decode capable; the Studio encodes on CPU for now)"
fi

section "Blender (headless process, no GPU required)"
if timeout 45 blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
     --python-expr 'import bpy; assert bpy.context.scene is not None' > "$DATA/blender.log" 2>&1; then
  ok "Blender loads a scene in background mode"
else
  bad "Blender could not load a scene in background mode"
  sed 's/^/    /' "$DATA/blender.log"
fi

section "Studio server and automatic Graphics setup"
imagination-studio > "$DATA/server.log" 2>&1 &
SERVER=$!
UP=0
for _ in $(seq 1 500); do
  if curl -fsS "http://127.0.0.1:$SMOKE_PORT/api/state" -o "$DATA/state.json" 2>/dev/null; then UP=1; break; fi
  kill -0 "$SERVER" 2>/dev/null || break
  sleep 1
done
if [ "$UP" = 1 ]; then
  ok "GET /api/state answered"
  if grep -q '"version"' "$DATA/state.json"; then ok "state carries a version"; else bad "state JSON has no version"; fi
  if MOTION_MODELS="$PREFIX/motion-models" timeout 30 "$MOTION_PYTHON" "$STUDIO_DIR/app/motion_worker.py" --probe |
     "$PY" -c 'import json,sys; p=json.load(sys.stdin); assert all(p[k] for k in ("pose","camera","ai_depth")), p'; then
    ok "Motion Previs detects pose, camera solve and AI depth"
  else
    bad "Motion Previs is missing an analysis layer"
    sed 's/^/    /' "$PREFIX/motion-bootstrap.log"
  fi
  # MediaPipe loads its native library on task creation, after import succeeds.
  if timeout 60 "$MOTION_PYTHON" - "$PREFIX/motion-models/pose_landmarker_lite.task" <<'PYTHON'
import sys

import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as tasks
from mediapipe.tasks.python import vision

options = vision.PoseLandmarkerOptions(
    base_options=tasks.BaseOptions(model_asset_path=sys.argv[1], delegate=tasks.BaseOptions.Delegate.CPU),
    running_mode=vision.RunningMode.VIDEO,
)
frame = mp.Image(image_format=mp.ImageFormat.SRGB, data=np.zeros((256, 256, 3), dtype=np.uint8))
with vision.PoseLandmarker.create_from_options(options) as landmarker:
    landmarker.detect_for_video(frame, 0)
PYTHON
  then
    ok "Motion Previs CPU pose task processed a frame"
  else
    bad "Motion Previs CPU pose task could not process a frame"
  fi
  section "Agent CLIs (no provider sign-in)"
  for CLI in claude codex; do
    if VERSION="$(timeout 30 imagination-studio-agent "$CLI" --version 2>&1)"; then
      ok "$CLI runs ($VERSION)"
    else
      bad "$CLI did not start: $VERSION"
      sed 's/^/    /' "$PREFIX/agent-bootstrap.log"
    fi
  done
  section "Graphics (headless title render through the Studio queue)"
  if "$PY" - "$SMOKE_PORT" "$STUDIO_HOME" <<'PYTHON'
import json
import subprocess
import sys
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

base = f"http://127.0.0.1:{sys.argv[1]}"

def request(path, data=None):
    req = Request(base + path, data=None if data is None else json.dumps(data).encode(),
                  headers={"Content-Type": "application/json"})
    try:
        with urlopen(req, timeout=10) as response:
            return json.load(response)
    except HTTPError as error:
        raise SystemExit(f"{path}: HTTP {error.code}: {error.read().decode(errors='replace')}") from error

ready = request("/api/graphics")["ready"]
if not ready["ok"] or ready["hyperframes"] != ready["pinned"]:
    raise SystemExit(f"Graphics runtime not ready: {ready}")

job = request("/api/jobs", {"kind": "graphics", "params": {
    "template": "title", "title": "Container check", "seconds": 3,
    "width": 320, "height": 180, "draft": True,
}})
deadline = time.monotonic() + 120
while job["status"] in {"queued", "running"} and time.monotonic() < deadline:
    time.sleep(1)
    job = request(f"/api/jobs/{job['id']}")
if job["status"] != "done" or not job["outputs"]:
    raise SystemExit(f"Graphics job {job['status']}: {job.get('error')}\n{job.get('log', '')[-4000:]}")

target = Path(sys.argv[2]) / job["outputs"][0]
probe = subprocess.check_output([
    "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
    "stream=width,height:format=duration", "-of", "json", str(target),
], text=True, timeout=15)
media = json.loads(probe)
video = media["streams"][0]
assert (video["width"], video["height"]) == (320, 180), media
assert 2.9 <= float(media["format"]["duration"]) <= 3.1, media
PYTHON
  then
    ok "Graphics rendered a three-second 320x180 title"
  else
    bad "Graphics title render or runtime check"
    sed 's/^/    /' "$PREFIX/graphics-bootstrap.log"
  fi
else
  bad "server did not answer /api/state within 500 s"
  tail -20 "$DATA/server.log" | sed 's/^/    /'
fi
if curl -fsS "http://127.0.0.1:$SMOKE_PORT/api/memory" -o /dev/null 2>/dev/null; then
  ok "GET /api/memory answered (the queue's memory admission is live)"
else
  bad "GET /api/memory"
fi
if [ -f "$STUDIO_HOME/access-key" ]; then
  ok "access key created in STUDIO_HOME"
  PERM="$(stat -c '%a' "$STUDIO_HOME/access-key" 2>/dev/null || stat -f '%Lp' "$STUDIO_HOME/access-key" 2>/dev/null || echo '?')"
  if [ "$PERM" = 600 ]; then
    ok "access key mode 600"
  else
    bad "access key mode ($PERM, want 600)"
  fi
else
  bad "no access key at $STUDIO_HOME/access-key"
fi

section "shutdown"
kill -TERM "$SERVER" 2>/dev/null || true
DONE=0
for _ in $(seq 1 60); do
  kill -0 "$SERVER" 2>/dev/null || { DONE=1; break; }
  sleep 1
done
if [ "$DONE" = 1 ]; then
  ok "server exited on SIGTERM"
else
  bad "server ignored SIGTERM"
  kill -9 "$SERVER" 2>/dev/null || true
fi
wait "$SERVER" 2>/dev/null
RC=$?
[ "$RC" = 0 ] && ok "clean exit status" || echo "  INFO exit status $RC"
sleep 2
if bash "$STUDIO_DIR/spark/comfy.sh" status 2>/dev/null | grep -q "not running"; then
  ok "no ComfyUI left after shutdown"
else
  bad "a ComfyUI process outlived the server"
fi

section "GPU device (not available in this check)"
if "$PY" -c 'import torch, sys; sys.exit(0 if torch.cuda.is_available() else 1)' 2>/dev/null; then
  ok "torch sees a GPU device"
else
  echo "  INFO no GPU device here (expected in CI). On the Strix Halo host, run imagination-studio-gpu-check inside the running container."
fi

echo
echo "smoke: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
