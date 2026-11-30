# Releasing

Channel: GitHub Releases (dwarvesf/dwarves-kit) and Claude Code plugin marketplace (kit@dwarves-marketplace)

## Steps

1. Confirm `bash tests/run-all.sh --all` is green via `.github/workflows/test.yml` (`gh workflow run test`) and run `/kit:kit-health` against `docs/reference/PHILOSOPHY.md`.
2. Bump `VERSION` and `.claude-plugin/plugin.json`, and move entries under `## [Unreleased]` in `CHANGELOG.md` into `## [<version>]`.
3. Generate or review release notes (for tagged changelog sections, `bash scripts/release-notes.sh <version>` per REL-02) and publish a release note under `docs/releases/<version>.md` when appropriate.
4. Push the `v<version>` tag on `master` (triggers `.github/workflows/test.yml`) and publish the GitHub Release so `kit@dwarves-marketplace` serves the new version.
