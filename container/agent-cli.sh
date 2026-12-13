#!/bin/bash
set -euo pipefail
# shellcheck source=container/agent-env.sh
. /opt/studio/container/agent-env.sh

install -d -m 0700 "$AGENT_CLI_DIR" "$CODEX_HOME" "$CLAUDE_CONFIG_DIR"
export npm_config_cache="$AGENT_CLI_DIR/npm-cache"
umask 077
case "${1:-}" in
  claude|codex)
    exec "$@"
    ;;
  bootstrap)
    if ! command -v claude >/dev/null; then
      npm install --global --prefix "$AGENT_CLI_DIR" --no-audit --no-fund @anthropic-ai/claude-code@2.1.346
    fi
    ;;
  update)
    exec npm install --global --prefix "$AGENT_CLI_DIR" --no-audit --no-fund \
      @anthropic-ai/claude-code@latest @openai/codex@latest
    ;;
  *)
    echo "Usage: imagination-studio-agent {claude|codex|update} [arguments]" >&2
    exit 2
    ;;
esac
