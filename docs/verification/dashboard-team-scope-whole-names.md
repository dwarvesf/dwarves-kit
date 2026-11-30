# Verification: dashboard-team-scope-whole-names

Team scope in `lib/bench/dashboard.py` now matches sessions by exact repository name derived from `cwd` (mapping `<repo>/.claude/worktrees/<x>` and `<repo>/.claude/worktrees/<y>/<x>` back to `<repo>`, and dropping sessions without a known working directory), filters every row source (`runs`, `events`, `sessions`, `debt`, `bench_rows`) before metrics and payload serialization, keeps personal mode byte-for-byte identical, and runs `test_scope_filter_team_mode_is_a_hard_wall` plus whole-name, worktree, and `__main__`-guard tests above the `if __name__ == "__main__":` block.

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
PASSED 23/23
Verdict: PASS (23/23 tests)
```

## Negative control
In a scratch copy exported from base commit `4f2c9a27` with only the new `lib/bench/tests/test_dashboard.py` copied in (removing the fix in `lib/bench/dashboard.py`), the suite fails immediately.
```
Command: /bin/bash tests/test-bench.sh (scratch copy at 4f2c9a27 with new test_dashboard.py)
Exit: 1
Output:
  ok   tests/test_bench.py
  FAIL tests/test_dashboard.py
ok test_alert_rules_fire
ok test_allocation_flags_partial_periods
ok test_allocation_plan_respects_demand_ceiling_and_reports_headroom
ok test_allocation_splits_by_member_and_feature
ok test_bulk_overrides_alone_do_not_fire_the_alert
ok test_collect_and_metrics
Traceback (most recent call last):
  File ".../base/lib/bench/tests/test_dashboard.py", line 582, in <module>
    fn()
  File ".../base/lib/bench/tests/test_dashboard.py", line 473, in test_collect_sessions_carries_cwd_for_team_scope
    assert by_id["s1"]["cwd"] == "/Users/dev/ws/kit"
           ~~~~~~~~~~~^^^^^^^
KeyError: 'cwd'
  ok   tests/test_events.py
  ok   tests/test_report.py
  ok   tests/test_viewer.py
FAIL: 1 file(s)
Verdict: RED without the fix

Command: python3 -c 'import sys; sys.path.insert(0, "lib/bench/tests"); import test_dashboard as t; t.test_scope_filter_matches_whole_repo_names_from_cwd()' (on base 4f2c9a27)
Exit: 1
Output:
Traceback (most recent call last):
  File "<string>", line 1, in <module>
  File ".../lib/bench/tests/test_dashboard.py", line 412, in test_scope_filter_matches_whole_repo_names_from_cwd
    assert [s.get("cwd") for s in kept] == [
           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
AssertionError
Verdict: RED on exact-name matching without the fix
```

## Not proven
- Live HTTP PUT through `dashboard.py export --push` was not sent over the network; only payload generation to `--out` (the exact JSON body `--push` transmits) was verified locally.
- Host-level metadata in `config` (`kit.toml`), `policy` (`tool-policy.json`), and `runtimes` (`collect_runtimes()`) is unchanged; only per-run and per-session row sources (`runs`, `events`, `sessions`, `debt`, `bench_rows`) are scoped by `--repos`.
- Only `tests/test-bench.sh` was executed; unrelated repo test suites were not run.
