# Verification: dashboard-team-scope-whole-names

Team scope in `lib/bench/dashboard.py` guarantees that every distinct directory recorded in a session is normalised (`..`, repeated slashes, trailing slashes) and checked together: a session belongs to a team repository only when one directory has that repository name as its last path segment (the repository root or a `<repo>/.claude/worktrees/<...>` linked worktree) and every other directory is that same root or lies below it, while any non-string directory value drops the session. In team view, the host-wide runtimes table is omitted, every row source (`runs`, `events`, `sessions`, `debt`, `bench_rows`) is filtered before metrics and export serialization, and the `--max-transcripts` cap applies after the team filter. Any team option that is set (`--repos` or `[observe] repos` in config) but names no valid repository (empty after trimming, commas only, wrong type, unreadable or unparseable config file, or missing TOML reader) exits with code 2 and one stderr line for both `stats` and `export`, writing and pushing nothing; an unset option stays in personal mode.

## Green run
```
Command: /bin/bash tests/test-bench.sh (sandboxed HOME, XDG_*, GIT_CONFIG_GLOBAL, GIT_CONFIG_NOSYSTEM=1, CHROME=/nonexistent)
Exit: 0
Output:
  ok   tests/test_bench.py
  ok   tests/test_dashboard.py
  ok   tests/test_events.py
  ok   tests/test_report.py
  ok   tests/test_viewer.py
PASS: bench (5 files)
Verdict: PASS under /bin/bash 3.2.57

Command: /opt/homebrew/bin/bash tests/test-bench.sh (sandboxed)
Exit: 0
Output:
  ok   tests/test_bench.py
  ok   tests/test_dashboard.py
  ok   tests/test_events.py
  ok   tests/test_report.py
  ok   tests/test_viewer.py
PASS: bench (5 files)
Verdict: PASS under bash 5.3.20

Command: python3 lib/bench/tests/test_dashboard.py (sandboxed)
Exit: 0
Output:
ok test_alert_rules_fire
ok test_allocation_flags_partial_periods
ok test_allocation_plan_respects_demand_ceiling_and_reports_headroom
ok test_allocation_splits_by_member_and_feature
ok test_bulk_overrides_alone_do_not_fire_the_alert
ok test_collect_and_metrics
ok test_collect_sessions_carries_cwd_for_team_scope
ok test_cost_math_and_cache_multipliers
ok test_debt_legacy_wave_words_read_as_log_and_accept
ok test_debt_never_paid
ok test_debt_score_formula
ok test_export_team_scope_filters_every_row_source
ok test_hand_override_rate_counts_only_hand_on_required_phases
ok test_no_tests_defined_after_main_guard
ok test_override_via_splits_off_the_reason
ok test_push_url_ignores_the_project_kit_toml
ok test_rejected_gate_state_is_counted_and_shown
ok test_render_end_to_end_with_fixtures
ok test_runrate_refuses_single_day_extrapolation
ok test_scope_filter_matches_whole_repo_names_from_cwd
ok test_scope_filter_team_mode_is_a_hard_wall
ok test_session_without_usage_is_tolerated
ok test_sessions_counts_only
ok test_team_option_errors_exit_2_without_writing_or_pushing
ok test_team_scope_checks_every_session_directory
ok test_team_scope_marker_isolation_stats_and_pushed_body
ok test_team_view_omits_runtimes_table
ok test_transcript_cap_applies_after_team_filter
PASSED 28/28
Verdict: PASS (28/28 tests)
```

## Negative control
In a scratch copy exported from prior head `58ac2416` with only the updated `lib/bench/tests/test_dashboard.py` copied in (removing this round's fix in `lib/bench/dashboard.py`), the suite fails immediately. Each of the six planted faults injected individually into a scratch copy of `HEAD` also turns the suite RED.
```
Command: /bin/bash tests/test-bench.sh (scratch copy at 58ac2416 with updated test_dashboard.py)
Exit: 1
Output:
  ok   tests/test_bench.py
  FAIL tests/test_dashboard.py
ok test_collect_sessions_carries_cwd_for_team_scope
ok test_cost_math_and_cache_multipliers
ok test_debt_legacy_wave_words_read_as_log_and_accept
ok test_debt_never_paid
ok test_debt_score_formula
ok test_export_team_scope_filters_every_row_source
ok test_hand_override_rate_counts_only_hand_on_required_phases
ok test_no_tests_defined_after_main_guard
ok test_override_via_splits_off_the_reason
ok test_push_url_ignores_the_project_kit_toml
ok test_rejected_gate_state_is_counted_and_shown
ok test_render_end_to_end_with_fixtures
ok test_runrate_refuses_single_day_extrapolation
Traceback (most recent call last):
  File ".../neg/lib/bench/tests/test_dashboard.py", line 1030, in <module>
    fn()
  File ".../neg/lib/bench/tests/test_dashboard.py", line 432, in test_scope_filter_matches_whole_repo_names_from_cwd
    assert False, f"expected ValueError for {bad!r}"
           ^^^^^
AssertionError: expected ValueError for ''
  ok   tests/test_events.py
  ok   tests/test_report.py
  ok   tests/test_viewer.py
FAIL: 1 file(s)
Verdict: RED without the fix

Command: planted faults in scratch copy of HEAD (python3 lib/bench/tests/test_dashboard.py per fault)
Exit: 1 (each of 6)
Output:
PLANTED FAULT RED [first-directory-decides] (exit 1): assert sorted(s["session"] for s in kept) == ["s_below", "s_ddok", "s_stay", "s_wtok"] | AssertionError
PLANTED FAULT RED [last-directory-decides] (exit 1): assert sorted(s["session"] for s in kept) == ["s_below", "s_ddok", "s_stay", "s_wtok"] | AssertionError
PLANTED FAULT RED [no-normalisation] (exit 1): assert sorted(s["session"] for s in kept) == ["s_below", "s_ddok", "s_stay", "s_wtok"] | AssertionError
PLANTED FAULT RED [numeric-directory-accepted] (exit 1): assert sorted(s["session"] for s in kept) == ["s_below", "s_ddok", "s_stay", "s_wtok"] | AssertionError
PLANTED FAULT RED [runtimes-table-back] (exit 1): assert word not in body_bytes, f"forbidden marker in pushed body: {word!r}" | AssertionError: forbidden marker in pushed body: b'Agent runtimes on this host'
PLANTED FAULT RED [empty-option-is-personal] (exit 1): assert False, f"expected ValueError for {bad!r}" | AssertionError: expected ValueError for ''
Verdict: RED on all 6 planted faults
```

## Not proven
- Live network PUT via `dashboard.py export --push` was not sent to an external server; the marker test verified the exact PUT request URL, method, and payload bytes through an in-process recorder replacing `urllib.request.urlopen`.
- Sources outside this slice still appear in `sections["config"]` (`collect_config()["path"]`, `_tool_policy_path()`, `policy-data` JSON, and `kit.toml` keys) and `sections["alerts"]` (`DEFAULT_ALERTS` notes); these were left untouched.
- Only `tests/test-bench.sh` was run; CI-only suites and unrelated suites were not started.
