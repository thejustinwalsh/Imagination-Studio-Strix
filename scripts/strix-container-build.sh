#!/bin/bash
# Build the Imagination Studio Strix Halo image. Rootless Podman is preferred
# (the target host runs it); Docker works too. GitHub Actions
# (.github/workflows/container.yml) is the publisher; this builds from a checkout
# and can smoke-test or push what it built.
#
#   scripts/strix-container-build.sh            # build, tag <published>:sha-<commit>
#   scripts/strix-container-build.sh --smoke    # also run the in-image smoke check
#   scripts/strix-container-build.sh --push     # also push (podman/docker login to ghcr.io first)
#
# The base image digest, the ComfyUI pin and the published image name come from
# container/base.env — one source of truth, checked by tests/test_strix_container.py.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=container/base.env
. "$HERE/container/base.env"

SMOKE=0 PUSH=0
for ARG in "$@"; do
  case "$ARG" in
    --smoke) SMOKE=1 ;;
    --push) PUSH=1 ;;
    *) echo "usage: strix-container-build.sh [--smoke] [--push]" >&2; exit 2 ;;
  esac
done

ENGINE="${STRIX_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v podman > /dev/null 2>&1; then ENGINE=podman
  elif command -v docker > /dev/null 2>&1; then ENGINE=docker
  else echo "neither podman nor docker found: install rootless Podman (docs/strix-halo-container.md)" >&2; exit 1
  fi
fi

REF="$(git -C "$HERE" rev-parse HEAD 2> /dev/null || echo unknown)"
TAG="${STRIX_PUBLISHED_IMAGE}:sha-${REF}"

echo "[build] engine: $ENGINE"
echo "[build] base:   $STRIX_BASE_REGISTRY/$STRIX_BASE_IMAGE@$STRIX_BASE_DIGEST"
echo "[build] tag:    $TAG"

"$ENGINE" build \
  --file "$HERE/container/Containerfile" \
  --build-arg "BASE_IMAGE=$STRIX_BASE_REGISTRY/$STRIX_BASE_IMAGE@$STRIX_BASE_DIGEST" \
  --build-arg "COMFYUI_PIN=$STRIX_COMFYUI_PIN" \
  --build-arg "STUDIO_REF=$REF" \
  --build-arg "BASE_REVISION=$STRIX_BASE_REVISION" \
  --tag "$TAG" \
  "$HERE"

if [ "$SMOKE" = 1 ]; then
  echo "[build] smoke check (no GPU)"
  "$ENGINE" run --rm "$TAG" imagination-studio-smoke
fi

if [ "$PUSH" = 1 ]; then
  echo "[build] pushing $TAG"
  "$ENGINE" push "$TAG"
  echo "[build] pushed. Record the digest in docs/strix-halo-container.md:"
  if "$ENGINE" image inspect --format '{{index .RepoDigests 0}}' "$TAG" > /dev/null 2>&1; then
    "$ENGINE" image inspect --format '{{index .RepoDigests 0}}' "$TAG" || true
  else
    echo "  (inspect the pushed image to read its digest, then update the docs)"
  fi
fi

echo "[build] done: $TAG"
