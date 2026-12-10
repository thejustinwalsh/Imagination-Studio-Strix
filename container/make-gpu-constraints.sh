#!/bin/bash
# Print name==version pins for the GPU-critical packages in a venv, and assert the
# inherited torch is a ROCm build (torch.version.hip is set). Run INSIDE the base
# image (or the built image) with its own venv's python.
#
# The Containerfile uses this to build the constraints file that every later
# install carries, so pip can never swap the inherited optimized GPU packages for
# CUDA or CPU wheels (docs/rocm-setup-recipe.md section 2, the recipe's
# rocm-constraints.txt pattern).
#
#   container/make-gpu-constraints.sh [outfile]    (default: stdout)
#   PYTHON=/path/to/python container/make-gpu-constraints.sh
set -euo pipefail

PY="${PYTHON:-/opt/venv/bin/python}"
OUT="${1:-/dev/stdout}"

"$PY" - "$OUT" <<'EOF'
import re
import sys
from importlib.metadata import distributions

out = sys.argv[1]

# GPU-critical: the torch stack, its compiler packages, and the device-scoped
# bundles that tie them to the AMD targets (TheRock's amd-torch-device-gfx1151
# and the rocm-sdk device packages are what scope the build to gfx1151).
# Anything matching is pinned into the constraints file. The pattern is
# deliberately broad so a base-image update that adds one is captured rather
# than silently replaced.
PATTERN = re.compile(
    r"^(torch|torchvision|torchaudio|torchao|triton|pytorch-triton.*|torch-device.*"
    r"|amd-torch-device.*|amd-torchvision-device.*|torchtext|torchdata"
    r"|rocm|rocm-bootstrap|rocm-sdk.*)$",
    re.I,
)

pins = []
for dist in distributions():
    name = dist.metadata["Name"]
    if name and PATTERN.match(name):
        pins.append(f"{name}=={dist.version}")

# A venv whose sys.path carries both lib/ and lib64/ (Fedora's) lists every
# distribution twice; the record is deduplicated, order kept.
pins = list(dict.fromkeys(pins))

if not pins:
    sys.exit("[gpu-constraints] no torch packages found in the venv: wrong image?")

text = "\n".join(sorted(pins, key=str.lower)) + "\n"
if out == "/dev/stdout":
    sys.stdout.write(text)
else:
    with open(out, "w", encoding="utf-8") as handle:
        handle.write(text)

# HIP support is a build-time property of the wheel: it marks a ROCm build even
# where no GPU is present (the CI runners have none).
import torch  # noqa: E402

if not torch.version.hip:
    sys.exit(f"[gpu-constraints] inherited torch {torch.__version__} has no HIP: not a ROCm build")
print(f"[gpu-constraints] torch {torch.__version__} (HIP {torch.version.hip})", file=sys.stderr)
EOF
