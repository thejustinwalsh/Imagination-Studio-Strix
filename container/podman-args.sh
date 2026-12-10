#!/bin/bash
# Print the `podman run` arguments for the Strix Halo Studio container, one per
# line, with no side effects. scripts/strix-container-run.sh feeds them to the
# engine; tests/test_strix_container.py drives this script directly to prove the
# generated command (the cockpit-style pure command builder, docs/ARCHITECTURE.md
# pattern applied to the container helpers).
#
# Environment:
#   STRIX_IMAGE           required: the full image reference to run (digest-pinned;
#                         docs/strix-halo-container.md gives the exact pull)
#   STRIX_DATA            host data root (default: ~/.local/share/imagination-studio-strix)
#   STRIX_NAME            container name (default from container/base.env)
#   STRIX_HOST_PORT       host port (default 18081; 18080 belongs to another service
#                         on the target machine and must stay untouched)
#   STRIX_PUBLISH         the interface address to bind the host listener to:
#                         loopback (default: 127.0.0.1 only), lan (0.0.0.0, every
#                         interface), or a specific IPv4 address (e.g.
#                         192.168.1.50) to bind that one interface only. Always a
#                         direct -p bind: no reverse proxy, no port forwarding,
#                         no --network host.
#   STRIX_CONTAINER_PORT  container port (default 7870)
#   STRIX_RUNTIME         podman (default) or docker: --group-add keep-groups is
#                         crun/Podman; Docker (rootful) does not need it
#   STRIX_PASSTHROUGH     space-separated host environment variable names to pass
#                         through when set (e.g. HF_TOKEN for gated model downloads);
#                         values never appear in the argument list
#   STRIX_EXTRA_ARGS      extra engine arguments, shlex-split, appended last
#
# Deliberately absent: --privileged, --network host, host ROCm mounts, and any
# model weights. The GPU reaches the container through /dev/kfd and /dev/dri only.
set -euo pipefail

: "${STRIX_IMAGE:?STRIX_IMAGE must be set to the image reference to run (a digest-pinned pull; see docs/strix-halo-container.md)}"

STRIX_DATA="${STRIX_DATA:-$HOME/.local/share/imagination-studio-strix}"
STRIX_NAME="${STRIX_NAME:-imagination-studio-strix}"
STRIX_HOST_PORT="${STRIX_HOST_PORT:-18081}"
STRIX_CONTAINER_PORT="${STRIX_CONTAINER_PORT:-7870}"
STRIX_PUBLISH="${STRIX_PUBLISH:-loopback}"
STRIX_RUNTIME="${STRIX_RUNTIME:-podman}"

# Bind resolution: loopback, lan, or a specific host IPv4 address. A specific
# address binds the host listener to that interface only — a direct -p publish,
# never a reverse proxy, a port forward, or --network host. Only the syntax is
# checked here; whether the address belongs to a local interface is the
# runtime's call (this builder stays side-effect free).
is_ipv4() {
  local ip="$1" octet
  local -a octets
  IFS='.' read -r -a octets <<< "$ip"
  [ "${#octets[@]}" -eq 4 ] || return 1
  for octet in "${octets[@]}"; do
    [ "${#octet}" -ge 1 ] && [ "${#octet}" -le 3 ] || return 1
    [[ "$octet" =~ ^[0-9]+$ ]] || return 1
    [ "$octet" -le 255 ] || return 1
  done
  return 0
}

case "$STRIX_PUBLISH" in
  loopback) PUBLISH_IP=127.0.0.1 ;;
  lan|all)  PUBLISH_IP=0.0.0.0 ;;
  *)
    if is_ipv4 "$STRIX_PUBLISH"; then
      PUBLISH_IP="$STRIX_PUBLISH"
    else
      echo "STRIX_PUBLISH must be loopback, lan, or an IPv4 address to bind (e.g. 192.168.1.50), not '$STRIX_PUBLISH'" >&2
      exit 2
    fi ;;
esac
case "$STRIX_HOST_PORT$STRIX_CONTAINER_PORT" in
  *[!0-9]*) echo "STRIX_HOST_PORT and STRIX_CONTAINER_PORT must be numbers" >&2; exit 2 ;;
esac

printf '%s\n' \
  "--name" "$STRIX_NAME" \
  "--device" "/dev/kfd" \
  "--device" "/dev/dri" \
  "--stop-timeout" "60"

# keep-groups keeps the host user's supplementary groups (video, render), which
# rootless Podman needs to reach /dev/kfd; crun implements it, Docker does not.
if [ "$STRIX_RUNTIME" = podman ]; then
  printf '%s\n' "--group-add" "keep-groups"
fi

printf '%s\n' \
  "--volume" "$STRIX_DATA/models:/data/models:z" \
  "--volume" "$STRIX_DATA/hf-cache:/data/hf-cache:z" \
  "--volume" "$STRIX_DATA/studio:/data/studio:z" \
  "--volume" "$STRIX_DATA/prefix:/data/prefix:z" \
  "--publish" "$PUBLISH_IP:$STRIX_HOST_PORT:$STRIX_CONTAINER_PORT"

# Operator-chosen pass-throughs, by name only: the value stays in this shell's
# environment (podman -e NAME reads it from there) and never appears in argv.
if [ -n "${STRIX_PASSTHROUGH:-}" ]; then
  # shellcheck disable=SC2206  # words are variable names, not a command
  NAMES=( ${STRIX_PASSTHROUGH} )
  for NAME in "${NAMES[@]}"; do
    case "$NAME" in
      *[!A-Za-z0-9_]*) echo "STRIX_PASSTHROUGH names must be plain environment variable names, not '$NAME'" >&2; exit 2 ;;
    esac
    if [ -n "${!NAME:-}" ]; then
      printf '%s\n' "--env" "$NAME"
    fi
  done
fi

if [ -n "${STRIX_EXTRA_ARGS:-}" ]; then
  eval "ARGS=($STRIX_EXTRA_ARGS)"   # the operator's own shell-quoted arguments, split like a command line
  printf '%s\n' "${ARGS[@]}"
fi

printf '%s\n' "$STRIX_IMAGE" "imagination-studio"
