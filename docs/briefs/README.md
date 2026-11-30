# Decision briefs

Pre-spec working briefs written by `/kit:think` and `/kit:design` (`DECISION-BRIEF-<slug>.md`) and distilled repo context (`CONTEXT-<slug>.md`).

## Lifecycle

1. Start a brief from [`TEMPLATE.md`](TEMPLATE.md) (or let `/kit:think` create `docs/briefs/DECISION-BRIEF-<slug>.md`).
2. Append `## Solution` (and `## Design` when architecture or state machines change) during `/kit:design`.
3. Once `/kit:spec` folds the brief into `docs/specs/SPEC-NNN-<slug>.md` and the spec ships, the working brief is no longer living state. Shipped briefs archive into the next `history/<date>` tag in `dwarves-kit-internal` (see [`../reference/operations.md#archive-tags`](../reference/operations.md#archive-tags)).

Nothing reads shipped briefs at runtime. Living code and docs cite the shipped `docs/specs/SPEC-NNN-*.md` (or `history/<date>:docs/briefs/<name>.md` for pre-spec context).
