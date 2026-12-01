# lib/config/module-registry.md , module<->stage + env<->key registry

Machine home pinned by ADR-0034 decision 3 (stage names renamed by the 2026-07-18 amendment,
leg -> stage): ONE checked-in file carrying both the
module -> primary-stage table (decision 3's authoritative assignment) and the
env<->key rows (decision 4's `bin/config` read surface). Parsed by
`lib/config/config.sh` (the `bin/config` engine) and by
`tests/test-config-registry.sh` (the drift + completeness lints). Both readers are
line-oriented `awk`/`grep` over these markdown tables , this file is NOT a second
TOML reader; VALUE resolution for any row still goes through
`lib/config/kit-config.sh` (`kit_config_get` / `kit_config_root` /
`kit_config_project` / `_kit_toml_get`), the ADR-0034 decision-4 fence
("`lib/config/kit-config.sh` stays the ONLY reader of TOML").

Generated-from-nothing-else: seeded from a fresh sweep (`rg -ohE
'\$\{?(KIT|WAVE|QUEUE|MEGA|CC_SI|PROSE_RAG|MONEY_GATE|TIER4|MUX|TMUX|PANE|TERMINAL|STATS|CC_BACKLOG|HARVEST|BACKLOG|DWARVES)[A-Z_]*'
lib hooks bin | sort -u`), then every hit's reader + default verified at its
source by hand (no pre-existing table existed before this file), plus every
`kit.toml`-declared key (whether or not it has an env override), so `bin/config
list` can render "every declared key," not just the env-shaped subset.

## Module stages

Authoritative assignment per ADR-0034 decision 3, renamed by the 2026-07-18 amendment (leg ->
stage; Specify/Execute/Observe/Govern -> Shape/Build/Watch/Check, Learn kept) and by ADR-0036
(Learn -> Reflect, the subsystem `learn` -> `reflect`). Old names shown parenthetically for one
release. Every toggleable module in `lib/config/modules.tsv` (the one module table that
`install.sh` and `lib/adopt.sh` both read, 14 modules) has exactly one row. `team_mode` is not in that
table (install.sh hard-rejects it until team-mode ships), and neither is `spine` (always wired, never a
toggle), so neither is a row here , the completeness rule is scoped to the table's
toggleable modules, not to every `[modules]` line in `kit.toml`.

| Module | Primary stage | Notes |
|---|---|---|
| board | Shape (Specify) | spanner: input side (Shape) + staging/promote (Learn) |
| session | Watch (Observe) | spanner: capture side (Watch) + harvest (Learn); `session audit` is the deep Watch pass (LLM audit, `run`) + a Learn-stage proposer (`triage`) |
| advisor | Check (Govern) | |
| cosmetic | (none) | orthogonal to the loop; statusline |
| update_check | (none) | orthogonal to the loop; SessionStart notice that a newer kit release exists (`hooks/kit-update-notice.sh`) |
| queue | Build (Execute) | |
| stats | Watch (Observe) | |
| quiz_gate | Build (Execute) | |
| weekend_batch | Reflect (Learn) | |
| sync | Shape (Specify) | spanner: spoke intake -> board rows (Shape input side) + outward mirror to Reminders/Notion/Hermes (Watch, presentation). Engine lib/sync/, verb `board sync`, per-repo `[sync]` config. ABSORBED `bridge` 2026-07-16 (same engine surface, zero live consumers at fold time: no `bridge=on` rows, no snapshot, module off): the SPEC-147 cockpit mirror + SPEC-149 writeback become a sync EDGE in the SPEC-002 P2 port. The `board mirror --engine sync` dry-run slice was removed (it had no caller); `lib/sync/cockpit.py` stays for the helpers the adapters `lib/adapters/hermes/hermes.py` and `lib/adapters/notion/notion_taskboard_pull.py` and `lib/mega/runs-dashboard.py` import. Connectors are adapters (`lib/adapters/<name>/`, one manifest and one entry module each; SPEC-429): core `lib/board` and `lib/sync` name no app. The legacy `mirror`/`status`/`writeback` verbs + lib/adapters/hermes/board-mirror.sh + board-writeback.sh stay the DEFAULT and runnable, serving the still-deferred live LOAD leg, two-way writeback, snapshot migration, and eventual verb-retirement. |
| worktree | Build (Execute) | |
| proof_capture | Build (Execute) | visual proof capture: `lib/proof-capture/`, the `proof-capture` CLI (`run page`, `run tape`); hookless, standalone (the directory runs with no kit file). The `capture:` line in `proof-gate.sh contract` names it. |
| money_gate | Check (Govern) | |
| classify | Shape (Specify) | not a `modules.tsv` install toggle (it is spine machinery), but ADR-0034 decision 3 assigns it a stage and pins THIS file as the machine home for that table. Added 2026-07-14: the stage was answerable only from ADR prose. |
| gate | Check (Govern) | spine machinery, same as above (ADR-0034 decision 3). |
| spec | Shape (Specify) | spine machinery (ADR-0034 decision 3). |
| goal | Shape (Specify) | spine machinery (ADR-0034 decision 3). |
| mega | Build (Execute) | spine machinery (ADR-0034 decision 3). |
| reflect | Reflect (Learn) | spine machinery; created BY ADR-0034 decision 1 (the Learn stage's home), renamed `learn` -> `reflect` by ADR-0036 (`bin/learn` kept one release as a deprecation forwarder). |
| telemetry | Watch (Observe) | spine machinery; the durable-root resolver + lane telemetry. |
| gauntlet | Check (Govern) | side-flow 11 (commands/gauntlet.md): probe-convergence engine, onboarding is the reference preset; one shared config pair serves every preset. Config: `gauntlet.runner_host` ("local" or an ssh alias; remote rounds ship committed state, run there, pull the record back) + `gauntlet.probe_key_ref` (1P ref the RUNNER host resolves itself; the key never travels over ssh; empty by default, set in the operator `~/.config/dwarves-kit/kit.toml`). Consumer: `tests/gauntlet/cleanroom/run-remote.sh`. |
| skill-curator | Reflect (Learn) | ADR-0034 decision 3 lists it under Learn; installs via hooks, not a `--with` module. |
| prose_rag | Reflect (Learn) | **deviation, not in ADR-0034's decision-3 table** (checked: `grep -n prose_rag docs/decisions/0034-harness-loop-taxonomy.md` has zero hits in the leg table). Assigned Learn by this sub-goal's own judgment: prose-rag is a recall/retrieval read over the user's own accumulated corpus (til/research/learned-ledger), the same read-side shape as the Learn (now Reflect) stage's other members, not a Watch-class run-telemetry capture. Flagged for Han; a later ADR-0034 amendment may reassign it. |

## Env <-> key registry

One row per declared knob. `Env var` is `-` for a `kit.toml`-only key (no env
override exists); `kit.toml key` is `env-only` for a var with no TOML backing.
Every row has at least one of the two populated. `Status` reuses `kit.toml`'s own
tags (`[impl] [design] [reserved] [consumer]`); an env-only var is `[impl]` iff a
real reader consumes it today (all rows below are, except where noted).

### config (the resolver's own bootstrapping knobs + the kit install root)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| DWARVES_KIT | env-only | `$HOME/.claude/dwarves-kit` | [impl] | config | The kit install root; `KIT_CONFIG_ROOT`'s own fallback. |
| KIT_CONFIG_ROOT | env-only | `${DWARVES_KIT:-$HOME/.claude/dwarves-kit}` | [impl] | config | Override where the kit-root `kit.toml` itself is read from (this IS the resolver's own bootstrap knob; it cannot have a `kit.toml` key). |
| KIT_PROJECT_ROOT | env-only | `$PWD` | [impl] | config | Override which project's `.kit.toml` is consulted. |
| KIT_CONFIG_OPERATOR | env-only | `${XDG_CONFIG_HOME:-$HOME/.config}/dwarves-kit` | [impl] | config | Override where the OPERATOR `kit.toml` is read from (the overlay between the project `.kit.toml` and the kit root; it is a bootstrap knob, so it cannot have a `kit.toml` key). The operator file carries per-operator paths across kit upgrades and is as trusted as the kit root, since it lives on the operator's own machine and never rides inside a pull request. |
| DWARVES_KIT_DEBUG | env-only | `0` | [impl] | (none) | Verbose hook/command debug logging; cross-cutting, not config-subsystem-specific. |
| DWARVES_KIT_LICENSE | env-only | `$HOME/.config/dwarves-kit/license` | [impl] | config | `bin/activate`: path to the license keyfile the activation check reads. |
| KIT_TOOL_POLICY | env-only | `config data path config tool-policy.json` | [impl] | config | `hooks/tool-policy-guard.sh`: path to the tool-policy JSON the guard enforces. |
| DWARVES_KIT_LANES_D | env-only | `$HOME/.config/dwarves-kit/lanes.d` | [impl] | config | `lib/gate/gate-ledger.sh`: dropin dir for per-lane `.plan` files. |

### Data-plane keys ([ledger] section + the durable telemetry root)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| KIT_DATA_ROOT | data.root | (none; XDG state and cache dirs) | [impl] | config | `lib/config/data-path.sh`: one root for the kit's runtime state and cache (`<root>/state/<name>`, `<root>/cache/<name>`). Config files stay in the operator config dir. Beats the operator key; an entry's own env var beats both. `KIT_DATA_ROOT` beats old data on purpose (an env var is per process); the `[data] root` key does not, so old data keeps being used until `config data move` carries it over. |
| KIT_LEDGER_DIR | ledger.location | (none; canonical) | [impl] | ledger | The durable run-telemetry/ledger root override; wins over `DWARVES_KIT_LOG_DIR` and the toml key. Set-but-empty is a FATAL error, never silent fall-through. Two-env special case (see `DWARVES_KIT_LOG_DIR` below); the authoritative precedence lives in `lib/telemetry/kit-log-dir.sh::kit_resolve_log_dir` , this row resolves independently under the generic 4-level model, it does not replay that function's exact tie-break. |
| DWARVES_KIT_LOG_DIR | ledger.location | (none; alias) | [impl] | ledger | Back-compat alias, precedence #2 under `KIT_LEDGER_DIR`, over the toml key. Pre-SPEC-182 name for the same root; kept for every existing test pin + the live corpus. |
| - | ledger.location | `"shared"` | [impl] | ledger | The toml-level default consulted only when neither env var above is set: `"shared"` -> XDG (`${XDG_STATE_HOME:-$HOME/.local/state}/dwarves-kit/logs`); `"isolated"` -> `$PWD/.kit/logs`; any other value = an explicit path. |
| - | ledger.telemetry | `true` | [design] | ledger | Comment says `[impl]` in `kit.toml`, but no reader was found (grepped `ledger.telemetry` and `kit_config_get ledger` across lib/hooks; only the kit-config.sh selftest matches, not a real consumer) , retagged `[design]` here; flagged as a `kit.toml` status-tag drift for the lead, not fixed in this sub-goal (no kit.toml schema changes, no resolver changes, scope fence). |
| KIT_DELIVERY_RATIO_WARN | ledger.delivery_ratio_warn | `3` | [impl] | gate | Proof-to-real line ratio that triggers a delivery (THIN-WARN) warning. |
| KIT_DELIVERY_REAL_FLOOR | ledger.delivery_real_floor | `40` | [impl] | gate | Real-work line-count floor; below it + a high proof ratio flags a run THIN-WARN. |

### STATS_* source vars (explicit per goal instruction; every one has NO hardcoded fallback , unset means "skip this source," not "use a default path")

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | stats.home_repo | `""` | [impl] | stats | The repo `stats anomalies` homes a proposed backlog row to. Empty: the staged block has no `Home:` line and the operator picks the board on promote. Read through `kit_config_get_root` by `config.home_repo()` (a project `.kit.toml` never sets it). |
| STATS_TIDE_DB | env-only | **no-default-consumer** | [impl] | stats | ops-toolkit-specific: path to tide's sqlite state db. Unset -> `config.tide_db_path()` returns `None` -> that source's table renders empty, skip-safe (no hardcoded fallback path). |
| STATS_TGCLEANUP_DIR | env-only | **no-default-consumer** | [impl] | stats | ops-toolkit-specific: root of the tg-cleanup tool's data. Unset -> `None` -> that source is skipped. |
| STATS_LEARNED_MD | env-only | **no-default-consumer** | [impl] | stats | ops-toolkit-specific: path to the learned-ledger markdown file. Unset -> `None` -> that source is skipped. |
| STATS_REPOS | env-only | **no-default-consumer** | [impl] | stats | Comma-separated repo ROOTs for `rejected_findings` / `stats review-yield`. Unset -> `""` splits to `[]`, zero repos scanned. |
| STATS_GIT_REPO_DIR | env-only | (kit repo root) | [impl] | stats | Where `stats` looks for its own git history; kit-internal, computed dynamically, never hardcoded. |
| STATS_MEMORY_REPO_DIR | env-only | (kit repo root) | [impl] | stats | Where `stats` looks for memory-lens data; kit-internal, computed dynamically. |
| STATS_SESSIONS_DIR | env-only | `~/.claude/projects` | [impl] | stats | Claude Code's own session-transcript dir; host-generic. |
| STATS_SECRET_GUARD_LOG | env-only | `~/.cache/claude-secret-guard.log` | [impl] | stats | The secret-guard hook's audit log path; host-generic. |
| STATS_MEMORY_PROJECTS_ROOT | env-only | `~/.claude/projects` | [impl] | stats | Root `stats` scans for cross-project memory-lens data; host-generic. |
| BACKLOG_STAGE_BACKLOG | env-only | (none) | [impl] | stats, board, reflect, session, wrap | **Canonical (SPEC-200 I2)**: read-only backlog file every proposer dedups against. Unset -> dedup source unavailable. One name, one resource: `stats --propose`, `board promote`, `reflect propose`, `session audit triage` and `hooks/backlog-stage.py` all read THIS. `wrap stage` is the one reader that does not error when unset: it defaults to the current repo's `_meta/BACKLOG.md`. |
| BACKLOG_STAGE_STAGING | env-only | (none) | [impl] | stats, board, reflect, session, wrap | **Canonical (SPEC-200 I2)**: the feedback loop's ONLY write target (the staging buffer). Unset -> a proposer errors "no destination configured" rather than writing a stray relative path. `wrap stage` is the one reader that does not error when unset: it defaults to the current repo's `_meta/backlog-staging.md`. Under `wrap stage` an override path must already exist as a regular file, because the value arrives from the environment a repo `.envrc` writes and create-on-absent would let it seed a new file under `$HOME`. |
| BACKLOG_STAGE_AUTO | env-only | off | [impl] | board, reflect | Opt-in for writing the staging buffer as a SIDE EFFECT. Unset (the default): `hooks/backlog-stage.sh` exits at once, so the SessionEnd harvest, the SessionStart intake sweep, and the SessionStart `N backlog candidates staged` line all stay silent; `reflect propose` (ledger window and `--retro`) prints its blocks on stdout and writes nothing. `1`/`true`/`yes`/`on` restores the staging write for all of them. Env-only because hooks never read `kit.toml`. Explicit proposer verbs the operator runs on purpose (`wrap stage`, `session intel propose`, `session audit triage`, `stats anomalies --propose`) are unaffected. |
| BACKLOG_STAGE_STATE_DIR | env-only | `config data path cache backlog-stage` | [impl] | board, reflect | Directory for the throttle stamp and the detached child's payload file, read by `hooks/backlog-stage.sh`. Set but empty means the current directory. Env-only because hooks never read `kit.toml`. |
| BACKLOG_STAGE_SYNC | env-only | off | [impl] | board, reflect | `1`/`true`/`yes`/`on` runs the staging inline instead of in a detached child, so a test can read the result. Read by `hooks/backlog-stage.sh`. Env-only because hooks never read `kit.toml`. |
| BACKLOG_STAGE_EXTRACTOR | env-only | `claude -p --model haiku --setting-sources project` | [impl] | board, reflect | The model command of `hooks/backlog-stage.sh`: the prompt on stdin, a JSON array on stdout, split like shlex and never run through a shell. Tests point it at a stub. Env-only because hooks never read `kit.toml`. |
| BACKLOG_STAGE_MAXCHARS | env-only | 12000 | [impl] | board, reflect | How many trailing characters of the session transcript `hooks/backlog-stage.sh` sends to the model. Zero keeps all of it. |
| BACKLOG_STAGE_MIN_INTERVAL | env-only | 3600 | [impl] | board, reflect | Seconds between two runs of `hooks/backlog-stage.sh`, kept in the `last-run` stamp under `BACKLOG_STAGE_STATE_DIR`. Zero or less turns the throttle off. |
| BACKLOG_STAGE_PREFILTER | env-only | on | [impl] | board, reflect | `0` skips the forward-intent pre-filter, so every session with text reaches the model. Any other value keeps it. |
| CC_BACKLOG_BACKLOG | env-only | (none) | [impl] | stats | **Deprecated alias** of `BACKLOG_STAGE_BACKLOG` (SPEC-200 I2). Still read by `stats`; warns on stderr; removed one release after SPEC-200 lands. The host-agent `CC_*` prefix is banned by the kit naming invariant and lint-enforced (`tests/test-config-registry.sh`). |
| CC_BACKLOG_STAGING | env-only | (none) | [impl] | stats | **Deprecated alias** of `BACKLOG_STAGE_STAGING` (SPEC-200 I2). Same terms as the row above. |
| STATS_DB_REMOVED | (none , not a real config var) | n/a | n/a | n/a | **Registered, not excluded** (scope fence: never delete an undocumented var without registering it first): grepped `lib/stats/src/stats/{config,materialize,adapters}.py` , zero references. Only appears in `lib/stats/tests/*.sh` as an exported scratch path used purely for test-fixture cleanup (`rm -f "$STATS_DB_REMOVED"`). Not read by any product code path; the drift lint allowlists it (see Allowlist below) as dead/vestigial rather than a live knob. |

### mega (WAVE_CAP / TIER4_CLOSE / MULTIPLEXER / merge posture)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| WAVE_CAP | mega.wave_cap | `2` | [impl] | mega | Max concurrent sub-goals admitted per wave. |
| WAVE_ROLLING | mega.wave_rolling | `0` (off) | [impl] | mega | Rolling wave admission: a landed member is converged at once and its slot refilled from the recomputed ready set (disjoint from every running member, up to WAVE_CAP), instead of idling until the wave's slowest member ends. |
| - | mega.verify | `"off"` | [impl] | mega | `"off"` or `"tiered"`. `tiered`: `_wave_converge` runs `[test] join_cmd` (the affected selection of the union of heads) once per wave on the merged tree before `WAVE_MERGE_CMD`, which then gets `--expect-head <pinned sha>`. Read through `kit_config_get_at` (the base commit's `.kit.toml`, then operator and kit-root), never a node's branch. `orchestrate.sh run` refuses it with `WAVE_ROLLING=1`. |
| TIER4_CLOSE | mega.tier4_close | `true` | [impl] | mega | Enables the Tier-4 mega-close auto-verify+hold sequence. |
| MULTIPLEXER | mega.multiplexer | `0` (off) | [impl] | mega | Opt-in wave pane multiplexing; only engages when a wave actually admits >=1 sub-goal concurrently. |
| MEGA_MERGE_POSTURE | mega.mega_merge_posture | `"auto-to-final"` | [impl] | mega | `"auto-to-final"` or `"per-pr-review"` merge posture. |
| - | mega.merge_autonomy | `"gated-final"` | [design] | mega | `"gated-final"` or `"full-auto"`; no env override found. |
| - | mega.default_model | `"sonnet"` | [design] | mega | GLOBAL model fallback; real control is the per-sub-goal goal-file `Model:` field. Precedence: goal-file `Model:` > project cfg > this default. |
| - | mega.over_test | `false` | [design] | mega | GLOBAL scaffold-rigor default; real control is per-sub-goal `Done-mode: over-test`. |
| MEGAGOALS_ROOT | env-only | (none) | [impl] | mega | Root dir where mega-goal folders live; unset falls through to further path resolution in `lib/mega/mega.sh`. |
| MEGA_MERGE_PR_INFO_CMD | env-only | (none) | [impl] | mega | Override the command used to fetch PR info at merge time; called directly when set. |
| MEGA_MERGE_PR_FILES_CMD | env-only | (none) | [impl] | mega | Override the command used to list a PR's changed files at merge time (the `.kit.toml` auto-merge guard); called directly when set. |
| MEGA_MERGE_PR_HEAD_CMD | env-only | (none) | [impl] | mega | Test-only; never set in an unattended run. Override the command used to read the PR head SHA that `merge` pins with `--match-head-commit`; called directly when set. |
| MEGA_MERGE_PR_BASE_CMD | env-only | (none) | [impl] | mega | Test-only; never set in an unattended run. Override the command used to read a PR's base branch name at merge time; called directly when set. |
| MEGA_MERGE_PR_FETCH_CMD | env-only | (none) | [impl] | mega | Test-only; never set in an unattended run. Replaces the `git fetch` of `refs/pull/<n>/head` and the PR base branch, and the head comparison; called with `<pr> <sha> <base-branch>` and must print the base tip. |
| MEGA_MERGE_FETCH_TIMEOUT | env-only | `60` | [impl] | mega | Seconds the `merge` fetch of the PR head may run before it is killed and the merge is refused. |
| MEGA_MERGE_GATE_LEDGER | env-only | `$LIB_ROOT/gate/gate-ledger.sh` | [impl] | mega | Which `gate-ledger.sh` `mega-merge.sh` shells out to. |
| MEGA_MERGE_ROOT | env-only | the cwd's repo | [impl] | mega | Which repo `mega-merge.sh gate` reads for the ship-gate diff rules (the local HEAD, or the `--head` commit, against its merge base) and where `merge` fetches the PR head. |
| MEGA_GATE_DISPATCH | env-only | `1` | [impl] | mega | `1` dispatches a `gate` / `gate!` sub-goal like any other (grounded on the PR existing); `0` restores the stop-before-running behavior. |
| PANE_TAIL_JQ | env-only | `$ORCH_DIR/pane-tail.jq` | [impl] | mega | The jq formatter the multiplexer pane tail reads through; read-only by construction. |
| MEGA_BACKEND | env-only | `claude` | [impl] | queue | Runtime `orchestrate run` drives each sub-goal on: `claude` (one `claude -p` per sub-goal) or `orca`. The `--backend` flag wins. Any other value exits 64. No kit.toml key on purpose: a committed file must not switch a run onto another runtime. |
| QUEUE_PUSH_ONLY | env-only | `0` | [impl] | queue | `1` pushes the branch and stops without opening the PR (draft or ready per the run's own rule). |
| DWARVES_KIT_SKIP_DOC_PROJECTION | env-only | `0` | [impl] | gate | `1` skips the ship-gate's doc-projection check for a repo that has neither projection file; an escape hatch, never a default. |
| KIT_ALLOW_DEFAULT_PUSH | env-only | `0` | [impl] | gate | `1` in the environment of the Claude Code session (the hook's own env, set by a human at launch) lets the ship-gate pass a git push onto a default branch; a prefix on the command itself does not count. An escape hatch, never a default. |
| KIT_LANE_PROJECT_AT | env-only | (unset) | [impl] | gate | A git rev; when set, `lane-data.sh` reads the project `.kit.toml` lanes from the blob committed at that rev. The ship gate and `mega-merge.sh gate` set it to the merge base so a PR cannot switch its own lane gates. |
| KIT_FLOOR_CONFIG_AT | env-only | (unset) | [impl] | gate | A git rev; set only by `ship_rule_floor` from its optional 7th argument (the mega gate's PR-head mode passes the base-branch tip). `lane-classify.sh floor` then reads hard-path exemptions and `lane-data.sh` adds the `extra_hard_paths` committed at that rev, so a PR cannot pick an old base to loosen the floor. The hook path passes it empty. |
| KIT_FLOOR_SQLI_CARVEOUT | env-only | (unset) | [impl] | gate | `1` turns on the data-loss scan's canonical SQL injection literal carve-out in `lane-classify.sh floor`. Set only by `ship_rule_floor`; `battery-gate.sh` and `proof-ledger.sh` pass `0` so they stay on the raw scan. |
| DWARVES_KIT_SKIP_REGISTRY_FRESHNESS | env-only | `0` | [impl] | gate | `1` skips the ship-gate's `docs/reference/FEATURES.md` freshness arm, which regenerates the projection when a push edits one of its inputs; an escape hatch, never a default. |
| DWARVES_KIT_SKIP_CODEX_PIN | env-only | `0` | [impl] | gate | `1` skips the ship-gate's Codex hook-pin arm: a push that moves a hook script or `hooks/codex-hooks.json` runs `lib/codex/repin.sh check` against the pushed commit and blocks on a stale pin. |
| MEGA_MERGE_GH | env-only | `gh` | [impl] | mega | Override the `gh` binary/wrapper used for PR ops at merge. |
| BACKLOG_LIB | env-only | `$LIB_ROOT/board/backlog.sh` | [impl] | mega | Which `backlog.sh` `orchestrate.sh` shells out to for wave admission reads. |
| PANE_VIEWER | env-only | `auto` | [impl] | mega | Which terminal-viewer surface to push-open on wave spawn. |
| TMUX_CMD | env-only | `tmux` | [impl] | mega | Override the tmux binary `orchestrate.sh` drives for wave panes. |
| TMUX_SESSION | env-only | (none) | [impl] | mega | Override the tmux session name for a mega run; unset falls to `_mux_session_name` derivation. |
| TIER4_CORPUS | env-only | `""` (empty) | [impl] | mega | Override the corpus path used by Tier-4 close checks. |
| WAVE_MERGE_CMD | env-only | `$LIB_ROOT/goal/mega-merge.sh merge` | [impl] | mega | Override the merge command a completed wave invokes. |
| WAVE_MERGE_LANE | env-only | `full` | [impl] | mega | Override the risk lane used at wave-merge time. |
| WAVE_POLL_SECS | env-only | `0.2` | [impl] | mega | Polling interval while waiting for wave admission. |
| MEGA_TICK_GH_TIMEOUT_S | env-only | `30` | [impl] | mega | Seconds `mega tick`'s one `gh pr view` may run (through `timeout` or `gtimeout`; unbounded when neither exists). |
| MEGA_TICK_LOCK_WAIT_SECS | env-only | `10` | [impl] | mega | Seconds `mega tick` waits for the shared `flip.lock` before exit 7; `0` or a decimal, polled every 0.2 s. |

### queue (single-goal driver, `lib/queue/queue.sh`)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| TERMINAL_MUX | env-only | `tmux` | [impl] | queue | Which multiplexer the single-goal queue drives; `tmux` is the only value supported today. |
| MUX_CMD | env-only | `$TERMINAL_MUX` | [impl] | queue | Override the multiplexer binary. |
| QUEUE_MUX_SESSION | env-only | `dk-queue` | [impl] | queue | tmux session name the queue drives. |
| QUEUE_CLAUDE_CMD | env-only | `claude` | [impl] | queue | Override the Claude CLI binary the queue launches. |
| QUEUE_CLAUDE_FLAGS | env-only | `--dangerously-skip-permissions` | [impl] | queue | Flags passed to the launched Claude CLI. |
| QUEUE_POLL_SECS | env-only | `15` | [impl] | queue | Polling interval for queue status. |
| QUEUE_TIMEOUT_SECS | env-only | `7200` | [impl] | queue | Max time a queue item may run. |
| QUEUE_RETRY_SLEEP_SECS | env-only | `1800` | [impl] | queue | Sleep before retrying a failed queue item. |
| QUEUE_STARTUP_SECS | env-only | `20` | [impl] | queue | Grace period for the launched session to start. |
| QUEUE_SUBMIT_SETTLE_SECS | env-only | `2` | [impl] | queue | Settle time after submitting a prompt. |
| QUEUE_BOARD_CMD | env-only | `board` | [impl] | queue | Override the board CLI command name. |
| QUEUE_JOURNAL | env-only | `${DWARVES_KIT_LOG_DIR:-$HOME/.claude/dwarves-kit/logs}/queue-journal.tsv` | [impl] | queue | Path to the queue's TSV journal. |
| QUEUE_ALLOWED_POINTER_GLOB | env-only | `_meta/megagoals/* .claude/goals/*` | [impl] | queue | Glob allowlist for pointer files the queue may submit. |
| QUEUE_GOAL_CHAR_LIMIT | env-only | `4000` | [impl] | queue | `/goal` char ceiling; an over-budget pointer fails fast before a window opens. |
| QUEUE_WAIT_POLL_SECS | env-only | `5` | [impl] | queue | Poll interval (seconds) for the `queue wait` verb. |
| QUEUE_BEAT_STALE_SECS | env-only | `600` | [impl] | queue | Beat age past which the conductor is presumed gone. |
| QUEUE_BEAT_DEAD_SECS | env-only | `3600` | [impl] | queue | Beat age past which the reaper writes a verdict. |
| QUEUE_MAX_STALLS | env-only | `3` | [impl] | queue | Stalls before a slug is quarantined (empty retry_after). |
| QUEUE_COOLDOWN_SECS | env-only | `1800` | [impl] | queue | Breaker cooldown before an `error` row is re-picked. |
| QUEUE_NOPROGRESS_TRIP | env-only | `3` | [impl] | queue | Consecutive no-progress runs that trip the breaker. |
| QUEUE_SAMEERROR_TRIP | env-only | `5` | [impl] | queue | Consecutive `error` runs that trip the breaker. |
| QUEUE_RETRY_JITTER_MIN | env-only | `5` | [impl] | queue | Floor (minutes) of the jittered retry window after a stall. |
| QUEUE_RETRY_JITTER_SPAN | env-only | `11` | [impl] | queue | Span (minutes) of the jittered retry window after a stall. |
| QUEUE_PR_READY | env-only | `0` | [impl] | queue | `1` opens a normal PR; `0` keeps the unattended draft-PR default. |
| QUEUE_MAX_TOOL_CALLS | env-only | `0` | [impl] | queue | Per-row ceiling on the run's self-reported TOOL_CALLS (`0` = off). |
| QUEUE_MAX_TOTAL_TOOL_CALLS | env-only | `0` | [impl] | queue | Queue-wide TOOL_CALLS ceiling across rows this run (`0` = off). |
| QUEUE_SANITIZE_PROMPT | env-only | `0` | [impl] | queue | `1` treats the pointer body as untrusted (SPEC-223 XPIA pass); implied by `--from-boards`. |
| QUEUE_MAX_PROMPT_CHARS | env-only | `20000` | [impl] | queue | `lib/queue/sanitize.sh`: max prompt chars accepted before the pointer is rejected. |
| QUEUE_PROTECTED_GLOBS | env-only | `.claude/* CLAUDE.md AGENTS.md .github/* _meta/BACKLOG.md` | [impl] | queue | `lib/queue/sanitize.sh`: protected-path globs a gated run may not write. |
| QUEUE_PERL_CMD | env-only | `perl` | [impl] | queue | `lib/queue/sanitize.sh`: perl binary override for the sanitize pass. |

### board

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| BACKLOG_FILE | env-only | `$BACKLOG_DIR/../../_meta/BACKLOG.md` | [impl] | board | Override which `BACKLOG.md` the CLI reads/writes. |
| BACKLOG_ID_RE | env-only | `[A-Z]+-[0-9]+` | [impl] | board | Regex for what counts as a backlog item ID. |
| KIT_BOARDS_REGISTRY | env-only | `<repo-root>/_meta/boards.txt` | [impl] | board | Override the boards registry every reader uses: `board all|queue|mirror|status|writeback`, `board-mirror-cleanup.py`, `lib/mega/runs-dashboard.py`, `lib/reflect/propose.py` (its `LEARN_PROPOSE_COCKPIT` still wins). Beats the repo-root default, loses to `--registry`. |
| DWARVES_BOARD_CONFIG | env-only | `config data path config board.json` (read only when the file exists) | [impl] | board | `lib/sync/sweep/board-health` and `lib/adapters/hermes/link.py`: JSON file that supplies `board health run` and `board brief run` flags. `--config FILE` beats it; command-line flags come after and win. A bad file is a usage error. |
| DWARVES_HERMES_LINKS | env-only | `config data path state hermes-links.json` | [impl] | board | `lib/adapters/hermes/link.py`: path of the file `board hermes link` records each Hermes profile link in (profile, cluster rail, hub, boards, skills digest). |

### sync (two-way spoke mirror, `board sync` -> `lib/sync/backlog_sync.py`)

All resolved in `board.sh cmd_sync` via `kit_config_get` at invocation and
passed to the python engine as flags (the engine reads no TOML; ADR-0034
single-reader fence). One env var, `KIT_ADAPTERS_DIR`; per-repo values live in `.kit.toml [sync]`.

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | sync.apps | `""` (sync off) | [impl] | sync | Comma list of apps to sync to (`reminders,notion,hermes,multica,notion-taskboard`); the plugin mechanism. Legacy aliases `surfaces` and `sources` still read as fallbacks (renamed 2026-07-16 for plain vocabulary; `sources` also collided with SPEC-002's board-side inputs). `notion-taskboard` is a one-way, insert-only push, not part of the two-way mesh. `notion-taskboard-pull` is the opposite posture, a read-only intake FROM a foreign board; it runs alone and the engine refuses an invocation that lists it beside any other app. |
| - | sync.mode | `"manual"` | [impl] | sync | `manual` (default) or `cron`. Read by `lib/sync/deploy/macos/install` (kit ID-289): a repo must set `mode = "cron"` before that installer will render or load a per-repo scheduled-sync LaunchAgent; any other value is a clean refusal, not a silent fallthrough. Not read by `board.sh cmd_sync` itself -- manual `board sync` runs are unaffected by this key. ALSO re-read live by the installed `board-sync-cron` launcher on every scheduled run: flipping `mode` back to `"manual"` after install makes the next scheduled run skip cleanly (exit 0, logged) rather than silently keep syncing against a config that says it shouldn't. |
| KIT_ADAPTERS_DIR | env-only | `lib/adapters/` of the running kit | [impl] | sync | `lib/sync/adapters.py` and `lib/sync/adapters.sh`: the one directory the adapter loader scans (an absolute path; empty or relative exits 1). It replaces the in-tree directory, it does not add to it, and no config key selects it. It has the trust of `PATH`: it picks code that runs with the caller's environment, so never point it at a path a project or another account can write. |
| - | sync.interval_secs | `3600` | [impl] | sync | Cron LaunchAgent `StartInterval` seconds, read by `lib/sync/deploy/macos/install` as the default cadence for `mode = "cron"`; `--interval-secs N` overrides it for one install run. |
| - | sync.reminders_list | `"Backlog"` | [impl] | sync | Apple Reminders list name. |
| - | sync.notion_db | `""` | [impl] | sync | Bind an existing Notion database id. |
| - | sync.notion_title | `""` | [impl] | sync | Title of the Notion board `board sync` creates at bootstrap. Empty means `Backlog`. Binding an existing board by `notion_db` never reads it. |
| - | sync.notion_parent | `""` | [impl] | sync | Notion page id to create the board under (bootstrap). |
| - | sync.hermes_target | `""` | [impl] | sync | Where the hermes instance lives: an ssh host, `local`, or `sudo:<user>` for an instance owned by another uid on this host. No default: unset aborts the sync. |
| - | sync.hermes_home | `""` | [impl] | sync | HERMES_HOME of the kanban store to sync against. |
| - | sync.hermes_board | `""` | [impl] | sync | Kanban board slug, on reads as well as writes. Empty uses the instance's own current board, which is mutable global state. |
| - | sync.hermes_assignee | `""` | [impl] | sync | Profile every relayed task is assigned to. Empty leaves tasks unassigned, so no worker picks them up. |
| - | sync.hermes_workspace | `""` | [impl] | sync | Workspace for every relayed task, e.g. `dir:/path/outbox/{id}`. `{id}` is the board id, so each task gets its own directory. Empty means the CLI default, `scratch`, which is deleted on completion. |
| - | sync.scope_exit_cap | `20` | [impl] | sync | Max rows one run may close on an app when a filter changes; `--allow-scope-exit N` is the one-run override. |
| - | sync.archive_file | `""` | [impl] | sync | Board archive a closed row moves to; empty means `BACKLOG-archive.md` beside the board, and a relative path resolves against the board's directory. A linked spoke card closes only when its id sits there with a closed status, capped at 20 closes a tick (`--allow-archived-closes N` overrides one run). |
| - | sync.reminders_only_tags | `""` | [impl] | sync | Down-filter: a row must carry one of these tags to appear on reminders. |
| - | sync.reminders_skip_tags | `""` | [impl] | sync | Down-filter: a row carrying any of these tags never appears on reminders. |
| - | sync.reminders_intake | `""` (all) | [impl] | sync | Up-filter for foreign reminders items: `all`, `tagged:<tag>`, or `none`. |
| - | sync.notion_only_tags | `""` | [impl] | sync | Down-filter: a row must carry one of these tags to appear on notion. |
| - | sync.notion_skip_tags | `""` | [impl] | sync | Down-filter: a row carrying any of these tags never appears on notion. |
| - | sync.notion_intake | `""` (all) | [impl] | sync | Up-filter for foreign notion items: `all`, `tagged:<tag>`, or `none`. |
| - | sync.hermes_only_tags | `""` | [impl] | sync | Down-filter: a row must carry one of these tags to appear on hermes. |
| - | sync.hermes_skip_tags | `""` | [impl] | sync | Down-filter: a row carrying any of these tags never appears on hermes. |
| - | sync.hermes_intake | `""` (all) | [impl] | sync | Up-filter for foreign hermes items: `all`, `tagged:<tag>`, or `none`. |
| - | sync.multica_only_tags | `""` | [impl] | sync | Down-filter: a row must carry one of these tags to appear on multica. |
| - | sync.multica_skip_tags | `""` | [impl] | sync | Down-filter: a row carrying any of these tags never appears on multica. |
| - | sync.multica_intake | `""` (all) | [impl] | sync | Up-filter for foreign multica items: `all`, `tagged:<tag>`, or `none`. |
| - | sync.notion_taskboard_db | `""` | [impl] | sync | Target Notion database id for the one-way insert-only Task Board push. Tenant id: lives in the consumer repo's `.kit.toml`, never here. Required when `notion-taskboard` is in `apps`. |
| - | sync.notion_taskboard_status_map | `""` | [impl] | sync | `board-state=OptionName` comma map to the team board's OWN Status options, e.g. `queued=Backlog,executing=In progress,parked=Waiting,shipped=Done`. `dropped` is skipped by default (never pushed). |
| - | sync.notion_taskboard_status_default | `""` | [impl] | sync | Status option for board states absent from the map (e.g. claimed/speccing/validated); without it, an unmapped state is a hard, guided error rather than a guess. |
| - | sync.notion_taskboard_priority_map | `""` | [impl] | sync | `tag=Option` map for Priority, e.g. `u-hi=P0,u-mid=P1,u-lo=P2` (derived from a row's `#u-*` tag). |
| - | sync.notion_taskboard_weight_map | `""` | [impl] | sync | `tag=Value` map for Weight, e.g. `f-hi=2,f-mid=5,f-lo=13` (from a row's `#f-*` tag). Optional. |
| - | sync.notion_taskboard_owner | `""` | [impl] | sync | Owner value set on create (a people-prop user id by default). Tenant id: consumer repo only. |
| - | sync.notion_taskboard_props | `""` | [impl] | sync | JSON overriding the target prop NAMES `{title,status,priority,weight,owner,notes}` (defaults Task/Status/Priority/Weight/Owner/Notes). |
| - | sync.notion_taskboard_types | `""` | [impl] | sync | JSON overriding the target prop TYPES `{status,priority,weight,owner}` (defaults status/select/number/people). |
| - | sync.notion_taskboard_only_tags | `""` | [impl] | sync | Down-filter: a row must carry one of these tags to be pushed to the Task Board. |
| - | sync.notion_taskboard_skip_tags | `""` | [impl] | sync | Down-filter: a row carrying any of these tags is never pushed to the Task Board. |
| - | sync.notion_taskboard_pull_db | `""` | [impl] | sync | Source Notion database id for the read-only Task Board intake. Tenant id: consumer repo only. The engine refuses the run if this equals `notion_db` or `notion_taskboard_db`, because those apps write. |
| - | sync.notion_taskboard_pull_props | `""` | [impl] | sync | JSON overriding the source prop NAMES `{title,status,notes,queue}` (defaults Task/Status/Notes/Agent Queue). |
| - | sync.notion_taskboard_pull_done_option | `""` (Done) | [impl] | sync | Status option treated as done and therefore never pulled. |

### session (incl. session-intel / skill-curator, prefix `SKILL_CURATOR_*`)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| SESSION_REPORT_URL | session_report.url | `""` | [impl] | session | vps-mon base URL `session-report` posts to. `--url` beats the env, the env beats the key. Empty everywhere: exit 2 with a one-line message, nothing sent. Read through `kit_config_get_root` (a project `.kit.toml` never sets it). |
| - | session_report.host_id | `""` | [impl] | session | The host id `session-report` signs and sends. Empty means the local short hostname. Read through `kit_config_get_root`. |
| SESSION_REPORT_HMAC_KEY | session_report.hmac_key_cmd | `""` | [impl] | session | The env var holds the snapshot HMAC key. When it is unset, the key is the stdout of the command in `hmac_key_cmd` (argv split like shlex, never a shell). Neither set: `--snapshot` exits 2. The kit holds no vault reference. Read through `kit_config_get_root`. |
| SESSION_REPORT_HB_TOKEN | session_report.hb_token_cmd | `""` | [impl] | session | The env var holds the heartbeat token. When it is unset, the token is the stdout of the command in `hb_token_cmd`. Neither set: exit 2 with a one-line message. Read through `kit_config_get_root`. |
| HARVEST_STATE_DIR | env-only | `config data path state harvest` | [impl] | session | Harvest state dir: the `--stop-trigger` counter and lock, the detached-child payload handoff, and the sweep's cursor, ledgers and patterns. `--dry-run` points it at a throwaway overlay. |
| HARVEST_LEDGER | env-only | `<repo root>/_meta/learned-ledger.md` | [impl] | session | The ledger `hooks/harvest.sh` appends queued learnings to. Env-only because hooks never read `kit.toml`. |
| HARVEST_GLOSSARIES | env-only | `<repo root>/learning/*/GLOSSARY.md` | [impl] | session | Colon-separated glossary files the harvest dedups against. Empty falls back to the default. |
| HARVEST_EXTRACTOR | env-only | `claude -p --model haiku --setting-sources project` | [impl] | session | The model command of `hooks/harvest.sh`: the prompt on stdin, a JSON array on stdout, split like shlex and never run through a shell. Tests point it at a stub. |
| HARVEST_FUZZY_THRESHOLD | env-only | 0 | [impl] | session | Also drop a candidate within this edit distance of a known slug. Zero, a negative number, or a non-number turns it off. |
| HARVEST_MAXCHARS | env-only | 12000 | [impl] | session | How many trailing characters of the session transcript the harvest sends to the model. Zero keeps all of it. |
| HARVEST_LABLOG_DRAFT | env-only | `<repo root>/_meta/.lab-log-draft.md` | [impl] | session | The staging file `--lab-log` appends its LAB_LOG draft to. It never writes `LAB_LOG.md`. |
| HARVEST_MIN_INTERVAL | env-only | 3600 | [impl] | session | Seconds between two harvests (one stamp for the ledger harvest, one for `--lab-log`). Zero or less turns the debounce off. |
| HARVEST_SYNC | env-only | off | [impl] | session | `1`/`true`/`yes`/`on` runs the no-flag and `--lab-log` harvests inline instead of in a detached child, so a test can read the result. |
| HARVEST_STOP_TRIGGER | env-only | off | [impl] | session | `1`/`true`/`yes`/`on` enables `--stop-trigger`, the opt-in harvest on every Nth Stop event. |
| HARVEST_STOP_N | env-only | 10 | [impl] | session | The Stop event interval of `--stop-trigger`, counted per session. Less than one means one. |
| HARVEST_STOP_SYNC | env-only | off | [impl] | session | `1`/`true`/`yes`/`on` runs a `--stop-trigger` fire inline instead of in a detached child. |
| SKILL_CURATOR_STATE_DIR | env-only | `config data path state skill-curator` | [impl] | session | Root of the skill-curator tool's state (ledger, lock, log, config). |
| SKILL_CURATOR_PROPOSALS_DIR | env-only | `config data path state skill-proposals` | [impl] | session | Where drafted skill proposals land. |
| SKILL_CURATOR_SKILLS_DIR | env-only | `$HOME/.claude/skills` | [impl] | session | Where curated/promoted skills are written. |
| SKILL_CURATOR_CONFIG | env-only | `$SKILL_CURATOR_STATE_DIR/config.toml` | [impl] | session | skill-curator's own config file (a separate file, not `kit.toml`). |
| SKILL_CURATOR_SETTINGS | env-only | `$HOME/.claude/settings.json` | [impl] | session | Which `settings.json` the skill-curator installer patches. |
| SKILL_CURATOR_MEMORY_LEDGER | env-only | `""` | [impl] | session | Path to the learning ledger surface.sh cross-references; feature is off if unset. |
| SKILL_CURATOR_CURATOR_CMD | env-only | (real `claude -p`) | [impl] | session | Override the curator's model-invocation command (test injection point). |
| SKILL_CURATOR_REVIEWER_CMD | env-only | (real `claude -p`) | [impl] | session | Override the async reviewer's model-invocation command. |
| DWARVES_KIT_SESSION_MARKER | env-only | `/tmp/.dwarves-kit-session-start-<session_id>` (fallback `ppid<PPID>`) | [impl] | session | Path of the session-start marker file; markers older than a day are swept, an override skips the sweep. |
| KIT_CTX_WARN_TOKENS | env-only | `200000` | [impl] | session | Live-context token count at which the context-budget hook's advisory notice fires (SPEC-255). Ignored when a `KIT_CTX_*_PCT` variable is set. On a true 200k-window model, lower it (for example 130000) or the hook never speaks. |
| KIT_CTX_STRONG_TOKENS | env-only | `250000` | [impl] | session | Live-context token count at which the context-budget hook escalates to a directive notice (SPEC-255). Ignored when a `KIT_CTX_*_PCT` variable is set. |
| KIT_CTX_WARN_PCT | env-only | unset (`65` once legacy mode is on) | [impl] | session | Legacy, backward compatibility only: setting this or `KIT_CTX_STRONG_PCT` switches the context-budget hook to percent-of-window thresholds; the advisory notice fires at this percent (SPEC-255). |
| KIT_CTX_STRONG_PCT | env-only | unset (`70` once legacy mode is on) | [impl] | session | Legacy, backward compatibility only: the percent of the window at which the context-budget hook escalates to a directive notice (SPEC-255). |
| KIT_CTX_WINDOW | env-only | auto (`200000`, or `1000000` for a `1m`-marked model) | [impl] | session | Context window size for the legacy percentage mode only; alone it does not switch modes (SPEC-255). |
| KIT_UPDATE_CHECK | env-only | `1` | [impl] | update_check | `0` turns the SessionStart newer-release notice off. The module toggle `modules.update_check` does the same per project or operator. |
| KIT_UPDATE_CHECK_URL | env-only | `https://raw.githubusercontent.com/dwarvesf/dwarves-kit/master/VERSION` | [impl] | update_check | Where `kit-update-notice.sh` fetches the latest VERSION (2s cap, at most once per 24h). A `file://` URL is the test seam. |
| KIT_UPDATE_STATE_DIR | env-only | `config data path cache update-notice` | [impl] | update_check | Holds `cache.json` (`{checked_at, latest}`), the 24h throttle for the fetch. |
| UI_VERIFY_HOME | env-only | `config data path cache ui-verify` | [impl] | (none) | Not a declared module: `lib/ui-verify` has no row in `lib/config/modules.tsv`, so the module-home lints do not cover it; its proof is `tests/test-ui-acceptance-verifier.sh` and its spec under `docs/specs/`. A module row would need an opt-in toggle, which this slice does not add. The install root of `lib/ui-verify/run.mjs`: the pinned Playwright install and its browser cache (`<root>/browsers`). Operator-installed, never touched by the runner; `--doctor` reads it. Never the kit checkout or the target repo. |
| SESSION_AUDIT_CMD | env-only | `claude -p --model <M> --allowedTools Bash,Read,Grep,Glob --output-format json` | [impl] | session | Agent runtime `session audit run` pipes its rendered prompt to; tests inject fixtures here. |
| SESSION_AUDIT_DATE | env-only | (today) | [impl] | session | Report-date override (YYYY-MM-DD) for deterministic tests. |

### gate

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | gate.proof_of_done | `false` | [impl] | gate | `hooks/ship-gate.sh` proof-of-done check (ADR-0025), read through `lib/gate/gate-policy.sh`. Opt-in: on only when the key resolves to `true` (project `.kit.toml` > operator overlay > kit root). Off, the hook logs `OFF-BY-CONFIG` and passes. The `docs/verification/README.md` marker still has to exist for the gate to engage at all. A project `false` over an operator `true` applies once `.kit.toml` is committed and clean. |
| - | gate.lane_gates | `false` | [impl] | gate | `hooks/ship-gate.sh` lane x phase required-gate check and the no-`Lane:` refusal in adopted repos (ADR-0024), same resolver and opt-in rule as `gate.proof_of_done`. Advisories keep printing. |
| - | gate.understanding_gate | `false` | [impl] | gate | `hooks/anti-rationalization.sh` (ADR-0031). Off, the Stop hook logs `OFF-BY-CONFIG` and exits 0 before matching; resolved through `lib/gate/gate-policy.sh` against the session repo root. |
| - | gate.commit_format | `false` | [impl] | gate | `hooks/commit-format.sh` commit-subject lint. Off, the hook logs `OFF-BY-CONFIG` and exits 0 before linting; resolved through `lib/gate/gate-policy.sh` against the session repo root. |
| - | gate.board_row_gate | `true` | [impl] | gate | `hooks/board-row-gate.sh` new-board-row check. The one `[gate]` key that defaults ON (`DEFAULT_ON` in `lib/gate/gate-policy.sh`, plus the kit-root `kit.toml`). A repo opts out with `false` in its `.kit.toml`, applied once the file is committed and clean; off, the hook logs `OFF-BY-CONFIG` and passes. Resolved through `lib/gate/gate-policy.sh` against the commit's repo root, asked only when the commit adds a new row. |
| - | gate.review_verdict | `true` | [impl] | gate | `hooks/ship-gate.sh` review-verdict rule (`ship_rule_review_verdict` in `lib/gate/ship-rules.sh`). Reads the LAST canonical verdict line (`SHIP`, `FIX THEN SHIP`, `DO NOT SHIP`, as `### Verdict: ...`) inside the branch spec's `## Review` section(s); `DO NOT SHIP` refuses the push or `gh pr create` with exit 2, and re-running `/kit:review` replaces the section and clears it. No `## Review` section, no verdict, or an unreadable spec passes. Defaults ON (`DEFAULT_ON` in `lib/gate/gate-policy.sh`, plus the kit-root `kit.toml`); a repo opts out with `false` in a committed `.kit.toml`, read at the merge base so a push cannot switch off its own check; off, the hook logs `OFF-BY-CONFIG` and passes. |
| - | lane.tiny.phases | `["build", "review"]` | [impl] | gate | Phases the `tiny` lane plans, in plan order, read by `lib/gate/lane-data.sh`. One-line array; a malformed value makes the lane unknown (fail closed). A committed project `.kit.toml` may override it; an unknown phase name is ignored with a stderr line. |
| - | lane.tiny.light | `["build", "review"]` | [impl] | gate | Phases of `tiny` that run light instead of required. A phase in `phases` and not in `light` is required. An override that sets `phases` without `light` has no light phases. |
| - | lane.normal.phases | `["think", "spec", "validate", "design-record", "test-plan", "build", "review", "docs", "ship"]` | [impl] | gate | Phases the `normal` lane plans, in plan order, read by `lib/gate/lane-data.sh`. One-line array; a malformed value makes the lane unknown (fail closed). A committed project `.kit.toml` may override it; an unknown phase name is ignored with a stderr line. |
| - | lane.normal.light | `["think", "design-record", "test-plan", "docs"]` | [impl] | gate | Phases of `normal` that run light instead of required. A phase in `phases` and not in `light` is required. An override that sets `phases` without `light` has no light phases. |
| - | lane.full.phases | `["think", "design", "design-critique", "ui-design", "spec", "validate", "design-record", "test-plan", "build", "review", "docs", "ship", "reflect"]` | [impl] | gate | Phases the `full` lane plans, in plan order, read by `lib/gate/lane-data.sh`. One-line array; a malformed value makes the lane unknown (fail closed). A committed project `.kit.toml` may override it; an unknown phase name is ignored with a stderr line. |
| - | lane.full.light | `["ui-design"]` | [impl] | gate | Phases of `full` that run light instead of required. A phase in `phases` and not in `light` is required. An override that sets `phases` without `light` has no light phases. |
| - | lane.bug.phases | `["test-plan", "build", "review", "ship", "debug"]` | [impl] | gate | Phases the `bug` lane plans, in plan order, read by `lib/gate/lane-data.sh`. One-line array; a malformed value makes the lane unknown (fail closed). A committed project `.kit.toml` may override it; an unknown phase name is ignored with a stderr line. |
| - | lane.bug.light | `["test-plan", "ship"]` | [impl] | gate | Phases of `bug` that run light instead of required. A phase in `phases` and not in `light` is required. An override that sets `phases` without `light` has no light phases. |
| - | lane.backfill.phases | `["think", "spec", "validate", "review", "docs"]` | [impl] | gate | Phases the `backfill` lane plans, in plan order, read by `lib/gate/lane-data.sh`. One-line array; a malformed value makes the lane unknown (fail closed). A committed project `.kit.toml` may override it; an unknown phase name is ignored with a stderr line. |
| - | lane.backfill.light | `["think", "spec", "validate", "review"]` | [impl] | gate | Phases of `backfill` that run light instead of required. A phase in `phases` and not in `light` is required. An override that sets `phases` without `light` has no light phases. |
| - | lanes.default | `"normal"` | [impl] | gate | The lane `lib/classify/lane-classify.sh` returns when no rule picks another. A project value applies only when `.kit.toml` is committed and clean. |
| - | lanes.extra_hard_paths | `""` | [impl] | gate | ERE over changed paths that ADDS to the built-in hard paths the ship-gate floor checks; never removes one. Read as the union of every layer, including the HEAD copy of the project file. |
| DWARVES_KIT_SKIP_BOARD_ROW_GATE | env-only | `0` | [impl] | gate | `1` switches off `hooks/board-row-gate.sh`, the PreToolUse check that blocks a commit adding a new board row without a `board-row-ok: <reason>` line. Read from the session environment, so an inline command prefix cannot set it; an operator escape hatch, never a default. |
| DWARVES_KIT_PRINT_CDDIR | env-only | `0` | [impl] | gate | Debug: print the resolved cwd/repo-root and exit. |
| DWARVES_KIT_INVOCATION_CWD | env-only | (unset; `hooks/anchor-root.sh` exports it) | [impl] | gate | The hook's true invocation cwd, saved by `hooks/anchor-root.sh` before it cds to the repo root. `hooks/ship-gate.sh` reads it when the payload carries no `.cwd`, to resolve a relative embedded `cd`. Set by the wrapper, never by an operator. |
| KIT_ROOT | env-only | `$SCRIPT_ROOT` | [impl] | gate | Mixed usage: most files compute this internally from `BASH_SOURCE`, not the environment; `lib/gate/proof-table-gen.sh` alone treats it as an operator-settable override, defaulting to `$SCRIPT_ROOT`. |

### prose_rag / money_gate

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| PROSE_RAG_INJECT | env-only | unset (hook inert) | [impl] | prose_rag | The engine's own opt-in master switch for the recall-inject hook , deliberately NOT `modules.prose_rag` (that toggle only gates hook *install*, this gates whether the installed hook actually fires). |
| PROSE_RAG_CORPUS | env-only | unset (index skips clean) | [impl] | prose_rag | Colon-separated corpus dirs/files for `prose-rag index` (adapter-default invariant: no personal path in the kit). Unset with no `--corpus` = unconfigured consumer -> `index` exits 0, db untouched (the shipped kit-weekly `prose-rag-index` job stays silent-green). Under launchd, supplied via `~/.config/kit-weekly/env`. |
| MONEY_GATE_REPOS | env-only | (unset) | [impl] | money_gate | Colon-separated list of repo names the guard treats as financial; hook is inert (exits 0) without it. |
| MONEY_GATE_STRICT | env-only | (unset) | [impl] | money_gate | A truthy spelling (`1`/`true`/`yes`/`on`, trimmed, case-insensitive) upgrades the guard from log-only to a PreToolUse `ask`; anything else stays log-only. |
| MONEY_GATE_LOG | env-only | `config data path state money-gate.log` | [impl] | money_gate | Log destination for every fired edit. The default applies only when the var is unset; a set-but-empty or slashless value writes no log. |
| PROSE_RAG_BIN | env-only | `ctx` on PATH, else `prose-rag` | [consumer] | prose_rag | Path to the recall engine (context-kit fills this: `cargo install --path src/ctx`; the engine folded into `ctx` and `prose-rag` is the kept-forever alias, same `index|query|hook` argv). `bin/prose-rag` is an adapter and resolves the same order `config seams` reports for the `binary` kind: `${PROSE_RAG_BIN:-}` if set must be an executable regular file, else `ctx` on PATH, else `prose-rag` on PATH. Unset with nothing on PATH means the overlay is not installed, not an error. |
| PROSE_RAG_SHIM_ACTIVE | env-only | (unset) | [impl] | prose_rag | Recursion guard set by `bin/prose-rag` before it execs the resolved engine. The kit installer puts a PATH wrapper named `prose-rag` that execs this shim, so without the marker `command -v prose-rag` would resolve to the shim itself. Internal: nothing sets it by hand. |

### precedent (`precedent find` inventory surface, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| PRECEDENT_REGISTRY | precedent.registry | `${XDG_CONFIG_HOME:-$HOME/.config}/dwarves-kit/inventory.txt` | [consumer] | precedent | Registry file of extra `<kind> <path> [label=NAME] [depth=N]` scan locations (`repo\|scripts\|skills\|crons\|memory\|learnings\|exec\|commands\|agents`) for `precedent find --surface inventory\|all` and `precedent index`. Resolution: `--registry` flag > this env var > `kit_config_get_root precedent.registry` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because registry rows widen the roots `--explain` may read and a project toml rides inside an untrusted PR, `kit-config.sh:75-90`) > the XDG default path shown here (read by `inventory.py` itself, not the resolver). Empty/missing registry means built-in scan only. |

### intake (`intake gate` decision stores, no install module)

No command, skill or hook in this kit calls `intake gate`; the callers are an operator's own intake skills (see `lib/README.md`).

Every row resolves with `kit_config_get_root` (the operator `kit.toml` or the kit-root
`kit.toml` ONLY; a project `.kit.toml` is never read for any of them because two name a
command the verb executes and two name a path outside the repo, and a project toml rides
inside an untrusted pull request, `kit-config.sh:75-90`). Each store belongs to the operator,
so every default is empty: an unset key, a command not on PATH, or a path that does not exist
SKIPS that source with a stderr line and a `skipped` row, and never fails the gate.

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | decide.backend | `"none"` | [impl] | decide | `jev`, `openai`, `clef`, or `none`. `none` sends nothing and leaves every kit step unchanged. `openai` is a stub answering `unsupported` until the vendor publishes its request shape. `clef` is the Cloudflare Workers AI fallback; it needs `decide.clef_account` and the token named by `decide.clef_token_env`. Resolved with `kit_config_get_root` (a project `.kit.toml` is never read: the block names a credential source and authorizes egress). |
| - | decide.mode | `"shadow"` | [impl] | decide | `shadow` logs beside the caller's own decision and never acts; `decide` runs as shadow for `wrap-7b`, the only point. Root-only. |
| - | decide.points | `""` | [impl] | decide | Space-separated enabled decision points. Empty means nothing leaves the host. The one point today is `wrap-7b`. Root-only. |
| - | decide.timeout_ms | `"1500"` | [impl] | decide | Per-call timeout in milliseconds. Unset defaults to 1500, or 3000 when the backend is `clef` (Clef's p50 is about 1.1 s with a heavier tail). Below 1500 clamps up (the vendor trial's security screen), above 10000 clamps down. Root-only. |
| - | decide.jev_model | `"jev-1.13.0"` | [impl] | decide | Pinned model name, never a `latest` alias. Root-only. |
| - | decide.openai_model | `""` | [reserved] | decide | Unused while the `openai` backend is a stub. Root-only. |
| - | decide.jev_token_env | `"JEV_API_TOKEN"` | [impl] | decide | The NAME of the env var holding the Jev token (`^[A-Za-z_][A-Za-z0-9_]*$`). The token never sits in a file, argv, a log, or stdout. Root-only. |
| - | decide.jev_token_cmd | `""` | [impl] | decide | Optional command that prints the Jev token, used only when the env var named by `decide.jev_token_env` is empty, for hosts that keep secrets out of the shell env. Split on whitespace and run without a shell (no quotes, globs or expansion); the first word must be an absolute path. stdin from `/dev/null`, stderr dropped, own process group killed (TERM, then KILL) after 10 s, output capped at 4096 bytes; stdout minus one trailing newline is the token. A failure, timeout, empty or oversized output or a token that fails the shape check gives `no_token`. The output is never logged or printed. Root-only. |
| - | decide.openai_token_env | `"OPENAI_API_KEY"` | [reserved] | decide | Same rule as `decide.jev_token_env`, unused while the `openai` backend is a stub. Root-only. |
| - | decide.openai_token_cmd | `""` | [reserved] | decide | Same rule as `decide.jev_token_cmd`, unused while the `openai` backend is a stub. Root-only. |
| - | decide.clef_model | `"clef"` | [impl] | decide | `clef` or `clef-flash`; any other value falls back to `clef`. Root-only. |
| - | decide.clef_account | `""` | [impl] | decide | The Cloudflare account id (`^[A-Za-z0-9_-]{1,64}$`), or an `op://` ref resolved through `secret-cache-read` from PATH, else `~/.local/bin` (Keychain-cached, name `FLICK_CLEF_ACCT_<sha256(ref) first 8 hex>`, under the same bound a token command gets). A missing or unresolvable value is `no_account`. Billing-tied: never logged or printed. Root-only. |
| - | decide.clef_token_env | `"FLICK_CLEF_TOKEN"` | [impl] | decide | Same rule as `decide.jev_token_env`. The Jev token env var is never consulted for clef; neither is the broad `CLOUDFLARE_API_TOKEN` unless the operator names it here. Root-only. |
| - | decide.clef_token_cmd | `""` | [impl] | decide | Same rule as `decide.jev_token_cmd`. Root-only. |
| - | decide.allow_names | `""` | [impl] | decide | Space-separated extra public tool names the egress guard accepts, exact match, added to the names under the kit's `bin/`, `commands/`, `skills/` and `agents/`. Root-only. |
| - | decide.deny_words | `""` | [impl] | decide | Space-separated words that block a `wrap-7b` candidate slug (client names, private repo names). Case-folded substring match. Root-only. |
| - | decide.word_gate | `"on"` | [impl] | decide | `on` or `off`. While on, each hyphen segment of a `wrap-7b` candidate must be a dictionary word (case-insensitive whole line), a built-in dev word, or a kit-public name; any other segment denies that question (log reason `word_gate`). Segments under 3 characters pass only as a dev word or public name. Does not catch a name that is an English word, so `decide.deny_words` still matters. Any value but `off` counts as on. Root-only. |
| - | decide.dict_file | `"/usr/share/dict/words"` | [impl] | decide | Dictionary for the word gate, one word per line. Must be an absolute path to a regular file under 16 MB; anything else denies every candidate (log reason `word_gate_no_dict`). Root-only. |
| - | intake.url_ledger | `""` | [consumer] | intake | Command that answers "have we consumed this URL", executed as `<cmd> check <url>` with exit 0 meaning seen and its stdout parsed as JSON (`date`, `verdict`, `conclusion`). The value is a command name or path, not a ledger file, because the ledger's dedup key is a normalized URL and only its own tool can compute that. Empty skips the `url` source. |
| - | intake.verdicts | `""` | [consumer] | intake | Absolute or `~`-prefixed path to the operator's verdict ledger, one decided evaluation per line. The gate cites a line containing every word of the subject. Empty skips the `verdict` source. |
| - | intake.boards | `""` | [consumer] | intake | Absolute or `~`-prefixed path to the boards registry: `<name> <path-to-BACKLOG.md>` rows with `#` comments, the same format the operator's cross-repo board renderer reads. The gate scans every board the registry names and reports each hit's board by name; a row whose file is gone is passed over. Empty skips the `board` source. |
| - | intake.notes | `""` | [consumer] | intake | Command that answers "have I written about this", executed as `<cmd> query <subject> --k N --floor F --json` and expected to print an array of `{source, heading}`. Semantic recall returns rows for any input, so the verb passes a similarity floor; without it the source would hit on everything. Empty skips the `note` source. |

### ship / debug / review (command autonomy knobs, no install module)

Each key gates an action that is reversible in git; the shipped default acts. All resolve with
`kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project
`.kit.toml` is never read for any of them because each authorizes a write and a project toml rides
inside an untrusted PR, `kit-config.sh:75-90`). A `false` turns the action into a report line; it
never turns the step off.

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | ship.confirm_commit | `false` | [impl] | (none) | `commands/ship.md` step 6. `false` stages intentionally, commits, then shows what landed; `true` shows the proposed commits and waits. Nothing is pushed at this step either way, so a wrong message is one `git commit --amend` away. |
| - | ship.confirm_bump | `"major"` | [impl] | (none) | `commands/ship.md` step 4. Which version bumps still need a yes: `"major"` (default, the breaking bump alone, because it is a semver promise to consumers), `"always"`, or `"never"`. A minor or patch bump applies and is reported. |
| - | ship.create_changelog | `true` | [impl] | (none) | `commands/ship.md` step 5. `true` creates the changelog file when none exists; `false` offers and skips on a decline. |
| - | debug.confirm_fix | `false` | [impl] | (none) | `commands/debug.md` Phase 4 step 5. `false` declares the fix done once the phase's own three conditions hold (the new test passes, no other test broke, the symptom is gone) and reports the evidence; `true` holds the verdict for a human yes. A fix missing any of the three is never declared fixed at either setting. |
| - | review.apply_findings | `true` | [impl] | (none) | `commands/review-team.md` step 5. `true` applies the `gated_auto` findings that `responding-to-review` VERIFIED, via `fix-agent`, leaving the PR as the review surface; `false` proposes them for the operator to apply. A finding that agent pushed back on is never applied at either setting; `manual` and `advisory` findings never route here. |
| - | execute.recheck_sample | `5` | [impl] | (none) | `commands/execute.md` Step 3, read by `lib/gate/recheck-sample.sh decide`. One in N runs rechecks every end-verifier PASS with `kit:recheck-verifier`; the run is sampled when `cksum` of the rid has a first field divisible by N. `0` turns sampling off, `1` rechecks every PASS. A `Lane: full` run is always sampled (N=1). `(self-attested)` rows are rechecked on every run regardless. Resolved with `kit_config_get_root`: a project `.kit.toml` rides inside an untrusted PR and must not lower verification. |

### adopt (`lib/adopt.sh`, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | adopt.single_source | `false` | [impl] | (none) | Default for `--single-source` when neither that flag nor `--no-single-source` is passed on the `adopt.sh` invocation: folds an existing `CLAUDE.md` into `AGENTS.md` and targets the operate-contract block at `AGENTS.md` instead of `CLAUDE.md`. An explicit `--single-source`/`--no-single-source` flag always wins over the knob; whichever turned single-source mode on, `adopt.sh` prints one line naming it. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it changes what adopt writes into the target and a project toml rides inside an untrusted PR, `kit-config.sh:75-90`). |
| - | adopt.agents_only | `false` | [impl] | (none) | `true` makes `AGENTS.md` the repo's one instruction file: `adopt.sh` (fresh or `--refresh`) never creates, restores or edits `CLAUDE.md`, an existing `CLAUDE.md` is left as found, the operate-contract block lands in `AGENTS.md`, and `adopt --check`, `wrap adopt` (collision, ignored-path and path-guard checks) stop expecting `CLAUDE.md`. Wins over `--single-source` and `adopt.single_source`. Resolved with `kit_config_get` (project > operator > kit-root): a project `.kit.toml` may set it, because it only picks which file adopt writes inside the repo being adopted. Needs Claude Code v2.1.277 or later (reads `AGENTS.md` directly when no `CLAUDE.md` exists in the working directory or above; before v2.1.281 some sessions, such as Bedrock or telemetry off, read only `CLAUDE.md`). |

### merge (the project's own PR merge command, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | merge.command | `""` | [impl] | (none) | The command that merges a PR, run as `<command> <pr-number>` (example `bash scripts/pr-merge.sh`). Empty means the kit's own squash merge, unchanged. When set, `wrap land`, `wrap merge`, `lib/goal/mega-merge.sh merge` and `lib/goal/stack-merge.sh` all run it instead of the plain merge and pass no merge flags; `KIT_MERGE_PR` and `KIT_MERGE_HEAD_COMMIT` are exported, and the head variable is advisory, so the script should pass `--match-head-commit "$KIT_MERGE_HEAD_COMMIT"` to its own merge call. The kit re-reads the PR head first and refuses if it moved off the gated one, and checks GitHub reports the PR MERGED afterwards (mega-merge also checks the merged head is the gated one). A non-zero exit stops the flow with the command's own output: no retry, no fallback to the plain merge, no timeout. Trust: anyone who can push to the default branch can set the project value, and it runs on the operator's machine at the next merge without a local pull. It is read from the `.kit.toml` COMMITTED on the default branch (`refs/remotes/origin/<default>`), never the working tree, HEAD or the PR being merged, then the operator `kit.toml`, then the kit-root `kit.toml`; it runs from a clean detached checkout of that commit with `BASH_ENV`, `ENV`, `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_COMMON_DIR` and the `KIT_*` config variables removed (`GH_TOKEN` and `PATH` are inherited). The one shape read is `command = "..."` under a plain `[merge]` header with no backslash or `#` in the value; the dotted form, an inline table, `[[merge]]`, a single- or triple-quoted value, a repeated key and a `#` in the value refuse the merge, as does an unreadable key or a value that is not one simple command. The denylist (no `;` `&` `|` `<` `>` backtick `$(` newline) guards against mistakes and is not a security boundary. `wrap merge --repo <slug>` has no checkout and refuses when it is set. Resolver `lib/config/merge-command.sh`. |

### wrap (`/kit:wrap` landing-step config, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | wrap.activity_log | `""` | [consumer] | wrap | Absolute or `~`-prefixed path to the operator's own activity-log file, resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it names a file the kit writes to, `kit-config.sh:75-90`). Its resolved realpath must sit under `$HOME`'s realpath and name an existing regular file, else `wrap log` exits 1 naming the resolved path. Empty means `wrap log` prints the line and reports that nothing was written, exit 0. |
| - | wrap.before | `""` | [consumer] | wrap | Name of a skill `/kit:wrap` invokes FIRST, before step 0, resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it names code the command runs and a project toml rides inside an untrusted PR, `kit-config.sh:75-90`). The skill's report lines fold into the wrap report after its `FYI` line. Empty means no skill runs. Pick this side only when the skill must read the working tree before wrap commits or tidies it. |
| - | wrap.after | `""` | [consumer] | wrap | Name of a skill `/kit:wrap` invokes LAST, after step 8 and before the step 9 report, resolved with `kit_config_get_root` under the same fence and for the same reason as the row above. The right side for a knowledge flush: a flush on the `before` side greps every note store while the git work waits behind it, and nothing a flush reads informs a board flip or a merge. Empty means no skill runs. Step 9's `**Seam:**` line reports whichever side ran, and `lib/wrap/report-lint.sh` fails a report that omits it. |
| - | wrap.roots | `""` | [impl] | wrap | Space-separated list of directories (no TOML array support in the resolver's line-oriented parser, same shape as `wrap.build_lanes`) a bare `bin/wrap scan\|apply --under` (no directory follows it) expands to, tilde-expanded, listed order. Each root is scanned exactly like an explicit `--under <root>`: every immediate child holding a `.git` file or directory, in sorted order, via `_add_under`/`_expand_bare_under` in `lib/wrap/wrap.sh`. Empty means a bare `--under` exits 64 naming this key; `--under <root>` with a path is unaffected either way. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it decides what a bare flag sweeps across every project on the machine, `kit-config.sh:75-90`). |
| - | wrap.sweep_roots | `""` | [impl] | wrap | Space-separated list of root directories `wrap sweep` scans when no `<root>` argument is passed, tilde-expanded. Each root is a git repo or a directory holding repos at depth 1 or 2 (`<root>/*/` and `<root>/*/*/`). Empty means `wrap sweep` with no `<root>` exits 1 naming this key. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key). |
| - | wrap.workspace_rm | `""` | [consumer] | wrap | Optional command run after `wrap apply --apply --worktrees`, `wrap sweep --apply --worktrees`, or `wrap land` removes a linked worktree: `<cmd> <worktree_path> <repo_path>` with a 20s timeout (`WRAP_WORKSPACE_RM_TIMEOUT` overrides in tests). Empty by default; a failure or timeout records `failed` or `timeout` in the sweep JSON row (`workspace_rm`) and never undoes removal or changes the exit code. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY). |
| - | wrap.land_ignored_allow | `""` | [impl] | wrap | Space-separated allow entries for the ignored-file guard in `wrap land` (and `wrap adopt`, which calls it). The guard refuses a land when the worktree holds a gitignored file under a directory the branch touches, because a clean checkout will not have it. A built-in list (build output, caches, local config) always applies in code; this key adds to it. Entry forms: no `/` globs the last path component; a trailing `/` allows that directory's subtree at any depth; any other entry with a `/` globs the repo-relative path. A value cannot contain `#`. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it loosens a refusal and a project file rides inside a PR, `kit-config.sh:75-90`). |
| - | wrap.distill | `true` | [impl] | wrap | The distill switch. `true` runs both halves on every wrap: the landing half (steps 0 to 6, 8, 9: board rows, commit, merge, deploy check, tidy, pull, activity line, retro, report) plus the distill half (the pre-step-0 candidate scan, both step -1 seams, all of step 7 including the drain). Ships on because operators asked for it every session; a plain `/kit:wrap` still lands the session either way, the knob only decides whether the distill half also runs. `false` (set in the operator `kit.toml` for landing-only) skips the distill half, reporting `**Built:** SKIPPED: distill off` and `**Seam:** SKIPPED: distill off`. The argument `distill` on the invocation (`/kit:wrap distill [repo...]`), or an ask that says to distill, turns the distill half on for that one run regardless of the knob. While the half is off, `wrap.before`, `wrap.after`, `wrap.build_candidates`, `wrap.build_lanes`, and `wrap.drain_staged` have nothing to govern. Resolved with `kit_config_get_root`, same fence as the autonomy knobs below: the distill half writes to home repos. |
| - | wrap.merge_own_prs | `true` | [impl] | wrap | Step 3 autonomy. `true` merges the operator's own green PRs, one per `wrap merge --apply` call, base default branch only; `false` leaves them open and reports each as `OPEN`. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it authorizes a write to the default branch and a project toml rides inside an untrusted PR, `kit-config.sh:75-90`). Neither setting merges a PR the operator did not open. |
| - | wrap.tidy_worktrees | `true` | [impl] | wrap | Step 5 autonomy. `true` passes `--worktrees` to `wrap apply`, removing clean secondary worktrees and freeing the branches they hold; `false` leaves them and reports them under `Left alone`. Resolved with `kit_config_get_root`, same fence and reason as the row above. Neither setting touches a dirty, detached, or checked-out worktree; `apply` refuses those on its own. |
| - | wrap.delete_merged_remote_branches | `true` | [impl] | wrap | Step 5 origin sweep. `true` lets `wrap apply --apply` delete, in one `git push` per 100 names with each delete leased to the tip it read, every GitHub origin branch whose same-repo PR merged at that exact origin tip, never the default branch and never a head or base of an open PR; `false` prints `N merged branches left on origin (wrap.delete_merged_remote_branches=false)` and deletes nothing. Resolved with `kit_config_get_root`, same fence and reason as the `merge_own_prs` row: it authorizes a write to origin. |
| - | wrap.origin_sweep_max | `500` | [impl] | wrap | Maximum remote heads the origin-branch sweep walks. Above the cap it prints `SKIP origin sweep: N remote heads over cap` and emits no origin rows, so a fork with a huge branch inventory only adds keeps. Resolved with `kit_config_get_root` (the operator or kit-root `kit.toml` only), because raising it widens the origin write surface. |
| - | wrap.archive_worktree_min_age_hours | `72` | [impl] | wrap | Step 5, read only under the opt-in `wrap apply --archive-worktrees`. A worktree is an archive candidate only when its idle age (the newest reflog entry's own time, the admin `HEAD`, `commondir` and `locked` mtimes, and every uncommitted path's mtime) is at least this many hours, so a fresh worker worktree is never pushed or removed. A whole number from 1 to 999999; any other value prints `SKIP archive worktrees: ... is not a whole number >= 1` and exits 2. Resolved with `kit_config_get_root` (the operator or kit-root `kit.toml` only), because it widens a remote write. |
| - | wrap.build_candidates | `true` | [impl] | wrap | Step 7b autonomy. `true` wires a precedent hit into the tool it named and builds a clear-shaped miss, each committed in its home repo; `false` reports every candidate in the wrap report. Neither setting writes a board row or a staging block. Resolved with `kit_config_get_root`, same fence and reason as the two rows above. |
| - | wrap.build_lanes | `"tiny"` | [impl] | wrap | Step 7b sizing. A space-separated list of the lanes `lib/classify/lane-classify.sh` can return that step 7b builds INLINE; every other lane is REPORTED in the wrap report with a one-line why, never filed as a board row and never staged. `full` never builds inline even when listed, because that lane owes a spec and a review; wrap reports `(lane=full, reported: <why>)`. An inline build of a non-`tiny` lane runs in a worktree on its own branch in the home repo, quotes one verification command, and opens a PR that step 3 merges only when green, so the home repo's ship-gate proof still applies. Resolved with `kit_config_get_root`, same fence and reason as the rows above: widening it widens what wrap writes. Ignored when `build_candidates` is `false`, which reports every candidate. Step 10 (`wrap.follow_through`, through `wrap follow-mode`) builds the same list minus `full` after the report. |
| - | wrap.pull_past_dirty | `false` | [impl] | wrap | Step 5 pull. `false` keeps the behavior before this key existed: an ff pull git refuses over dirty TRACKED files reports `FAILED` and the checkout stays behind. `true` stashes exactly the files that block the fast-forward under a name carrying the run's timestamp and pid, pulls, and pops that stash BY REF, because a bare `git stash pop` on a shared checkout takes another session's stash. Every other dirty file, every untracked file, and every pre-existing stash is left alone, and a dirty index skips the path because a pop cannot restore an index it did not stash. A pop conflict keeps the stash, leaves the markers in place, and reports `PULLED, POP CONFLICT: <files>, stash <name> kept` with exit 2. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it authorizes a write to a checkout other sessions share and a project toml rides inside an untrusted PR, `kit-config.sh:75-90`). |
| - | wrap.carry_stray_lines | `true` | [impl] | wrap | Step 5 stray lines, before the pull, on the main checkout whatever branch it has checked out. For each dirty `merge=union` tracked file, the non-blank lines the working copy holds and neither origin/<default>'s version nor HEAD's version holds are stray: a session wrote them into the shared checkout and no commit carries them. The dry run prints `WOULD carry N stray lines in <file> onto a branch`. `true` with `--apply` commits origin's version plus those lines (below the `---` anchor when the file has one, else at the end; on a kanban board a flipped row replaces origin's row of the same id in place and `backlog.sh dedupe-all` runs after) on a new `wrap/stray-<file-slug>-<YYYYMMDD-HHMM>` branch in a scratch detached worktree, pushes it, and prints the `gh pr create --head <branch>` command; it opens no PR and never touches the working copy. An existing origin `wrap/stray-<file-slug>-*` branch skips the file so a rerun does not duplicate the carry. `false` prints the count and carries nothing. It also governs the stray COMMITS on the same step: the main checkout on the default branch and ahead of origin/<default> prints `WOULD carry N stray commits on <default> onto a branch:` and the commits in the dry run; `true` with `--apply` creates and pushes `wrap/stray-commits-<YYYYMMDD-HHMM>` at HEAD, prints the `gh pr create --head <branch>` command, and moves the default branch back with `git reset --keep` to where it left origin/<default>, only when every dirty tracked file is an unstaged `merge=union` file the commits do not change and origin holds the commits (on the carry branch, or squash-merged into origin/<default>, found by patch id, in which case nothing is pushed); the pull then fast-forwards. `false` prints `N stray commits on <default> stay local` and touches nothing. Resolved with `kit_config_get_root`, same fence and reason as the `merge_own_prs` row: it authorizes a write to origin. |
| - | wrap.autoland_carry | `false` | [impl] | wrap | Step 5, with `wrap.carry_stray_lines`. `true` with `--apply` lands every carry branch the stray-lines or stray-commits carry pushes or reuses, and adopts an origin `wrap/stray-<file-slug>-*` branch an earlier run left orphaned for a file that still has stray lines: a PR already merged at the tip counts as landed, one open non-draft PR is adopted, none opens one with `gh pr create --head`, pending checks get a bounded wait (`KIT_WRAP_CARRY_CHECKS_SECS`, default 300), then `wrap merge --apply --pr <n>` merges it through the same own-PR gate, union re-merge, pinned squash and tree verify every own PR passes. A gate refusal leaves the PR open and exit 0; a failed merge or TREE MISMATCH exits 2. After an orphan lands, the file's stray lines are recomputed and any remainder carries and lands too. `false` prints the `gh pr create --head <branch>` command and opens nothing. Resolved with `kit_config_get_root`, same fence and reason as the `merge_own_prs` row: it authorizes a merge into the default branch. (SPEC-322) |
| - | wrap.drain_staged | `false` | [impl] | wrap | Step 7b tail. Step 7b stages nothing, so a wrap owns no staged rows and the drain is inert by default. `true` hands only rows the operator staged by hand this session with `wrap stage`, each carrying a goal pointer, to `queue run`; `false` does nothing. The only `[wrap]` knob whose default does not act: `queue run` drives a real interactive claude in a tmux window under `QUEUE_CLAUDE_FLAGS` (default `--dangerously-skip-permissions`) for up to `QUEUE_TIMEOUT_SECS` per row. Scoped to a session-authored tsv passed with `--sanitize-prompt`, never `--from-boards`. Resolved with `kit_config_get_root`, same fence as the knobs above and for a stronger reason: this one starts an unattended agent. |
| - | wrap.follow_through | `"off"` | [impl] | wrap | Step 10, the follow-through phase, after the step 9 report prints and lints clean. One of `off`, `lanes`, `all`, resolved by `wrap follow-mode [lanes\|all]` (`cmd_follow_mode` in `lib/wrap/wrap.sh`), which prints the mode and the lanes step 10 builds. `off` ends the pass at the first report. `lanes` builds, in background workers each in its own `wrap start` worktree, every `REPORTED` step 7b candidate whose lane is in `wrap.build_lanes` (never `full`, never one reported with `build_candidates off`) and every FYI follow-up the pass can finish in those lanes, picks up every own OPEN PR left open for pending checks, merges each green own PR through `wrap merge --apply --pr` after its checks settle, and prints a second `## Follow-through:` report that `report-lint.sh` checks. `all` adds each `REPORTED` full-lane candidate through the home repo's full lane unattended (a spec numbered by `spec-next.sh reserve`, the `kit:spec-validate` lenses with the blocking design-record lens, build, negative control, proof, gate-ledger records); its PR opens as a draft, wrap never merges it, and the second report asks `REVIEW #<pr>` in `Needs you`. The argument `follow` runs `lanes` and `follow all` runs `all` for one call, over the knob. Any other value prints one line naming the knob and the allowed values and runs as `off`. `Needs you` items never run at any setting. Resolved with `kit_config_get_root`, same fence as the knobs above: it authorizes writes in home repos. |
| KIT_WRAP_SETTLE_SECS | env-only | `60` | [impl] | wrap | `wrap merge`: seconds to wait, one PR read every 2s, for GitHub to recompute mergeability. The wait covers a first read of UNKNOWN, and after wrap's own re-merge push, a head that is still the old one or a verdict of UNKNOWN or CONFLICTING. A head that is neither the old one nor the pushed one ends the wait and is refused. A non-numeric value falls back to 60. After a head resync (one close and reopen of a PR still on the pre-push head) the wait runs a second time, so the worst case is about twice the bound. (SPEC-306, SPEC-405) |
| - | wrap.checks_secs | `300` | [impl] | wrap | `wrap land`: seconds to wait, one read every 10s, for a PR's pending checks before the merge refuses. Set it in the target repo's `.kit.toml` for a slow CI. The env var `KIT_WRAP_CARRY_CHECKS_SECS` wins when set. A whole number from 1 to 3600; anything else prints one stderr line and waits 300. Resolved with `kit_config_get`: it only lengthens or shortens a wait and authorizes no write. |
| KIT_WRAP_CARRY_CHECKS_SECS | env-only | `300` | [impl] | wrap | `wrap apply` under `wrap.autoland_carry`: seconds to wait, one read every 10s, while a carry PR has pending checks before `wrap merge --apply --pr` gates it. A check still pending at the bound leaves the PR open for step 3. A non-numeric value falls back to 300. The `wrap.checks_secs` project key sets it per repo for `wrap land`; the env var wins. (SPEC-322) |
| KIT_WRAP_CI_ON_MERGE | env-only | `0` | [impl] | wrap | `1` arms the `ci` label gate on `wrap merge`/`land`: label the PR, wait for every check to finish (also on a repo with no `ci` label), refuse a failed or cancelled one, and refuse an empty rollup where a workflow runs on every PR. `merge` also waits for a PR whose checks are still running at the first read, none failing (bound `KIT_WRAP_CARRY_CHECKS_SECS`), instead of skipping it. The only switch `wrap apply`'s autoland reads; `--with-ci` sets it for one `merge`/`land`. `0` merges with no label and no wait. |
| KIT_WRAP_CI_GRACE_SECS | env-only | `90` | [impl] | wrap | `wrap` CI wait on a label-gated repo: seconds, one read every 10s, to hold while no NEW check has appeared after the label was added. Past it the workflow is a paths-filtered one that started nothing and the wait ends. A non-numeric value falls back to 90. |
| KIT_WRAP_FETCH_RETRY_SECS | env-only | `2` | [impl] | wrap | `wrap land` tree verify: seconds to pause before the one retry of a failed `git fetch origin <default>`. After the retry fails the fetch runs once more against the repo's common git dir (the main repo, for a linked worktree); a final failure puts git's trimmed stderr in the `UNVERIFIABLE fetch of <default> failed` reason. Tests set it to 0. |
| KIT_WRAP_LAND_GRACE_SECS | env-only | `30` | [impl] | wrap | `wrap land`, before the first merge, on a repo with a `pull_request` workflow: seconds, one read every 10s, to hold while no check has registered on the PR yet, for a workflow with a `paths` or `labeled` filter (it may start nothing). Pending checks then wait to `KIT_WRAP_CARRY_CHECKS_SECS`. A non-numeric value falls back to 30. |
| KIT_WRAP_LAND_REGISTER_SECS | env-only | `300` | [impl] | wrap | `wrap land`, before the first merge: the same hold, for a repo whose `pull_request` workflow carries no `paths` or `labeled` filter and so must start a run on every PR. GitHub has queued such a run 190s after the PR opened. The hold ends at the first check that appears. When none registers it prints `no checks registered on #<n> after <secs>s; merging with none`. A non-numeric value falls back to 300. |
| KIT_WRAP_LAND_GRACE_SECS | env-only | `30` | [impl] | wrap | `wrap land`, before the first merge, on a repo with a `pull_request` workflow: seconds, one read every 10s, to hold while no check has registered on the PR yet. Pending checks then wait to `KIT_WRAP_CARRY_CHECKS_SECS`. A non-numeric value falls back to 30. |
| KIT_WRAP_SKIP_BUSY_CHECK | env-only | `0` | [impl] | wrap | `1` skips the busy check `land`, `apply --worktrees` and `apply --own` run before removing a worktree. The check refuses a worktree a live process outside the wrap run still holds (cwd or an open file inside it): `SKIP <wt>: busy, held by pid <pid> (<command>)`, worktree and branch kept. The caller's own pipeline reader (stdin a pipe, in wrap's process group or its shell's, e.g. `timeout 120 wrap land <wt> | tail`) never counts. Without `lsof` the check prints one NOTE and removal proceeds. `apply --archive-worktrees` fails closed instead: with this set to `1`, or with no `lsof`, its whole section prints `SKIP archive worktrees: busy check unavailable` and archives nothing, because it pushes and removes unmerged work. |
| KIT_SKILL_DIRS | env-only | `$HOME/.claude/skills` plus `${CLAUDE_PLUGIN_ROOT:-}/skills` when set | [consumer] | wrap | Colon-separated list of skill directories `config seams` searches for a `skill` kind row's `SKILL.md` (e.g. `wrap.before`). Entries whose realpath does not sit under `$HOME` are dropped, because a repo `.envrc` can set this. Not read by any code yet; `config seams` is the first consumer. |

### test (dev-loop host-load warning and suite timing history, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | test.known_failures | `"tests/known-failures.txt"` | [impl] | (none) | `lib/gate/known-failures.sh`: the lead-committed list of failures a tiered node is not charged for, one name per line, read with `git show <base>:<path>`. A path inside the repo. |
| - | test.failure_line | `""` | [impl] | (none) | `lib/gate/known-failures.sh`: an ERE whose capture group 1 is a failure name in a test log, read at the base (TOML literal string, single quotes). Empty: a red run is a plain failure. |
| - | test.count_line | `""` | [impl] | (none) | `lib/gate/known-failures.sh`: an ERE whose numeric capture groups are summed into the executed count of a run, read at the base. Empty: a red run is a plain failure. |
| - | test.join_cmd | `""` | [impl] | (none) | `lib/queue/orchestrate.sh` `_wave_join` and `_serial_join`: the affected-selection command run on the merged tree when `[mega] verify = "tiered"`, with `KIT_JOIN_BASE` set to the base commit (this repo: `bin/test-affected --base "$KIT_JOIN_BASE"`); a red run is judged against the known-failures list. Read at the base. Empty: the join refuses and nothing merges. |
| KIT_LOAD_WARN | test.load_warn | `16` | [impl] | (none) | `lib/host/load-warn.sh`, called by `bin/test-affected` runs and `lib/queue/orchestrate.sh run`. When the 1-minute load average is over this number it prints one warning line suggesting Devin or self-hosted CI. Warning only, exit code never changes. A non-numeric value prints nothing. |
| KIT_SUITE_TIMES_FILE | env-only | `${XDG_STATE_HOME:-$HOME/.local/state}/dwarves-kit/suite-times.tsv` | [impl] | (none) | `tests/lib/suite-times.sh`: the per-host log every `tests/run-all.sh` run appends one line per suite to (UTC time, git sha, suite, seconds, exit, 1-min load). A write failure never changes run-all's exit code. |
| KIT_SUITE_TIMES_CAP | env-only | `20000` | [impl] | (none) | `tests/lib/suite-times.sh`: lines the log keeps after an append. A non-numeric value falls back to 20000. |

### knowledge (context tree root, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | knowledge.root | `""` | [consumer] | wrap | Absolute or `~`-prefixed path to the context tree root (context-kit fills this), resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it names a tree outside the repo, `kit-config.sh:75-90`). Empty means repo-local: knowledge notes stay under `<repo>/.claude/memory/`. Filled, repo knowledge files land under `<root>/projects/<repo-basename>/`. |

### understand (teacher seam, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | understand.teach | `""` | [consumer] | gate | Name of a skill that pays the understanding debt the gate recorded (ADR-0036): an explainer, a quiz, a weekend paydown session. Resolved with `kit_config_get_root` (the operator `kit.toml` or the kit-root `kit.toml` ONLY; a project `.kit.toml` is never read for this key because it names code `commands/wrap.md` Step 7a/7c, `commands/explain.md`, and `commands/quiz-gate.md` run, `kit-config.sh:75-90`). Empty means no teacher: the gate still records the debt; the commands print `skipped: no teacher` and hand over the gathered material instead of teaching badly. Filled by learning-kit's `understand` lane, or the operator directly. |

### web_drift (skill knob, no install module)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| WEB_DRIFT_SITES | env-only | (unset) | [impl] | (none) | Sites the `kit:web-drift` audit loop enumerates, read by `lib/webcheck/webcheck.py sites` (adapter-default invariant: the kit ships no hostname). Separator is COMMA or WHITESPACE, never colon, because every `https://` URL carries a colon. Unset means no sites are declared: the skill reports that and stops, which is a clean result, not an error. |

### modules (install-time manifest, `lib/config/modules.tsv`, one row per entry)

Defaults mirror the `default` column of `lib/config/modules.tsv`: `core` is `true`, `opt-in` is `false`
(`tests/test-modules-table.sh` pins it). No env var exists for any of these , they are install-time flags recorded in the
consumer's own `kit.toml [modules]` section (an install RECORD, never read at
runtime by a hook per the standing "no runtime manifest read" lint), read at
COMMAND invocation via `kit_config_get modules.<name>`.

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | modules.board | `true` | [impl] | board | Enables board's hooks + CLI. Core: on in a fresh install and a fresh adopt. |
| - | modules.update_check | `true` | [impl] | update_check | `kit-update-notice.sh` SessionStart (startup) notice when a newer release exists; never installs. Core. `KIT_UPDATE_CHECK=0` also disables it. |
| - | modules.session | `false` | [impl] | session | Enables session's hooks + CLI. |
| - | modules.advisor | `false` | [impl] | advisor | Enables the advisor's hook-bearing surface. |
| - | modules.cosmetic | `false` | [impl] | cosmetic | Statusline; orthogonal to the loop. |
| - | modules.queue | `false` | [impl] | queue | Hookless; orchestrate/dispatch are commands. |
| - | modules.stats | `false` | [impl] | stats | Hookless read-plane projection. |
| - | modules.quiz_gate | `false` | [impl] | quiz_gate | Hookless; backs `commands/quiz-gate.md`. |
| - | modules.weekend_batch | `false` | [impl] | weekend_batch | Hookless; backs `lib/queue/weekend-batch.sh`. |
| - | modules.worktree | `false` | [impl] | worktree | Hookless; exposes the `worktree-provision` CLI. |
| - | modules.proof_capture | `false` | [impl] | proof_capture | Hookless; exposes the `proof-capture` CLI. The kit path `$DWARVES_KIT/bin/proof-capture` works whether or not this is on; the toggle only decides whether `install.sh` puts a shim on `PATH`. |
| - | modules.money_gate | `false` | [impl] | money_gate | `money-gate.sh` PreToolUse guard; inert without `MONEY_GATE_REPOS`. |
| - | modules.prose_rag | `false` | [impl] | prose_rag | `prose-rag.sh` recall inject + CLI; dormant without `PROSE_RAG_INJECT=1`. |
| - | modules.sync | `false` | [impl] | sync | hookless; `board sync` two-way spoke mirror, inert without `[sync] sources`. |

### features / team (reserved / design, all inert by contract)

| Env var | kit.toml key | Default | Status | Module | Doc |
|---|---|---|---|---|---|
| - | features.auto_improvement | `false` | [design] | (none) | Read-plane loop over the ledger -> backlog proposals; design-doc only. |
| - | features.learning_ledger | `true` | [consumer] | (none) | Orchestration lives in an external consumer skill (ops-toolkit/dotfiles, SPEC-126); the kit only collects + routes. |
| - | team.actor_identity | `false` | [design] | (none) | `actor=` on gate rows + Owner col + `claim` verb. |
| - | team.attestation | `false` | [design] | (none) | `docs/runs/<rid>.md` branch-riding + `attested-for=`. |
| - | team.ci_recheck | `false` | [design] | (none) | Report-only GitHub Action, always exit 0. |
| - | team.spec_reservation | `false` | [design] | (none) | Pushed spec-stub branch = SPEC-number reservation. |
| - | team.policy | `false` | [design] | (none) | Git-tracked `[policy]`: path fences, guarded verbs. |
| - | team.onboarding | `false` | [design] | (none) | `adopt --with team` -> `TEAM.md`. |
| - | team.pilot | `false` | [design] | (none) | End-to-end UAT (held). |

## Allowlist (internal, excluded from the drift lint)

Tokens the seed regex matches that are NOT real user-facing env vars , either a
script-local computed path (assigned before any read, never inherited from the
environment), a test-fixture-only name, or an unrelated false positive of the
prefix match. The drift lint (`tests/test-config-registry.sh`) treats a hit
against any of these bare tokens as covered without a registry row.

| Token | Why excluded |
| KIT_LOG_DIR | the RESOLVED ledger root, exported by `lib/telemetry/kit-log-dir.sh` for child tools (`mega review`/`mega report` read it); operators configure `KIT_LEDGER_DIR` / `[ledger].location`, never this |
|---|---|
| KIT_LOAD_STUB | `lib/host/load-warn.sh` test seam: a number that replaces the real load average so `tests/test-host-load-warn.sh` runs on any host. Never set outside tests. |
| MEGA_TICK_TEST | `lib/mega/mega.sh` `mega tick` test seam: with `=1`, `MEGA_TICK_TEST_PAUSE_FILE` is honored. Never set outside `tests/test-mega-tick.sh`. |
| MEGA_TICK_TEST_PAUSE_FILE | `lib/mega/mega.sh` `mega tick` test seam: while this file exists (and `MEGA_TICK_TEST=1`), the verb pauses after the line read, holding the lock, at most 30 s. Never set outside tests. |
| BACKLOG_DIR | `lib/board/backlog.sh`: computed via `pwd`, script-local. |
| KIT_REF | `lib/adopt.sh`: the literal `~/.claude/dwarves-kit` string written into a consumer's AGENTS.md for its own shell to expand; assigned, never env-read. |
| BACKLOG_SH | `lib/board/board.sh`: computed path, not env-overridable. |
| HARVEST_SWEEP_CHILD | `hooks/harvest_sweep.py` sets `=1` on its own extractor child; `hooks/harvest.sh` exits 0 on it so the sweep's own transcripts are not self-harvested. A parent-to-child marker, never operator-set. |
| BACKLOG_LOCK_HELD | `lib/board/backlog.sh` `_board_locked`: inherited lock file descriptor number passed from the holder to the child under `sync_core.board_lock`, verified against the target lock path and an active exclusive flock. |
| CC_BACKLOG_BACKLOG_FIX | `lib/stats/tests/test-deviation-rate.sh`: test-fixture-local, assigned then used in the same file, never read as inherited env. |
| SKILL_CURATOR_LEDGER | `lib/skill-curator/lib/common.sh`: derived from `SKILL_CURATOR_STATE_DIR`, not independently env-read. |
| SKILL_CURATOR_LIB | `lib/skill-curator/lib/common.sh`: computed via `BASH_SOURCE`. |
| SKILL_CURATOR_LOCK | `lib/skill-curator/lib/common.sh`: derived path. |
| SKILL_CURATOR_LOG | `lib/skill-curator/lib/common.sh`: derived path. |
| SKILL_CURATOR_ROOT | `lib/skill-curator/lib/common.sh`: computed `$SKILL_CURATOR_LIB/..`. |
| KIT | `lib/gate/verify-counts.sh`: computed repo-root var, script-local. |
| KITLOG | `lib/stats/tests/test-defect-correlation.sh`: test-fixture-local. |
| KITTY_WINDOW_ID | The Kitty terminal emulator's own env var; an unrelated false positive of the `KIT` prefix match, not a kit config surface at all. |
| KIT_DIR | `lib/plugin-check/tests/smoke.sh`: test-fixture scratch dir. |
| KIT_KNOWN_MODULES | `install.sh` and `lib/adopt.sh`: derived from `lib/config/modules.tsv` at run time, never read from the environment. |
| KIT_MODULES_FILE | `lib/config/modules.sh`: a test seam that points the module-table readers at another file; the default is `modules.tsv` next to the script, and no shipped path sets it. |
| KIT_LIB | Script-local computed dir in most readers (e.g. `lib/telemetry/lane-telemetry.sh`); the real env-overridable cousin is `DWARVES_KIT_LIB` (Python, `lib/stats/src/stats/config.py`), which the bash-oriented seed regex cannot see (no `$` sigil in Python source) , documented here rather than silently dropped: see `lib/stats/README.md`'s own env table for `DWARVES_KIT_LIB`'s default (this repo's own `lib/`, kit-internal). |
| MEGA_ROOT | `lib/board/work.sh`: script-local, set from `--megagoals-root` or `$REPO/_meta/megagoals`, never env-read. |
| MEGA_SH | `lib/board/board.sh`: computed `$BOARD_DIR/../mega/mega.sh`. |
| QUEUE_SH | `lib/queue/watch-board.sh`: computed `$WATCH_DIR/queue.sh`, script-local sibling path, never env-read (same shape as `MEGA_SH`). |
| PANE_VIEWER_ALLOWED | `lib/queue/orchestrate.sh`: a hardcoded allowlist string, not itself env-read; it validates `PANE_VIEWER`. |
| STATS_DB_REMOVED | Dead/vestigial test-fixture token, see its row above , no product reader exists. Kept OUT of the drift-fail set (registered above instead of silently dropped, per the scope fence) but also allowlisted so the lint does not double-count it as a live undocumented knob. |

## Seams

The cross-kit hand-off points: existing `[consumer]` registry rows above, each tagged
with a resolution kind and the overlay expected to fill it. This table sits OUTSIDE
`_registry_rows`' window (it ends at `## Allowlist`), so it never doubles as a fake
registry row. `bin/config seams` resolves each row and reports its state; the default,
module, and description come from the registry rows above and are not repeated here.

| Key | Kind | Filled by |
|---|---|---|
| wrap.before | skill | the operator, for a skill that must read the pre-landing working tree |
| wrap.after | skill | learning-kit concept flush, or the operator |
| wrap.activity_log | file | operator |
| wrap.workspace_rm | binary | operator, to remove a workspace and close idle tabs after a worktree removal |
| precedent.registry | file | operator |
| intake.url_ledger | binary | operator, the tool that owns the consumed-URL ledger |
| intake.verdicts | file | operator |
| intake.boards | file | operator |
| intake.notes | binary | operator, a recall tool over their own writing |
| knowledge.root | dir | context-kit |
| PROSE_RAG_BIN | binary | context-kit |
| understand.teach | skill | learning-kit understand lane, or the operator |

## Root-only keys

The complete set of `kit.toml` keys resolved with `kit_config_get_root` (SPEC-249's fence: a
project `.kit.toml` must never win for a key that names code a command runs or a path outside
the repo, because a project toml rides inside an untrusted PR). This table is the ONE
machine-readable source `_is_root_only` reads. It used to be inferred by grepping a row's Doc
column for the literal string `kit_config_get_root`, and five `[impl]` command-autonomy rows
above (`ship.confirm_bump`, `ship.confirm_commit`, `ship.create_changelog`,
`debug.confirm_fix`, `review.apply_findings`) documented the behavior in prose without ever
naming the accessor, so `bin/config get|list|explain` silently fenced nothing for them while
their real consumers (`commands/ship.md`, `commands/debug.md`, `commands/review-team.md`)
already read them root-only. `tests/test-config-registry.sh` AC10 asserts this table is
EXACTLY the set of keys actually passed to `kit_config_get_root` across `lib/` (plus the `opt` rows of scope `root` and the `secret` rows of `lib/adapters/*/adapter.tsv`, which `board sync` reads root-only; excluding
`lib/config/kit-config.sh`, the accessor's own definition + self-test, whose demo calls
exercise the primitive on fixture keys -- `mega.wave_cap`, `gauntlet.runner_host`,
`gauntlet.nope` -- that are not themselves root-only rows; `lib/decide/flick.sh` also reads `ledger.location` root-only, so it is listed), `commands/`,
`hooks/`, and `bin/`.

| Key |
|---|
| adopt.single_source |
| data.root |
| debug.confirm_fix |
| decide.backend |
| decide.points |
| execute.recheck_sample |
| harvest.enable |
| harvest.hook_when_sweep_on |
| intake.boards |
| intake.notes |
| intake.url_ledger |
| intake.verdicts |
| knowledge.root |
| ledger.location |
| lanes.default |
| precedent.registry |
| proof.account_ |
| proof.asset_bucket |
| proof.asset_token_ref |
| proof.base_url_ |
| proof.visual |
| review.apply_findings |
| ship.confirm_bump |
| ship.confirm_commit |
| ship.create_changelog |
| sync.multica_token_ref |
| sync.multica_url |
| understand.teach |
| wrap.activity_log |
| wrap.after |
| wrap.archive_worktree_min_age_hours |
| wrap.autoland_carry |
| wrap.before |
| wrap.build_candidates |
| wrap.build_lanes |
| wrap.carry_stray_lines |
| wrap.delete_merged_remote_branches |
| wrap.distill |
| wrap.drain_staged |
| wrap.follow_through |
| wrap.land_ignored_allow |
| wrap.merge_own_prs |
| wrap.origin_sweep_max |
| wrap.pull_past_dirty |
| wrap.roots |
| wrap.sweep_roots |
| wrap.tidy_worktrees |
| wrap.workspace_rm |

## Known gaps (documented, not enforced by this lint , out of this sub-goal's scope)


- `decide.*` is root-only but absent from the "Root-only keys" table above. `bin/flick` reads the `[decide]` block with its own one-pass reader (operator `kit.toml`, then kit-root `kit.toml`, never a project `.kit.toml`) because ten `kit_config_get_root` calls cost ten `awk` spawns, which broke its latency budget on a slow-spawn host. AC10 requires the table to equal the literal `kit_config_get_root` call sites, so listing the keys would fail it. Effect: `bin/config get decide.<key>` still shows a project override while `bin/flick` ignores it. `tests/test-flick.sh` pins the flick side.
- `observe.push_url` is root-only but absent from the "Root-only keys" table above. `lib/bench/dashboard.py` reads it with its own Python reader (operator `kit.toml`, then kit-root `kit.toml`, never the project `.kit.toml`), so AC10's `kit_config_get_root` scan cannot list it. `tests/test-bench.sh` pins the dashboard side.
- `proof.account_` and `proof.base_url_` are prefix rows. `lib/proof/asset.sh` reads `proof.account_<owner>` and `proof.base_url_<owner>` root-only, and AC10 captures the literal prefix before the variable. `bin/config get proof.account_<owner>` matches no row, so it does not fence a project override; `asset.sh` itself still reads root-only.

The seed regex is deliberately the exact reproducible command named in
`_meta/megagoals/harness-loop/goals/08-config-surface.md` step 2, scoped to a
fixed prefix family (`KIT|WAVE|QUEUE|MEGA|CC_SI|PROSE_RAG|MONEY_GATE|TIER4|MUX|TMUX|PANE|TERMINAL|STATS|CC_BACKLOG|HARVEST|BACKLOG|DWARVES`)
and to bash `$VAR`/`${VAR}` tokens only. During verification, real user-facing env
vars were found OUTSIDE that family; they are NOT covered by the drift lint
(a future sub-goal widening the prefix family, or switching the lint's detection
to the structural `${VAR:-`/`[ -n "${VAR:-}" ]` pattern instead of a prefix
allowlist, would close this), but are named here so they are not lost:
`LANE_DEESCALATE_FLOOR` (`lib/classify/lane-classify.sh`), `MUTATION_SMOKE_BASE` /
`MUTATION_SMOKE_TEST_CMD` / `MUTATION_SMOKE_RID` / `MUTATION_SMOKE_MAX`
(`lib/gate/mutation-smoke.sh`), `HANDOFF_MAX_LINES` / `WATCHDOG_STALL_SECS` /
`WATCHDOG_POLL_SECS` / `FLIP_LOCK_STALE_SECS` / `FLIP_LOCK_POLL_SECS` /
`VIEWER_CMD` / `STREAM_RETENTION_DAYS` / `NC_SKIP_WAVE_START` /
`NC_SKIP_WAVE_TOKENS` (`lib/queue/orchestrate.sh`), `GOAL_SPECS_DIR`
(`lib/goal/goal-drafts.sh`), `SPEC_RESERVE_FILE` / `SPEC_RESERVE_TTL` /
`SPEC_RESERVE_MAX_TRIES` (`lib/spec/spec-next.sh`), `SIGNIFICANCE_WORTHINESS_MIN`
(`lib/classify/significance-classify.sh`), `HERMES_BIN` (`lib/adapters/hermes/board-mirror.sh`),
`REPO_FILTER` (`lib/reflect/weekend-batch.sh`), `OFFLOAD_MAX_TOKENS`
(`hooks/output-offload.sh`), `KIT_WEEKLY_JOBS` (`deploy/macos/kit-weekly`; its
predecessor `INTEL_DIR` retired with the per-job session-intel launcher,
ADR-0034 decision 9).
