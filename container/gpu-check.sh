#!/bin/bash
# The GPU check for the Strix Halo Studio container, run on the target host
# INSIDE the running container (the run helper passes /dev/kfd and /dev/dri):
#
#   podman exec imagination-studio-strix imagination-studio-gpu-check
#
# It verifies the device passthrough and that the inherited ROCm torch sees the
# AMD GPU (Radeon 8060S, gfx1151). It does not queue jobs: one render through
# the Studio queue is the explicit step in docs/strix-halo-container.md
# "GPU validation on the target host".
set -u

PASS=0 FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $1"; }

echo "== devices"
if [ -e /dev/kfd ]; then ok "/dev/kfd present"; else bad "/dev/kfd missing (the container must run with --device /dev/kfd)"; fi
if [ -e /dev/dri ]; then ok "/dev/dri present"; else bad "/dev/dri missing (the container must run with --device /dev/dri)"; fi
RENDER_NODES="$(find /dev/dri -maxdepth 1 -name 'renderD*' 2>/dev/null | tr '\n' ' ')"
if [ -n "$RENDER_NODES" ]; then
  ok "render node: $RENDER_NODES"
else
  bad "no /dev/dri/renderD* node"
fi
if [ -r /dev/kfd ]; then
  ok "/dev/kfd readable"
else
  bad "/dev/kfd not readable: the host user needs access to the compute device (video/render groups; rootless Podman needs --group-add keep-groups with crun)"
fi

echo "== torch (the inherited ROCm build)"
PY="${PREFIX:-/data/prefix}/venv/bin/python"
[ -x "$PY" ] || PY=/opt/venv/bin/python
if "$PY" - <<'EOF'
import sys

import torch

print(f"  torch {torch.__version__} (HIP {torch.version.hip})")
if not torch.version.hip:
    print("  FAIL: torch has no HIP: not a ROCm build")
    sys.exit(1)
if not torch.cuda.is_available():
    print("  FAIL: torch.cuda.is_available() is False on a GPU host")
    sys.exit(1)
name = torch.cuda.get_device_name(0)
print(f"  device: {name}")
if "8060S" not in name.upper():
    print(f"  WARN: expected a Radeon 8060S (Strix Halo); got {name!r} — the image is scoped to gfx1151")
try:
    props = torch.cuda.get_device_properties(0)
    arch = getattr(props, "gcnArchName", None) or torch.cuda.get_device_properties(0).gcnArchName
    print(f"  gcnArchName: {arch}")
except Exception as error:  # noqa: BLE001
    print(f"  arch name unavailable: {error}")
print("  PASS torch sees the AMD GPU")
EOF
then
  PASS=$((PASS+1))
else
  FAIL=$((FAIL+1))
fi

echo
echo "gpu-check: $PASS passed, $FAIL failed"
echo "A render through the Studio queue is the next step: docs/strix-halo-container.md"
[ "$FAIL" = 0 ]
