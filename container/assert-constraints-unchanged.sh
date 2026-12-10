#!/bin/bash
# Assert two generated GPU-constraint files are identical: the Containerfile's
# post-install check that the inherited GPU packages survived every dependency
# install. The minimal base image carries no diff(1); python is always there.
#
#   container/assert-constraints-unchanged.sh BEFORE AFTER
set -euo pipefail

PY="${PYTHON:-/opt/venv/bin/python}"

"$PY" - "$1" "$2" <<'EOF'
import sys

before_path, after_path = sys.argv[1], sys.argv[2]
before = open(before_path, encoding="utf-8").read()
after = open(after_path, encoding="utf-8").read()
if before != after:
    sys.exit(
        "[gpu-constraints] the GPU packages changed during install:\n"
        f"  before:\n{before}  after:\n{after}"
    )
print("[gpu-constraints] unchanged through the installs")
EOF
