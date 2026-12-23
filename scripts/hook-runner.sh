#!/usr/bin/env bash
# Generic hook delegate for claude-memory.
# Used by the Claude Code plugin to run hook subcommands.
# Usage: hook-runner.sh <subcommand> [args...]
# Exit 0 on a missing or unrunnable binary to avoid blocking Claude Code.

set -uo pipefail

if ! command -v claude-memory > /dev/null 2>&1; then
  echo "claude-memory gem not found. Install with: gem install claude_memory" >&2
  exit 0
fi

claude-memory hook "$@"
status=$?

# A version-manager shim stays on PATH even when the active Ruby lacks the gem,
# so command -v cannot detect it. Probe only after a failure: a healthy hook
# should not pay for a second Ruby boot.
if [ "$status" -ne 0 ] && ! claude-memory --version > /dev/null 2>&1; then
  echo "claude-memory is on PATH but does not run under the active Ruby. Install with: gem install claude_memory" >&2
  exit 0
fi

exit "$status"
