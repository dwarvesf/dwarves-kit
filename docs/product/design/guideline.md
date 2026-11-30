# Design guideline

Terminal UI conventions for the Claude Code pane integrations under `integrations/claude-code/` (`board-pane`, `context-inspector`, `loop-detective`) (DSN-02). `dwarves-kit` has no standalone web or desktop GUI; these rules keep its terminal panes readable across narrow and wide terminals.

## Color

- Rely on terminal semantic tones (`itemTone`, `dimColor`, default foreground) instead of hardcoded RGB values so panes adapt to light and dark terminals.
- Carry status tones on a leading glyph or bullet beside labels (for example `* `) rather than relying on colored buttons.

## Type

- Keep rows single-line with `wrap="truncate-end"` on variable-length titles and error lines.
- Use `bold` sparingly for pane titles and active headers; use `dimColor` for metadata stamps, counts, and fallback notices.

## Spacing and layout

- Adapt columns to `e.props.bodyColumns` using explicit width thresholds (`WIDE_COLUMNS`) and reserve space for hotkey prefixes before computing label room.
- Keep action controls in a single compact top row (`flexDirection="row"`).

## Components

- Use only the host UI primitives (`Box`, `Text`, `Button`, optional `Input` guarded by feature detection `'Input' in ui`).
- Bind single-key hotkeys (`b` back, `r` refresh, `q` close with `role="dismiss"`, `1`-`9` row actions). Row presses fill the prompt (`$.prompt.fill`) instead of auto-submitting so an accidental keypress never starts an agent turn.

## States (empty, loading, error)

- **Empty:** show a concise muted line explaining what is missing and the exact environment variable or command to populate it.
- **Loading / stale:** render the last known snapshot with a muted refresh timestamp rather than blanking the pane.
- **Error:** surface truncated `errorLines` in `dimColor` without crashing or hiding the close control.
