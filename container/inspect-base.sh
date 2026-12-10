#!/bin/bash
# Record the base image's actual inventory: OS, Python, the GPU packages with
# their HIP support, the inherited ComfyUI's revision, ffmpeg, rsync and the
# profile.d ROCm settings. docs/strix-halo-container-handoff.md asks for this
# record before compatibility is decided; the CI inspect-base job runs this
# inside the pinned base image and keeps the output as an artifact.
#
#   docker run --rm -v "$PWD:/work:ro" \
#     docker.io/kyuz0/amd-strix-halo-comfyui@sha256:384aa1fe... \
#     bash /work/container/inspect-base.sh
#
# Read-only: it changes nothing in the image. No GPU is needed (torch.version.hip
# and the arch list are build-time properties of the wheel).
set -uo pipefail

PY=/opt/venv/bin/python

echo "## os"
head -2 /etc/os-release 2>/dev/null || true

echo "## python"
"$PY" -V 2>&1 || true
"$PY" -c 'import sys; print(sys.executable)' 2>/dev/null || true

echo "## torch (HIP support is a build-time property; no GPU needed)"
"$PY" - <<'EOF' 2>&1 || true
import torch
print("torch", torch.__version__)
print("hip", torch.version.hip)
print("cuda_api_available_without_gpu", torch.cuda.is_available())
try:
    print("arch_list", torch.cuda.get_arch_list())
except Exception as error:  # noqa: BLE001
    print("arch_list_error", error)
EOF

echo "## gpu constraints the build would pin"
bash /work/container/make-gpu-constraints.sh /dev/stdout 2>&1 || echo "MAKE_GPU_CONSTRAINTS_FAILED"

echo "## inherited ComfyUI"
git -C /opt/ComfyUI rev-parse HEAD 2>/dev/null || echo "no git metadata"
ls /opt/ComfyUI/custom_nodes 2>/dev/null || true

echo "## full pip freeze"
"$PY" -m pip freeze 2>/dev/null || "$PY" -m pip list --format=freeze 2>/dev/null || true

echo "## ffmpeg"
if command -v ffmpeg > /dev/null 2>&1; then
  # awk reads the whole version output: head(1) would close the pipe early and
  # pipefail would report a failure that is not one.
  ffmpeg -version 2>/dev/null | awk 'NR==1' || echo "no ffmpeg"
  ffmpeg -hide_banner -encoders 2>/dev/null | grep -E "libx264|libopenh264|aac" || echo "no x264-class/aac encoder listed"
else
  echo "no ffmpeg"
fi
"$PY" -c 'import imageio_ffmpeg; print("imageio-ffmpeg:", imageio_ffmpeg.get_ffmpeg_exe())' 2>/dev/null || echo "no imageio-ffmpeg"

echo "## tools the entrypoint, the Studio's scripts and the checks rely on"
# pgrep/pkill/ps: spark/comfy.sh's lifecycle and app/studio_home.py's probe.
# awk, find, sed, grep: the render scripts and the GPU check.
for TOOL in curl git rsync nice setsid nohup pgrep pkill ps awk find sed grep dnf; do
  command -v "$TOOL" > /dev/null 2>&1 && echo "$TOOL: $(command -v "$TOOL")" || echo "$TOOL: MISSING"
done

echo "## profile.d ROCm settings (the entrypoint sets these deliberately)"
cat /etc/profile.d/01-rocm-envs.sh 2>/dev/null || echo "no 01-rocm-envs.sh"
