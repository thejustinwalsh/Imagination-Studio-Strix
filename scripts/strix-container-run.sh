#!/bin/bash
# Run the Imagination Studio Strix Halo container with rootless Podman (the
# target host's engine; Docker works too). The exact published digest comes from
# docs/strix-halo-container.md — this script never guesses "latest".
#
#   STRIX_IMAGE=ghcr.io/thejustinwalsh/imagination-studio-strix@sha256:... \
#     scripts/strix-container-run.sh
#
# Environment (defaults in parentheses):
#   STRIX_IMAGE        required: the image reference to run
#   STRIX_DATA         host data root (~/.local/share/imagination-studio-strix):
#                      models/, hf-cache/, studio/ (projects, renders, access
#                      key), prefix/ (ComfyUI, logs, caches) live under it
#   STRIX_HOST_PORT    host port (18081; 18080 belongs to another service on the
#                      target machine and is never touched)
#   STRIX_PUBLISH      the interface address to bind the host listener to:
#                      loopback (127.0.0.1 only, default), lan (0.0.0.0, every
#                      interface), or a specific IPv4 address (e.g. 192.168.1.50)
#                      to bind that one interface only. A direct -p bind: no
#                      reverse proxy, no port forwarding, no --network host.
#   STRIX_NAME         container name (imagination-studio-strix)
#   STRIX_PASSTHROUGH  host environment variable names to pass through when set
#                      (e.g. HF_TOKEN for gated model downloads)
#   STRIX_EXTRA_ARGS   extra engine arguments (shlex-split, appended last)
#
# The GPU reaches the container through /dev/kfd and /dev/dri, with the host
# user's supplementary groups kept (crun/Podman --group-add keep-groups). No
# privileged mode, no host ROCm, no model weights in the image.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=container/base.env
. "$HERE/container/base.env"

: "${STRIX_IMAGE:?STRIX_IMAGE must be set to the image reference to run: pull the digest from docs/strix-halo-container.md (podman pull <image>@sha256:...), not an assumed latest}"

ENGINE="${STRIX_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v podman > /dev/null 2>&1; then ENGINE=podman
  elif command -v docker > /dev/null 2>&1; then ENGINE=docker
  else echo "neither podman nor docker found" >&2; exit 1
  fi
fi
export STRIX_RUNTIME="$ENGINE"
export STRIX_NAME="${STRIX_NAME:-$STRIX_CONTAINER_NAME}"
export STRIX_HOST_PORT="${STRIX_HOST_PORT:-$STRIX_HOST_PORT}"
export STRIX_CONTAINER_PORT="${STRIX_CONTAINER_PORT:-$STRIX_CONTAINER_PORT}"
export STRIX_DATA="${STRIX_DATA:-$HOME/.local/share/imagination-studio-strix}"

# The persistent folders, owned by this user (rootless Podman maps the container's
# root to it): models, Hugging Face cache, Studio home (projects, renders, access
# key), and the runtime prefix (seeded ComfyUI, logs, caches).
mkdir -p "$STRIX_DATA/models" "$STRIX_DATA/hf-cache" "$STRIX_DATA/studio" "$STRIX_DATA/prefix"

ARGS=()
while IFS= read -r LINE; do ARGS+=("$LINE"); done < <(bash "$HERE/container/podman-args.sh")

# The bind address the builder actually emitted — read back from the generated
# arguments, the single source of truth, rather than recomputed here.
BIND_IP=127.0.0.1
for ((i = 0; i < ${#ARGS[@]}; i++)); do
  if [ "${ARGS[$i]}" = "--publish" ]; then
    PUBLISH_SPEC="${ARGS[$((i + 1))]}"
    BIND_IP="${PUBLISH_SPEC%%:*}"
    break
  fi
done
echo "[run] $ENGINE run $STRIX_NAME on http://$BIND_IP:$STRIX_HOST_PORT"
echo "[run] data: $STRIX_DATA (models, hf-cache, studio, prefix)"
echo "[run] access key: $STRIX_DATA/studio/access-key (first start creates it)"
echo "[run] stop: $ENGINE stop $STRIX_NAME · logs: $ENGINE logs -f $STRIX_NAME"
exec "$ENGINE" run "${ARGS[@]}"
