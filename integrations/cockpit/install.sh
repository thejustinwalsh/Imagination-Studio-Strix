#!/bin/bash
# Install the Imagination Studio backend into an AI Toolbox Cockpit checkout.
#
#   integrations/cockpit/install.sh /path/to/ai-toolbox-cockpit
#   integrations/cockpit/install.sh        # clones the pinned revision into ./cockpit-studio
#
# The patch is pinned to one cockpit revision (Cockpit's catalog is strict:
# records that do not validate stop its startup). It never touches an installed
# Cockpit — only a checkout you point it at, or one it clones at the pinned
# revision. Apply, then run the backend's command-policy tests.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH="$HERE/patches/0001-add-the-imagination-studio-backend.patch"
COCKPIT_REPO="https://github.com/kyuz0/ai-toolbox-cockpit"
PINNED_REV="4424ccff6a4e0d842315723c731ce259fb883da7"

if [ ! -f "$PATCH" ]; then
  echo "missing patch: $PATCH" >&2
  exit 1
fi

TARGET="${1:-}"
if [ -z "$TARGET" ]; then
  TARGET="$PWD/cockpit-studio"
  if [ -e "$TARGET" ]; then
    echo "$TARGET already exists; pass the checkout to patch, or remove it." >&2
    exit 1
  fi
  echo "[install] cloning $COCKPIT_REPO at $PINNED_REV into $TARGET"
  git clone "$COCKPIT_REPO" "$TARGET" > /dev/null 2>&1
  git -C "$TARGET" checkout --quiet "$PINNED_REV"
elif ! git -C "$TARGET" rev-parse --git-dir > /dev/null 2>&1; then
  echo "$TARGET is not a git checkout." >&2
  exit 1
fi

HEAD_REV="$(git -C "$TARGET" rev-parse HEAD)"
if [ "$HEAD_REV" != "$PINNED_REV" ]; then
  echo "[install] refusing: $TARGET is at $HEAD_REV, the patch is pinned to $PINNED_REV." >&2
  echo "[install] check out the pinned revision (git checkout $PINNED_REV) or move the patch by rebasing it." >&2
  exit 1
fi
if [ -n "$(git -C "$TARGET" status --porcelain)" ]; then
  echo "[install] refusing: $TARGET has uncommitted changes." >&2
  exit 1
fi

echo "[install] applying $(basename "$PATCH")"
git -C "$TARGET" am "$PATCH"

echo "[install] running the backend's command-policy tests"
if command -v python3 > /dev/null 2>&1 && python3 -c "import pytest, textual" > /dev/null 2>&1; then
  (cd "$TARGET" && python3 -m pytest -q tests/test_studio_commands.py) || {
    echo "[install] the tests failed; the patch is applied but review before use." >&2
    exit 1
  }
else
  echo "[install] no Python environment with pytest and textual here; run the tests yourself:"
  echo "          cd $TARGET && python3 -m pytest -q tests/test_studio_commands.py"
fi

echo "[install] done. The backend is in $TARGET (branch $(git -C "$TARGET" branch --show-current 2>/dev/null || echo detached))."
echo "[install] remove it with integrations/cockpit/remove.sh $TARGET"
