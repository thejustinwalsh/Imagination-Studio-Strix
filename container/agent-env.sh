#!/bin/bash
# Shared by Studio and its terminal login/update command. This is outside the
# Studio home that serves project files over HTTP.
AGENT_CLI_DIR="${PREFIX:-/data/prefix}/agent-cli"
export CODEX_HOME="$AGENT_CLI_DIR/codex"
export CLAUDE_CONFIG_DIR="$AGENT_CLI_DIR/claude"
export PATH="$AGENT_CLI_DIR/bin:/opt/studio-agent-cli/bin:$PATH"
