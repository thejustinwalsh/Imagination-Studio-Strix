#!/bin/bash
# Remove the Imagination Studio backend patch from an AI Toolbox Cockpit
# checkout.
#
#   integrations/cockpit/remove.sh /path/to/ai-toolbox-cockpit
#
# A checkout whose tip is the patch commit is reset to the pinned revision
# (nothing else of yours is touched: the tree must be clean first). Anywhere
# else the patch is reversed with git am -R.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH="$HERE/patches/0001-add-the-imagination-studio-backend.patch"
PINNED_REV="4424ccff6a4e0d842315723c731ce259fb883da7"
SUBJECT="Add the Imagination Studio backend (experimental)"

TARGET="${1:?usage: remove.sh /path/to/ai-toolbox-cockpit}"
if ! git -C "$TARGET" rev-parse --git-dir > /dev/null 2>&1; then
  echo "$TARGET is not a git checkout." >&2
  exit 1
fi
if [ -n "$(git -C "$TARGET" status --porcelain)" ]; then
  echo "[remove] refusing: $TARGET has uncommitted changes." >&2
  exit 1
fi

HEAD_REV="$(git -C "$TARGET" rev-parse HEAD)"
if [ "$HEAD_REV" = "$PINNED_REV" ]; then
  echo "[remove] $TARGET is already at the pinned revision; nothing to do."
  exit 0
fi

if [ "$(git -C "$TARGET" log -1 --format=%s)" = "$SUBJECT" ]; then
  echo "[remove] resetting $TARGET to $PINNED_REV (the patch is its tip)"
  git -C "$TARGET" checkout --quiet "$PINNED_REV" 2> /dev/null || git -C "$TARGET" reset --hard --quiet "$PINNED_REV"
  echo "[remove] done."
  exit 0
fi

if [ -f "$PATCH" ]; then
  echo "[remove] reversing the patch"
  git -C "$TARGET" am -R "$PATCH"
  echo "[remove] done (a reverse commit; squash or reset as you prefer)."
else
  echo "[remove] cannot find the patch and the tip is not the patch commit; remove it by hand:" >&2
  echo "         git -C $TARGET revert the backend commit, or git checkout $PINNED_REV" >&2
  exit 1
fi
