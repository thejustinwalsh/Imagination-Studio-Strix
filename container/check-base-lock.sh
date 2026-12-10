#!/bin/bash
# Compare container/gpu-packages.lock against the pinned base image's live GPU
# package inventory. Runs on the CI host (or the target host) with Podman or
# Docker; it needs no GPU (torch.version.hip and the arch list are build-time
# properties of the wheel).
#
#   STRIX_ENGINE=docker bash container/check-base-lock.sh
#
# The lock is the reviewed record of what the base image carries (made from the
# inspect-base job's inventory). Drift — the base image changing, or a constraint
# edit that was not reviewed — fails here. With no lock recorded yet, it warns
# and passes so the first build is not blocked on the record.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=container/base.env
. "$HERE/container/base.env"

LOCK="$HERE/container/gpu-packages.lock"
if [ ! -f "$LOCK" ]; then
  echo "[base-lock] no container/gpu-packages.lock recorded yet: nothing to compare"
  exit 0
fi

ENGINE="${STRIX_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v podman > /dev/null 2>&1; then ENGINE=podman
  elif command -v docker > /dev/null 2>&1; then ENGINE=docker
  else echo "[base-lock] neither podman nor docker found" >&2; exit 1
  fi
fi

BASE_REF="$STRIX_BASE_REGISTRY/$STRIX_BASE_IMAGE@$STRIX_BASE_DIGEST"
TMP_LIVE="$(mktemp)"
TMP_LOCK="$(mktemp)"
trap 'rm -f "$TMP_LIVE" "$TMP_LOCK"' EXIT

"$ENGINE" pull "$BASE_REF" > /dev/null
"$ENGINE" run --rm -v "$HERE:/work:ro" "$BASE_REF" \
  bash /work/container/make-gpu-constraints.sh /dev/stdout 2> /dev/null | sort -f > "$TMP_LIVE"
grep -vE '^[[:space:]]*(#|$)' "$LOCK" | sort -f > "$TMP_LOCK"

if diff -u "$TMP_LOCK" "$TMP_LIVE"; then
  echo "[base-lock] container/gpu-packages.lock matches $BASE_REF"
else
  echo "[base-lock] DRIFT: the base image's GPU packages differ from container/gpu-packages.lock."
  echo "[base-lock] Review the diff, then regenerate the lock from a fresh inspect-base inventory and commit it."
  exit 1
fi
