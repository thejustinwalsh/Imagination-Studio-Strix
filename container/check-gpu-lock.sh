#!/bin/bash
# Assert the venv's GPU packages still match container/gpu-packages.lock, the
# recorded and reviewed inventory of the pinned base image (docs/strix-halo-
# container-handoff.md asks for that record before compatibility is decided).
#
# The Containerfile runs this right after the dependency installs; the smoke
# check runs it again at container start. A mismatch means the base image or a
# later install changed the GPU stack: fail loudly, review, then update the lock
# with a new measurement — never silently.
#
#   container/check-gpu-lock.sh [lockfile]   (default: /opt/studio/container/gpu-packages.lock)
#
# With no lock file present (the record has not been made yet) this warns and
# passes, so the first build is not blocked on it.
set -euo pipefail

LOCK="${1:-/opt/studio/container/gpu-packages.lock}"
PY="${PYTHON:-/opt/venv/bin/python}"

if [ ! -f "$LOCK" ]; then
  echo "[gpu-lock] no lock file at $LOCK: nothing recorded to check yet" >&2
  exit 0
fi

"$PY" - "$LOCK" <<'EOF'
import sys
from importlib.metadata import PackageNotFoundError, version

lock = sys.argv[1]
bad = 0
lines = [line.strip() for line in open(lock, encoding="utf-8")]
for line in lines:
    if not line or line.startswith("#"):
        continue
    name, _, want = line.partition("==")
    want = want.strip()
    try:
        got = version(name)
    except PackageNotFoundError:
        print(f"[gpu-lock] FAIL {name}: not installed (lock records {want})")
        bad += 1
        continue
    if got != want:
        print(f"[gpu-lock] FAIL {name}: installed {got}, lock records {want}")
        bad += 1
    else:
        print(f"[gpu-lock] ok {name}=={got}")

import torch  # noqa: E402

if not torch.version.hip:
    print(f"[gpu-lock] FAIL torch {torch.__version__} has no HIP: not a ROCm build")
    bad += 1
else:
    print(f"[gpu-lock] ok torch HIP {torch.version.hip}")

sys.exit(1 if bad else 0)
EOF
