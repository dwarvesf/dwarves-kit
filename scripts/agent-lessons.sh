#!/usr/bin/env bash
# agent-lessons.sh - print the repo lesson index for a coding agent.
# The Claude Code SessionStart hook in .claude/settings.json runs it, and
# plain stdout from that hook becomes context. Any agent can run it by hand.
# Always exits 0: a missing index must never block a session.
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
index="$root/.claude/memory/MEMORY.md"
[ -f "$index" ] && cat "$index"
exit 0
