# Direction

What `dwarvesf/dwarves-kit` is for (IDEA-01). Contributors and agents read this alongside `docs/reference/PHILOSOPHY.md` before changing the kit.

## Problem

Teams shipping with coding agents hit two recurring failures: agents grade their own work ("tests pass" with no runnable proof), and safety rules written only in prose get forgotten mid-session (force pushes, secret reads, skipped verification, drifted specs). Heavyweight orchestrators solve this by introducing daemons, servers, and binary lock-in that break across shells and contributors.

## User

- **Solo engineers and tech leads** using Claude Code (or Codex) who hand specs to agents or contractors and want mechanical guardrails plus re-runnable proof of done.
- **Open-source contributors** adopting or extending the kit in bash + jq + git without installing compiled binaries, Node runtimes, or hosted services.

## Why now

Coding agents now execute multi-step refactors and autonomous sessions daily, making prose-only conventions unreliable. Native hook surfaces in Claude Code and Codex allow deterministic bash guardrails under 500ms per event, while plugin marketplaces and portable `AGENTS.md` contracts let one lightweight toolkit work across repos and contributors.
