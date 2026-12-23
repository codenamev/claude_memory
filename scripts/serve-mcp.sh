#!/usr/bin/env bash
# Wrapper script for claude-memory MCP server.
# Used by the Claude Code plugin to launch the MCP server.
# Falls back to a JSON-RPC error if the gem is missing or cannot run.

set -euo pipefail

# Running the binary, not just finding it, catches a version-manager shim that
# stays on PATH when the active Ruby lacks the gem.
if claude-memory --version > /dev/null 2>&1; then
  exec claude-memory serve-mcp
fi

message="claude-memory gem not found for the active Ruby. Install with: gem install claude_memory"
echo "{\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"code\":-32603,\"message\":\"$message\"}}"
exit 1
