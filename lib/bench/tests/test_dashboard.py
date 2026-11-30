"""Offline self-check for dashboard.py: fixture ledgers + fixture transcripts,
no dependence on this host's real logs."""
import datetime as dtm
import json
from collections import Counter
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import dashboard  # noqa: E402

NOW = dtm.datetime.now(dtm.timezone.utc)


def _ledger(ts_offset_min, lane="full", classified="full", phases=(("build", "ran", "ok"),)):
    t = (NOW - dtm.timedelta(minutes=ts_offset_min)).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = [f"{t} | START | lane={lane} classified={classified} type=spec-feature repo=demo"]
    lines += [f"{t} | GATE | {p} | {s} | {r}" for p, s, r in phases]
    return "\n".join(lines) + "\n"


def _fixture_logs(d):
    runs = Path(d, "runs")
    runs.mkdir()
    (runs / "clean.log").write_text(_ledger(60, phases=[
        ("think", "ran", "read"), ("build", "ran", "code"), ("ship", "ran", "pr")]))
    (runs / "misfired.log").write_text(_ledger(120, lane="tiny", classified="full",
                                               phases=[("build", "ran", "code")]))
    (runs / "overridden.log").write_text(_ledger(30, phases=[
        ("build", "ran", "code"), ("reflect", "override", "conductor owns retro")]))
    return d


def test_collect_and_metrics():
    with tempfile.TemporaryDirectory() as d:
        _fixture_logs(d)
        runs = dashboard.collect_runs(d)
        assert len(runs) == 3
        assert sum(1 for r in runs if r["misfire"]) == 1
        m = dashboard.fleet_metrics(runs, dashboard.collect_events(d), 30)
        assert m["runs"] == 3 and m["misfires"] == 1
        assert m["overridden"] == 1
        assert len(m["trend_runs"]) == 30 and sum(m["trend_runs"]) == 3
        evs = dashboard.collect_events(d)
        assert len(evs) == 6 and evs[0]["ts"] >= evs[-1]["ts"]


def test_rejected_gate_state_is_counted_and_shown():
    """`rejected` is a fail state: counted apart from ran/skipped/override, drawn in the
    verdict mix, chipped REJECTED, and never counted as a present required gate."""
    with tempfile.TemporaryDirectory() as d:
        runs_dir = Path(d, "runs")
        runs_dir.mkdir()
        (runs_dir / "rej.log").write_text(_ledger(10, phases=[
            ("think", "ran", "read"), ("validate", "rejected", "NEEDS-REVISION: 1 critical")]))
        runs = dashboard.collect_runs(d)
        events = dashboard.collect_events(d)
        m = dashboard.fleet_metrics(runs, events, 30)
        assert m["rejected"] == 1 and m["skipped"] == 0 and m["ran"] == 1
        assert ("validate", 0, 0, 0, 1) in m["phase_mix"]
        mix = dashboard.verdict_mix(m["phase_mix"])
        assert "rejected" in mix and "✗" in mix
        assert "✗ REJECTED" in dashboard._chip("rejected")
        assert "chip bad" in dashboard._chip("rejected")
        page = dashboard.session_detail("rej", d)
        assert "step rej" in page and "✗ REJECTED" in page


def _hand_rate_fixture(d):
    """normal lane. Required: think spec validate design-record build review docs ship (grill and
    test-plan are light). Hand overrides count only on a required phase; a plan, batch,
    inherit or lane-lower row, a light phase, and a tag-less old row (reads as hand) differ."""
    runs_dir = Path(d, "runs")
    runs_dir.mkdir()
    t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")

    def ledger(name, rows, lane="normal"):
        body = [f"{t} | START | lane={lane} classified={lane} type=spec-feature repo=demo"]
        body += [f"{t} | GATE | {p} | {s} | {r}" for p, s, r in rows]
        (runs_dir / f"{name}.log").write_text("\n".join(body) + "\n")

    ledger("bulk", [("think", "override", "r1 | via=plan"), ("spec", "override", "r2 | via=batch"),
                    ("validate", "override", "r3 | via=inherit"), ("build", "ran", "ok")])
    ledger("lone", [("spec", "override", "small spec | via=hand"), ("build", "ran", "ok")])
    ledger("old", [("spec", "override", "written before the tag existed"), ("build", "ran", "ok")])
    ledger("light", [("grill", "override", "light phase | via=hand"), ("build", "ran", "ok")])
    ledger("lowered", [("lane-lower", "override", "full -> tiny: x | via=lane-lower"), ("build", "ran", "ok")])


def test_override_via_splits_off_the_reason():
    with tempfile.TemporaryDirectory() as d:
        _hand_rate_fixture(d)
        evs = {(e["rid"], e["phase"]): e for e in dashboard.collect_events(d)}
        assert evs[("bulk", "think")]["reason"] == "r1" and evs[("bulk", "think")]["via"] == "plan"
        assert evs[("old", "spec")]["via"] == "hand" and evs[("old", "spec")]["reason"].startswith("written")
        assert evs[("bulk", "build")]["via"] == ""
        runs = {r["rid"]: r for r in dashboard.collect_runs(d)}
        assert runs["bulk"]["gates"]["think"] == ("override", "r1")
        assert runs["bulk"]["via"] == {"think": "plan", "spec": "batch", "validate": "inherit"}


def test_hand_override_rate_counts_only_hand_on_required_phases():
    """The alert reads hand overrides on required phases; the all-source override_rate is kept."""
    with tempfile.TemporaryDirectory() as d:
        _hand_rate_fixture(d)
        runs = dashboard.collect_runs(d)
        m = dashboard.fleet_metrics(runs, dashboard.collect_events(d), 30)
        assert m["overridden"] == 7 and m["gate_records"] == 12
        assert m["hand_overridden"] == 2          # lone spec + old tag-less spec; grill is light
        assert m["hand_override_rate"] == round(2 / 12, 3)
        assert m["override_rate"] == round(7 / 12, 3)
        alert = {a["id"]: a for a in dashboard.eval_alerts(m, dashboard.DEFAULT_ALERTS)}["override-rate"]
        assert alert["metric"] == "hand_override_rate" and alert["threshold"] == 0.15
        assert alert["firing"] is True and alert["value"] == m["hand_override_rate"]


def test_bulk_overrides_alone_do_not_fire_the_alert():
    with tempfile.TemporaryDirectory() as d:
        runs_dir = Path(d, "runs")
        runs_dir.mkdir()
        t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")
        (runs_dir / "bulk.log").write_text("\n".join([
            f"{t} | START | lane=normal classified=normal type=spec-feature repo=demo",
            f"{t} | GATE | think | override | a | via=plan",
            f"{t} | GATE | spec | override | b | via=plan",
            f"{t} | GATE | build | ran | ok"]) + "\n")
        m = dashboard.fleet_metrics(dashboard.collect_runs(d), dashboard.collect_events(d), 30)
        assert m["override_rate"] > 0.15 and m["hand_override_rate"] == 0
        fired = {a["id"]: a["firing"] for a in dashboard.eval_alerts(m, dashboard.DEFAULT_ALERTS)}
        assert fired["override-rate"] is False


def test_alert_rules_fire():
    m = {"hand_override_rate": 0.5, "misfire_rate": 0.0, "skip_rate": 0.1, "runs": 3}
    fired = {a["id"]: a["firing"] for a in dashboard.eval_alerts(m, dashboard.DEFAULT_ALERTS)}
    assert fired["override-rate"] is True
    assert fired["misfire-rate"] is False
    assert fired["no-runs"] is False


def test_sessions_counts_only():
    """Transcript scan must aggregate tool names and never leak content text."""
    with tempfile.TemporaryDirectory() as d:
        proj = Path(d, "proj-demo")
        proj.mkdir()
        lines = [
            {"timestamp": "2026-07-25T01:00:00Z", "message": {"model": "claude-sonnet-5",
             "content": [{"type": "tool_use", "name": "Bash"},
                         {"type": "text", "text": "SECRET-CONTENT-NEVER-RENDER"}]}},
            {"timestamp": "2026-07-25T01:10:00Z", "message": {"content": [
                {"type": "tool_use", "name": "mcp__figma__get_figma_data"}]}},
        ]
        (proj / "sess1.jsonl").write_text("\n".join(json.dumps(x) for x in lines))
        sessions = dashboard.collect_sessions(d, 5)
        assert len(sessions) == 1
        s = sessions[0]
        assert s["tools"]["Bash"] == 1 and s["mins"] == 10
        assert not any("SECRET-CONTENT" in k for k in s["tools"])


def test_render_end_to_end_with_fixtures():
    with tempfile.TemporaryDirectory() as d:
        _fixture_logs(d)
        runs = dashboard.collect_runs(d)
        m = dashboard.fleet_metrics(runs, dashboard.collect_events(d), 30)
        payload = dashboard.render_sections(runs, dashboard.collect_events(d),
                         [{"session": "abc", "project": "demo",
                           "models": Counter({"claude-sonnet-5": 1}),
                           "tools": Counter({"Bash": 3, "mcp__figma__get": 1}), "mins": 10,
                           "day": "2026-07-25", "cost": 1.5,
                           "tok": Counter({"input_tokens": 100, "output_tokens": 200}),
                           "per_model": {"claude-sonnet-5": Counter({"input_tokens": 100,
                                                                     "output_tokens": 200})},
                           "tiers": Counter({"standard": 1}), "versions": Counter({"2.1": 1}),
                           "side": Counter({"main": 1}), "branches": Counter()}],
                         [{"ts": "2026-07-25T00:00:00", "task": "t", "model": "haiku",
                           "executor": "model", "pass": False, "cost_usd": 0.1,
                           "fail_detail": "FAIL case 1"}],
                         m, dashboard.eval_alerts(m, dashboard.DEFAULT_ALERTS))
        assert payload["schema"] == 1 and payload["counts"]["runs"] == len(runs)
        # every SPA view id must have a fragment; the id list is the frontend contract
        assert set(payload["sections"]) == {
            "fleet", "explorer", "stream", "tools", "cost", "efficiency",
            "allocation", "runtime", "debt", "config", "bench", "alerts"}
        html = "".join(payload["sections"].values())
        for probe in ["Run explorer", "misfired", "FAIL case 1", "figma", "FIRING", "ok"]:
            assert probe in html, probe
        assert json.loads(json.dumps(payload))  # round-trips as plain JSON
        node = shutil.which("node")
        if node:
            p = Path(d, "d.js")
            p.write_text(payload["js"])
            assert subprocess.run([node, "--check", str(p)],
                                  capture_output=True).returncode == 0


def test_cost_math_and_cache_multipliers():
    """Money is computed, so the arithmetic gets a check: sonnet-5 at $3/$15 per MTok,
    with cache read at 0.1x input and cache write at 1.25x input."""
    tok = Counter({"input_tokens": 1_000_000, "output_tokens": 1_000_000,
                   "cache_read_input_tokens": 1_000_000,
                   "cache_creation_input_tokens": 1_000_000})
    # 3 (fresh) + 15 (output) + 0.30 (read) + 3.75 (write) = 22.05
    assert abs(dashboard.model_cost("claude-sonnet-5", tok) - 22.05) < 1e-9
    # dated snapshots price via longest-prefix match
    assert dashboard.price_for("claude-haiku-4-5-20251001") == (1.0, 5.0)
    # an unknown model is not silently guessed
    assert dashboard.price_for("claude-unreleased-9") is None
    assert dashboard.model_cost("claude-unreleased-9", tok) == 0.0


def test_runrate_refuses_single_day_extrapolation():
    """One day of data must not become a 30x projection."""
    one = [{"project": "p", "day": "2026-07-25", "cost": 100.0, "tok": Counter(),
            "per_model": {}, "tiers": Counter(), "versions": Counter(),
            "side": Counter(), "models": Counter(), "tools": Counter()}]
    m1 = dashboard.money_metrics(one, 30)
    assert m1["projected_30d"] is None and m1["daily_burn"] is None
    two = one + [{**one[0], "day": "2026-07-26"}]
    m2 = dashboard.money_metrics(two, 30)
    assert m2["daily_burn"] == 100.0 and m2["projected_30d"] == 3000.0


def test_session_without_usage_is_tolerated():
    """A tool-only session (no billed messages) must not crash the money plane."""
    m = dashboard.money_metrics([{"project": "p", "models": Counter(), "tools": Counter({"Bash": 1})}], 30)
    assert m["total_cost"] == 0.0 and m["sessions"] == 1


def test_debt_score_formula():
    """v1 formula per the brief: 100 - 10*hi - 4*lo - min(20, staleness)."""
    import datetime as dtm
    import tempfile
    lines = """\
2026-07-01T00:00:00Z | DEBT | significance=high worthiness=high verdict=tap response=defer reason=old-item
2026-07-10T00:00:00Z | DEBT | significance=high worthiness=high verdict=tap response=engage reason=paid via weekend batch
2026-07-20T00:00:00Z | DEBT | significance=high worthiness=high verdict=tap response=defer reason=new-high
2026-07-21T00:00:00Z | DEBT | significance=low worthiness=high verdict=tap response=defer reason=new-low
2026-07-22T00:00:00Z | DEBT | significance=low worthiness=low verdict=not-significant reason=noise
"""
    with tempfile.TemporaryDirectory() as d:
        Path(d, "runs").mkdir()
        Path(d, "runs", "x.log").write_text(lines)
        debt = dashboard.collect_debt(d)
        assert len(debt) == 5
        dm = dashboard.debt_metrics(debt)
        # open = the two defers after the 07-10 paydown; the 07-01 defer is cleared
        assert dm["open_high"] == 1 and dm["open_low"] == 1
        assert dm["last_paydown"] == "2026-07-10"
        stale = min(20, (dashboard.now() - dtm.datetime(2026, 7, 10, tzinfo=dtm.timezone.utc)).days)
        assert dm["score"] == max(0, 100 - 10 - 4 - stale)


def test_debt_legacy_wave_words_read_as_log_and_accept():
    """Rows stored before the rename (verdict=wave, response=wave) read as log / accept, so the
    verdict mix and the score match the same ledger written with the new words."""
    import tempfile
    old = """\
2026-07-20T00:00:00Z | DEBT | significance=high worthiness=low verdict=wave reason=silent
2026-07-21T00:00:00Z | DEBT | significance=high worthiness=high verdict=tap response=wave reason=ok
2026-07-22T00:00:00Z | DEBT | significance=high worthiness=high verdict=tap response=defer reason=open
"""
    new = old.replace("verdict=wave", "verdict=log").replace("response=wave", "response=accept")
    out = {}
    for name, text in (("old", old), ("new", new)):
        with tempfile.TemporaryDirectory() as d:
            Path(d, "runs").mkdir()
            Path(d, "runs", "x.log").write_text(text)
            debt = dashboard.collect_debt(d)
            out[name] = (dashboard.debt_metrics(debt), [(x["verdict"], x["response"]) for x in debt])
    assert out["old"][1] == out["new"][1] == [("log", ""), ("tap", "accept"), ("tap", "defer")]
    assert out["old"][0]["verdicts"] == out["new"][0]["verdicts"] == {"log": 1, "tap": 2}
    assert out["old"][0]["score"] == out["new"][0]["score"]


def test_debt_never_paid():
    dm = dashboard.debt_metrics([])
    assert dm["score"] == 80 and dm["last_paydown"] is None  # 100 - 20 staleness cap


def _alloc_sessions():
    """Two members, two periods, distinct branches, known costs."""
    def s(proj, day, cost, branch, out=200_000):
        return {"project": proj, "day": day, "cost": cost,
                "tok": Counter({"output_tokens": out, "cache_read_input_tokens": 900_000,
                                "input_tokens": 100}),
                "per_model": {"claude-sonnet-5": Counter({"output_tokens": out,
                                                          "input_tokens": 100})},
                "branches": Counter({branch: 8, "main": 2}),
                "models": Counter(), "tools": Counter(), "tiers": Counter(),
                "versions": Counter(), "side": Counter(), "sessions": 1}
    return [
        s("alpha", "2026-07-13", 40.0, "feat/a1"),   # W28
        s("alpha", "2026-07-20", 100.0, "feat/a2"),  # W29
        s("beta", "2026-07-20", 50.0, "fix/b1"),
    ]


def test_allocation_splits_by_member_and_feature():
    a = dashboard.allocation_metrics(_alloc_sessions(), "week")
    assert a["current_key"] == "2026-W30" or a["current_key"].startswith("2026-W")
    names = [m["member"] for m in a["members"]]
    assert names[0] == "alpha" and "beta" in names
    alpha = a["members"][0]
    # a session's cost splits across the branches it touched, by message share (8:2)
    feats = {f["name"]: f["cost"] for f in alpha["features"]}
    assert abs(feats["feat/a2"] - 80.0) < 0.01, feats
    assert abs(feats["main"] - 20.0) < 0.01, feats
    # main is reported, but flagged as unattributed rather than sold as a feature
    assert {f["name"]: f["attributed"] for f in alpha["features"]}["main"] is False
    assert abs(alpha["share"] - 100 / 150) < 0.01


def test_allocation_plan_respects_demand_ceiling_and_reports_headroom():
    """The bug this guards: a large member hitting the concentration cap used to
    dump the residual on tiny members (a $44 spender proposed $549)."""
    a = dashboard.allocation_metrics(_alloc_sessions(), "week", budget=10_000)
    by = {p["member"]: p for p in a["plan"]}
    for m in a["members"]:
        ceiling = max(m["cost"] * dashboard.DEMAND_HEADROOM,
                      m["cost"] * dashboard.FLOOR_DEMAND_CAP)
        assert by[m["member"]]["proposed"] <= ceiling + 0.01, by[m["member"]]
    # every proposal stays demand-anchored: at most 3x what the member actually spent
    for m in a["members"]:
        assert by[m["member"]]["proposed"] <= m["cost"] * dashboard.FLOOR_DEMAND_CAP + 0.01
    assert a["unallocated"] > 9_000, a["unallocated"]  # budget far exceeds demand
    assert sum(p["proposed"] for p in a["plan"]) + a["unallocated"] <= 10_000 + 0.01


def test_allocation_flags_partial_periods():
    a = dashboard.allocation_metrics(_alloc_sessions(), "week")
    # the sample starts mid-week and the last period is in progress
    assert a["partial"], "partial periods must be flagged"
    md = dashboard.allocation_markdown(a)
    assert "not comparable" in md or "no prior period" in md
    assert "Sample:" in md


def test_push_url_ignores_the_project_kit_toml():
    import os
    with tempfile.TemporaryDirectory() as d:
        proj, op = Path(d, "proj"), Path(d, "op")
        proj.mkdir()
        op.mkdir()
        (proj / ".kit.toml").write_text('[observe]\npush_url = "https://project.example"\nrepos = "demo"\n')
        saved = (os.getcwd(), os.environ.get("KIT_CONFIG_OPERATOR"))
        os.environ["KIT_CONFIG_OPERATOR"] = str(op)
        os.chdir(proj)
        try:
            assert dashboard.observe_config("push_url") != "https://project.example"
            assert dashboard.observe_config("repos") == "demo"  # other keys keep the project layer
            (op / "kit.toml").write_text('[observe]\npush_url = "https://operator.example"\n')
            assert dashboard.observe_config("push_url") == "https://operator.example"
        finally:
            os.chdir(saved[0])
            if saved[1] is None:
                os.environ.pop("KIT_CONFIG_OPERATOR", None)
            else:
                os.environ["KIT_CONFIG_OPERATOR"] = saved[1]


def test_scope_filter_team_mode_is_a_hard_wall():
    runs = [{"rid": "a", "meta": {"repo": "kit"}}, {"rid": "b", "meta": {"repo": "other"}}]
    events = [{"rid": "a"}, {"rid": "b"}, {"rid": "b"}]
    sessions = [
        {"project": "-ws-kit", "cwd": "/ws/kit"},
        {"project": "-ws-other", "cwd": "/ws/other"},
        {"project": "-ws-third", "cwd": "/ws/third"},
    ]
    r, e, s, scope = dashboard.scope_filter(runs, events, sessions, "kit")
    assert [x["rid"] for x in r] == ["a"]
    assert all(x["rid"] == "a" for x in e)
    assert [x["cwd"] for x in s] == ["/ws/kit"]
    assert scope == {"mode": "team", "repos": ["kit"]}
    # personal mode: no filter, everything passes
    r2, e2, s2, scope2 = dashboard.scope_filter(runs, events, sessions, None)
    assert r2 == runs and e2 == events and s2 == sessions
    assert scope2 == {"mode": "personal"}


def test_scope_filter_matches_whole_repo_names_from_cwd():
    """Team scope matches only the exact final path segment of cwd (or the repo
    owning a linked worktree); folder names and missing cwd are never accepted."""
    sessions = [
        {"project": "-ws-kit", "cwd": "/ws/kit"},
        {"project": "-ws-kit", "cwd": "/ws/kit/"},
        {"project": "-ws-dwarves-kit", "cwd": "/ws/dwarves-kit"},
        {"project": "-ws-kit-internal", "cwd": "/ws/kit-internal"},
        {"project": "-ws-my-kit", "cwd": "/ws/my-kit"},
        {"project": "-ws-KIT", "cwd": "/ws/KIT"},
        {"project": "-ws-kit", "cwd": "/ws/kit/sub"},
        {"project": "-ws-kit"},
        {"project": "-ws-kit", "cwd": None},
        {"project": "-ws-kit", "cwd": ""},
        {"project": "-ws-kit-wt1", "cwd": "/ws/kit/.claude/worktrees/feat-a"},
        {"project": "-ws-kit-wt2", "cwd": "/ws/kit/.claude/worktrees/team/feat-b"},
        {"project": "-ws-other-wt", "cwd": "/ws/other/.claude/worktrees/kit"},
        {"project": "-ws-root-wt", "cwd": "/.claude/worktrees/kit"},
        {"project": "-ws-forge", "cwd": "/ws/forge"},
        {"project": "-ws-kit-v2", "cwd": "/ws/kit.v2"},
        {"project": "-ws-kitXv2", "cwd": "/ws/kitXv2"},
        {"project": "-ws-cpp", "cwd": "/ws/c++"},
        {"project": "-ws-cplus", "cwd": "/ws/c+"},
    ]
    # Exact name "kit" excludes substring neighbors, wrong case, subdirs, and missing cwd
    _, _, kept, scope = dashboard.scope_filter([], [], sessions, "kit")
    assert scope == {"mode": "team", "repos": ["kit"]}
    assert [s.get("cwd") for s in kept] == [
        "/ws/kit",
        "/ws/kit/",
        "/ws/kit/.claude/worktrees/feat-a",
        "/ws/kit/.claude/worktrees/team/feat-b",
    ]
    # Two repositories and spaces around the comma
    _, _, kept2, scope2 = dashboard.scope_filter([], [], sessions, " kit , forge ")
    assert scope2 == {"mode": "team", "repos": ["kit", "forge"]}
    assert [s.get("cwd") for s in kept2] == [
        "/ws/kit",
        "/ws/kit/",
        "/ws/kit/.claude/worktrees/feat-a",
        "/ws/kit/.claude/worktrees/team/feat-b",
        "/ws/forge",
    ]
    # Empty, comma-only, or wrong-type repo options raise ValueError (never personal mode)
    for bad in ("", "   ", ",", " , ", ["kit"], 123, False):
        try:
            dashboard.scope_filter([], [], sessions, bad)
            assert False, f"expected ValueError for {bad!r}"
        except ValueError:
            pass
    # Unset (None) stays in personal mode and keeps every session
    _, _, kept_all, scope_p = dashboard.scope_filter([], [], sessions, None)
    assert scope_p == {"mode": "personal"}
    assert kept_all == sessions
    # Repo names with regex metacharacters match literally
    _, _, kept_rx, _ = dashboard.scope_filter([], [], sessions, "kit.v2,c++")
    assert [s.get("cwd") for s in kept_rx] == ["/ws/kit.v2", "/ws/c++"]


def test_collect_sessions_carries_cwd_for_team_scope():
    """collect_sessions carries cwd from transcript lines; team scope ignores folder names."""
    with tempfile.TemporaryDirectory() as d:
        fixtures = [
            ("-Users-dev-ws-kit", "s1.jsonl", [
                {"timestamp": "2026-07-25T01:00:00Z", "cwd": "/Users/dev/ws/kit",
                 "message": {"model": "claude-sonnet-5",
                             "content": [{"type": "tool_use", "name": "Read"}],
                             "usage": {"input_tokens": 100, "output_tokens": 50}}},
            ]),
            ("-Users-dev-ws-dwarves-kit", "s2.jsonl", [
                {"timestamp": "2026-07-25T01:05:00Z", "cwd": "/Users/dev/ws/dwarves-kit",
                 "message": {"model": "claude-sonnet-5",
                             "content": [{"type": "tool_use", "name": "Write"}],
                             "usage": {"input_tokens": 200, "output_tokens": 80}}},
            ]),
            ("-Users-dev-ws-kit-wt", "s3.jsonl", [
                {"timestamp": "2026-07-25T01:10:00Z"},
                {"timestamp": "2026-07-25T01:11:00Z",
                 "cwd": "/Users/dev/ws/kit/.claude/worktrees/group/wt-1",
                 "message": {"model": "claude-sonnet-5",
                             "content": [{"type": "tool_use", "name": "Bash"}]}},
            ]),
            ("-Users-dev-ws-kit-nocwd", "s4.jsonl", [
                {"timestamp": "2026-07-25T01:15:00Z",
                 "message": {"model": "claude-sonnet-5",
                             "content": [{"type": "tool_use", "name": "Glob"}]}},
            ]),
        ]
        for folder, fname, rows in fixtures:
            p = Path(d, folder)
            p.mkdir()
            (p / fname).write_text("\n".join(json.dumps(x) for x in rows))
        sessions = dashboard.collect_sessions(d, 10)
        by_id = {s["session"]: s for s in sessions}
        assert by_id["s1"]["cwd"] == "/Users/dev/ws/kit"
        assert by_id["s2"]["cwd"] == "/Users/dev/ws/dwarves-kit"
        assert by_id["s3"]["cwd"] == "/Users/dev/ws/kit/.claude/worktrees/group/wt-1"
        assert by_id["s4"]["cwd"] is None
        _, _, team_s, _ = dashboard.scope_filter([], [], sessions, "kit")
        assert sorted(s["session"] for s in team_s) == ["s1", "s3"]
        # Personal mode preserves every session and every number
        _, _, pers_s, scope_p = dashboard.scope_filter([], [], sessions, None)
        assert scope_p == {"mode": "personal"}
        assert pers_s == sessions
        assert dashboard.money_metrics(pers_s, 30) == dashboard.money_metrics(sessions, 30)


def test_export_team_scope_filters_every_row_source():
    """Every row source entering the exported payload passes the team filter, while
    personal mode leaves all rows intact."""
    import os
    with tempfile.TemporaryDirectory() as d:
        log_dir = Path(d, "logs")
        runs_dir = log_dir / "runs"
        runs_dir.mkdir(parents=True)
        t = (NOW - dtm.timedelta(minutes=10)).strftime("%Y-%m-%dT%H:%M:%SZ")
        (runs_dir / "run-kit.log").write_text("\n".join([
            f"{t} | START | lane=normal classified=normal type=spec-feature repo=kit",
            f"{t} | GATE | build | ran | ok",
            f"{t} | DEBT | significance=high worthiness=high verdict=tap response=defer reason=kit-owed-item",
        ]) + "\n")
        (runs_dir / "run-other.log").write_text("\n".join([
            f"{t} | START | lane=normal classified=normal type=spec-feature repo=dwarves-kit",
            f"{t} | GATE | build | ran | ok",
            f"{t} | DEBT | significance=high worthiness=high verdict=tap response=defer reason=other-owed-item",
        ]) + "\n")
        tdir = Path(d, "transcripts")
        for folder, fname, row in [
            ("-ws-kit", "t1.jsonl", {
                "timestamp": t, "cwd": "/ws/kit",
                "message": {"model": "claude-sonnet-5",
                            "content": [{"type": "tool_use", "name": "Read"}],
                            "usage": {"input_tokens": 100, "output_tokens": 50}}}),
            ("-ws-dwarves-kit", "t2.jsonl", {
                "timestamp": t, "cwd": "/ws/dwarves-kit",
                "message": {"model": "claude-sonnet-5",
                            "content": [{"type": "tool_use", "name": "Write"}],
                            "usage": {"input_tokens": 300, "output_tokens": 90}}}),
            ("-ws-kit-missing", "t3.jsonl", {
                "timestamp": t,
                "message": {"model": "claude-sonnet-5",
                            "content": [{"type": "tool_use", "name": "Glob"}]}}),
        ]:
            p = tdir / folder
            p.mkdir(parents=True)
            (p / fname).write_text(json.dumps(row) + "\n")
        home = Path(d, "home")
        home.mkdir()
        env = {**os.environ, "HOME": str(home), "XDG_CONFIG_HOME": str(home / "cfg"),
               "XDG_STATE_HOME": str(home / "state"), "XDG_CACHE_HOME": str(home / "cache"),
               "XDG_DATA_HOME": str(home / "data"), "KIT_CONFIG_OPERATOR": str(home / "op")}
        dash = str(Path(__file__).resolve().parents[1] / "dashboard.py")
        team_out = Path(d, "team.json")
        res = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--repos", "kit", "--out", str(team_out)],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert res.returncode == 0, res.stderr
        team_payload = json.loads(team_out.read_text())
        assert team_payload["scope"] == {"mode": "team", "repos": ["kit"]}
        assert team_payload["counts"]["runs"] == 1
        assert team_payload["counts"]["events"] == 1
        assert team_payload["counts"]["sessions"] == 1
        assert team_payload["counts"]["bench_cells"] == 0
        blob = json.dumps(team_payload)
        data_blob = json.dumps({k: v for k, v in team_payload["sections"].items() if k != "config"})
        assert "run-kit" in blob and "kit owed item" in blob
        assert "dwarves-kit" not in data_blob
        for forbidden in ("run-other", "other owed item", "t2", "t3"):
            assert forbidden not in blob, f"excluded item present in team payload: {forbidden}"
        # Personal mode retains every run, session, and debt row
        pers_out = Path(d, "personal.json")
        res2 = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--out", str(pers_out)],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert res2.returncode == 0, res2.stderr
        pers_payload = json.loads(pers_out.read_text())
        assert pers_payload["scope"] == {"mode": "personal"}
        assert pers_payload["counts"]["runs"] == 2
        assert pers_payload["counts"]["events"] == 2
        assert pers_payload["counts"]["sessions"] == 3
        pers_blob = json.dumps(pers_payload)
        assert "run-other" in pers_blob and "other owed item" in pers_blob


def _sandbox_env(home):
    import os
    return {
        **os.environ,
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / "cfg"),
        "XDG_STATE_HOME": str(home / "state"),
        "XDG_CACHE_HOME": str(home / "cache"),
        "XDG_DATA_HOME": str(home / "data"),
        "GIT_CONFIG_GLOBAL": str(home / "gitconfig"),
        "GIT_CONFIG_NOSYSTEM": "1",
        "CHROME": "/nonexistent",
        "KIT_CONFIG_OPERATOR": str(home / "op"),
    }


def _transcript_row(ts, cwd=..., tool="Read", branch=None, in_tok=100, out_tok=50):
    row = {
        "timestamp": ts,
        "message": {
            "model": "claude-sonnet-5",
            "content": [{"type": "tool_use", "name": tool}],
            "usage": {"input_tokens": in_tok, "output_tokens": out_tok},
        },
    }
    if cwd is not ...:
        row["cwd"] = cwd
    if branch is not None:
        row["gitBranch"] = branch
    return row


def test_team_scope_checks_every_session_directory():
    """Every distinct cwd in a session is checked after normalization; leaving the repo
    or carrying any non-string cwd excludes the session."""
    t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")
    with tempfile.TemporaryDirectory() as d:
        cases = [
            ("s_stay", ["/ws/kit", "/ws/kit/lib", "/ws/kit//sub/"]),
            ("s_away", ["/ws/kit", "/ws/other"]),
            ("s_in", ["/ws/other", "/ws/kit"]),
            ("s_below", ["/ws/kit/lib", "/ws/kit"]),
            ("s_sub", ["/ws/kit/lib"]),
            ("s_wtok", ["/ws/kit/.claude/worktrees/feat-a",
                        "/ws/kit/.claude/worktrees/feat-a/lib", "/ws/kit/src"]),
            ("s_wtout", ["/ws/kit/.claude/worktrees/feat-a", "/ws/other"]),
            ("s_ddout", ["/ws/kit", "/ws/kit/../other"]),
            ("s_ddok", ["/ws/kit/lib/..", "/ws/kit/a/../b"]),
            ("s_num", ["/ws/kit", 123]),
            ("s_num0", ["/ws/kit", 0]),
            ("s_none", ["/ws/kit", None]),
            ("s_2root", ["/ws1/kit", "/ws2/kit"]),
            ("s_2repo", ["/ws/kit", "/ws/forge"]),
        ]
        for name, dirs in cases:
            p = Path(d, f"-ws-{name}")
            p.mkdir()
            rows = [_transcript_row(t, cwd=c) for c in dirs]
            (p / f"{name}.jsonl").write_text("\n".join(json.dumps(r) for r in rows) + "\n")
        sessions = dashboard.collect_sessions(d, 50)
        _, _, kept, scope = dashboard.scope_filter([], [], sessions, "kit")
        assert scope == {"mode": "team", "repos": ["kit"]}
        assert sorted(s["session"] for s in kept) == ["s_below", "s_ddok", "s_stay", "s_wtok"]
        by_id = {s["session"]: s for s in sessions}
        assert by_id["s_away"]["cwds"] == ["/ws/kit", "/ws/other"]
        assert by_id["s_num"]["cwds"] == ["/ws/kit", 123]
        # Moving between two team repos still drops the session
        _, _, kept_two, _ = dashboard.scope_filter([], [], sessions, "kit,forge")
        assert "s_2repo" not in {s["session"] for s in kept_two}
        # Direct scope_filter check for a standalone numeric directory
        _, _, kept_num, _ = dashboard.scope_filter([], [], [{"project": "p", "cwd": 123}], "kit")
        assert kept_num == []


def test_team_view_omits_runtimes_table():
    """Team exports omit the host-wide runtimes table; personal exports keep it."""
    t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")
    with tempfile.TemporaryDirectory() as d:
        log_dir = Path(d, "logs")
        (log_dir / "runs").mkdir(parents=True)
        tdir = Path(d, "transcripts")
        (tdir / "-ws-kit").mkdir(parents=True)
        (tdir / "-ws-kit" / "t1.jsonl").write_text(json.dumps(_transcript_row(t, cwd="/ws/kit")) + "\n")
        home = Path(d, "home")
        (home / ".claude" / "projects" / "other").mkdir(parents=True)
        (home / ".claude" / "projects" / "other" / "host.jsonl").write_text("{}\n")
        (home / ".codex" / "sessions" / "2026" / "07" / "25").mkdir(parents=True)
        (home / ".codex" / "sessions" / "2026" / "07" / "25" / "rollout.jsonl").write_text("{}\n")
        env = _sandbox_env(home)
        dash = str(Path(__file__).resolve().parents[1] / "dashboard.py")
        team_out = Path(d, "team.json")
        r_team = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--repos", "kit", "--out", str(team_out)],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert r_team.returncode == 0, r_team.stderr
        team_cfg = json.loads(team_out.read_text())["sections"]["config"]
        assert "Agent runtimes on this host" not in team_cfg
        assert "store files" not in team_cfg
        pers_out = Path(d, "personal.json")
        r_pers = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--out", str(pers_out)],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert r_pers.returncode == 0, r_pers.stderr
        pers_cfg = json.loads(pers_out.read_text())["sections"]["config"]
        assert "Agent runtimes on this host" in pers_cfg


def test_team_option_errors_exit_2_without_writing_or_pushing():
    """Every misconfigured team option exits 2 with one line for stats and export,
    writing and pushing nothing; an unset option stays personal."""
    import io
    import os
    import urllib.request

    dash = str(Path(__file__).resolve().parents[1] / "dashboard.py")
    with tempfile.TemporaryDirectory() as d:
        log_dir = Path(d, "logs")
        (log_dir / "runs").mkdir(parents=True)
        tdir = Path(d, "transcripts")
        tdir.mkdir()
        home = Path(d, "home")
        home.mkdir()
        env = {**_sandbox_env(home), "FORGE_ADMIN_TOKEN": "tok-unused"}

        def assert_err(res, out_path=None):
            assert res.returncode == 2, f"rc={res.returncode} out={res.stdout!r} err={res.stderr!r}"
            lines = [ln for ln in res.stderr.splitlines() if ln.strip()]
            assert len(lines) == 1, f"expected 1 error line, got: {res.stderr!r}"
            assert res.stdout == "", f"unexpected stdout: {res.stdout!r}"
            if out_path is not None:
                assert not out_path.exists(), f"file should not be written: {out_path}"

        # 1. CLI forms: empty, whitespace, commas only
        for flag in ("", "   ", ",", " , "):
            out_p = Path(d, f"out-cli-{abs(hash(flag))}.json")
            for subcmd in (
                ["stats", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir), "--repos", flag],
                ["export", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir),
                 "--repos", flag, "--out", str(out_p)],
            ):
                res = subprocess.run([sys.executable, dash, *subcmd],
                                     cwd=d, env=env, capture_output=True, text=True, timeout=30)
                assert_err(res, out_p if subcmd[0] == "export" else None)

        # 2. Config forms: empty, commas, wrong types, invalid [observe], parse error
        cfg_cases = [
            ("empty", '[observe]\nrepos = ""\n'),
            ("spaces", '[observe]\nrepos = "   "\n'),
            ("commas", '[observe]\nrepos = " , "\n'),
            ("list-str", '[observe]\nrepos = ["kit"]\n'),
            ("list-int", '[observe]\nrepos = [123]\n'),
            ("list-empty", '[observe]\nrepos = []\n'),
            ("int", '[observe]\nrepos = 123\n'),
            ("bool", '[observe]\nrepos = false\n'),
            ("bad-table", 'observe = "bad"\n'),
            ("bad-toml", '[observe\nrepos = "kit"\n'),
        ]
        for idx, (label, text) in enumerate(cfg_cases):
            wd = Path(d, f"cfg-{idx}-{label}")
            wd.mkdir()
            (wd / ".kit.toml").write_text(text)
            out_p = wd / "out.json"
            for subcmd in (
                ["stats", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir)],
                ["export", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir), "--out", str(out_p)],
            ):
                res = subprocess.run([sys.executable, dash, *subcmd],
                                     cwd=wd, env=env, capture_output=True, text=True, timeout=30)
                assert_err(res, out_p if subcmd[0] == "export" else None)

        # 3. Unreadable .kit.toml
        if os.geteuid() != 0:
            wd_perm = Path(d, "cfg-unreadable")
            wd_perm.mkdir()
            cfg_file = wd_perm / ".kit.toml"
            cfg_file.write_text('[observe]\nrepos = "kit"\n')
            os.chmod(cfg_file, 0)
            try:
                out_p = wd_perm / "out.json"
                for subcmd in (
                    ["stats", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir)],
                    ["export", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir), "--out", str(out_p)],
                ):
                    res = subprocess.run([sys.executable, dash, *subcmd],
                                         cwd=wd_perm, env=env, capture_output=True, text=True, timeout=30)
                    assert_err(res, out_p if subcmd[0] == "export" else None)
            finally:
                os.chmod(cfg_file, 0o600)

        # 4. No TOML reader available
        wd_notoml = Path(d, "cfg-notoml")
        wd_notoml.mkdir()
        (wd_notoml / ".kit.toml").write_text('[observe]\nrepos = "kit"\n')
        out_p = wd_notoml / "out.json"
        shim = (
            "import sys; sys.modules['tomllib'] = None; "
            f"sys.path.insert(0, {str(Path(dash).parent)!r}); "
            "import dashboard; sys.argv = ['dashboard.py'] + sys.argv[1:]; dashboard.main()"
        )
        for subcmd in (
            ["stats", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir)],
            ["export", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir), "--out", str(out_p)],
        ):
            res = subprocess.run([sys.executable, "-c", shim, *subcmd],
                                 cwd=wd_notoml, env=env, capture_output=True, text=True, timeout=30)
            assert_err(res, out_p if subcmd[0] == "export" else None)

        # 5. In-process push recorder confirms nothing is written or pushed on exit 2
        pushed = []
        out_push = Path(d, "never-written.json")
        orig_open, orig_argv, orig_err = urllib.request.urlopen, sys.argv, sys.stderr
        orig_tok = os.environ.get("FORGE_ADMIN_TOKEN")
        urllib.request.urlopen = lambda req, timeout=30: pushed.append(req)
        os.environ["FORGE_ADMIN_TOKEN"] = "tok-unused"
        buf = io.StringIO()
        try:
            sys.stderr = buf
            sys.argv = ["dashboard.py", "export", "--log-dir", str(log_dir),
                        "--transcripts-dir", str(tdir), "--repos", " , ",
                        "--out", str(out_push), "--push", "https://recorder.invalid"]
            try:
                dashboard.main()
                assert False, "expected SystemExit(2)"
            except SystemExit as exc:
                assert exc.code == 2
        finally:
            urllib.request.urlopen, sys.argv, sys.stderr = orig_open, orig_argv, orig_err
            if orig_tok is None:
                os.environ.pop("FORGE_ADMIN_TOKEN", None)
            else:
                os.environ["FORGE_ADMIN_TOKEN"] = orig_tok
        assert pushed == [] and not out_push.exists()
        assert len([ln for ln in buf.getvalue().splitlines() if ln.strip()]) == 1

        # 6. Unset option (no --repos, no repos key in .kit.toml) stays personal mode
        wd_unset = Path(d, "cfg-unset")
        wd_unset.mkdir()
        (wd_unset / ".kit.toml").write_text("[gate]\nproof_of_done = true\n")
        out_ok = wd_unset / "pers.json"
        r_stats = subprocess.run(
            [sys.executable, dash, "stats", "--log-dir", str(log_dir), "--transcripts-dir", str(tdir)],
            cwd=wd_unset, env=env, capture_output=True, text=True, timeout=30)
        assert r_stats.returncode == 0, r_stats.stderr
        r_exp = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--out", str(out_ok)],
            cwd=wd_unset, env=env, capture_output=True, text=True, timeout=30)
        assert r_exp.returncode == 0, r_exp.stderr
        assert json.loads(out_ok.read_text())["scope"] == {"mode": "personal"}


def test_transcript_cap_applies_after_team_filter():
    """Newer transcripts from other repositories do not push team transcripts past the cap."""
    import os
    t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")
    with tempfile.TemporaryDirectory() as d:
        log_dir = Path(d, "logs")
        (log_dir / "runs").mkdir(parents=True)
        tdir = Path(d, "transcripts")
        base_mtime = 1_700_000_000
        # 5 newer transcripts from other, 3 older transcripts from kit
        specs = [
            ("-ws-other", "oth1.jsonl", "/ws/other", base_mtime + 500),
            ("-ws-other", "oth2.jsonl", "/ws/other", base_mtime + 400),
            ("-ws-other", "oth3.jsonl", "/ws/other", base_mtime + 300),
            ("-ws-other", "oth4.jsonl", "/ws/other", base_mtime + 200),
            ("-ws-other", "oth5.jsonl", "/ws/other", base_mtime + 100),
            ("-ws-kit", "kit1.jsonl", "/ws/kit", base_mtime + 60),
            ("-ws-kit", "kit2.jsonl", "/ws/kit", base_mtime + 40),
            ("-ws-kit", "kit3.jsonl", "/ws/kit", base_mtime + 20),
        ]
        for folder, fname, cwd, mt in specs:
            p = tdir / folder
            p.mkdir(parents=True, exist_ok=True)
            fp = p / fname
            fp.write_text(json.dumps(_transcript_row(t, cwd=cwd)) + "\n")
            os.utime(fp, (mt, mt))
        # End-to-end export and stats apply cap after team filter
        home = Path(d, "home")
        home.mkdir()
        env = _sandbox_env(home)
        dash = str(Path(__file__).resolve().parents[1] / "dashboard.py")
        out_p = Path(d, "team.json")
        r_exp = subprocess.run(
            [sys.executable, dash, "export", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--max-transcripts", "2",
             "--repos", "kit", "--out", str(out_p)],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert r_exp.returncode == 0, r_exp.stderr
        payload = json.loads(out_p.read_text())
        assert payload["counts"]["sessions"] == 2
        tools_html = payload["sections"]["tools"]
        assert "kit1" in tools_html and "kit2" in tools_html
        assert "kit3" not in tools_html and "oth1" not in tools_html
        r_stats = subprocess.run(
            [sys.executable, dash, "stats", "--log-dir", str(log_dir),
             "--transcripts-dir", str(tdir), "--max-transcripts", "2", "--repos", "kit"],
            cwd=d, env=env, capture_output=True, text=True, timeout=30)
        assert r_stats.returncode == 0, r_stats.stderr
        assert json.loads(r_stats.stdout)["money"]["sessions"] == 2
        # Direct call keeps the 2 newest kit transcripts, dropping kit3 by cap
        got = dashboard.collect_sessions(tdir, max_files=2, repos=["kit"])
        assert [s["session"] for s in got] == ["kit1", "kit2"]


def test_team_scope_marker_isolation_stats_and_pushed_body():
    """Invented repositories with unique markers in path, branch, tool name, reason,
    debt text, and bench row: neither stats nor the pushed export body contains any
    marker from another repository or from a session that left the team repository."""
    import io
    import os
    import urllib.request

    t = (NOW - dtm.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")
    with tempfile.TemporaryDirectory() as d:
        log_dir = Path(d, "logs")
        runs_dir = log_dir / "runs"
        runs_dir.mkdir(parents=True)
        (runs_dir / "rid-alder.log").write_text("\n".join([
            f"{t} | START | lane=normal classified=normal type=spec-feature repo=alderrepo",
            f"{t} | GATE | build | ran | alderreasonmarker",
            f"{t} | DEBT | significance=high worthiness=high verdict=tap response=defer reason=alderdebtmarker",
        ]) + "\n")
        (runs_dir / "rid-birch.log").write_text("\n".join([
            f"{t} | START | lane=normal classified=normal type=spec-feature repo=birchrepo",
            f"{t} | GATE | build | ran | birchreasonmarker",
            f"{t} | DEBT | significance=high worthiness=high verdict=tap response=defer reason=birchdebtmarker",
        ]) + "\n")

        tdir = Path(d, "transcripts")
        for folder, fname, rows in [
            ("-ws-alderpathmarker-alderrepo", "alder1.jsonl", [
                _transcript_row(t, cwd="/ws/alderpathmarker/alderrepo",
                                tool="mcp__aldertoolmarker__ping", branch="feat/alderbranchmarker"),
                _transcript_row(t, cwd="/ws/alderpathmarker/alderrepo/lib",
                                tool="mcp__aldertoolmarker__ping", branch="feat/alderbranchmarker"),
            ]),
            ("-ws-birchpathmarker-birchrepo", "birch1.jsonl", [
                _transcript_row(t, cwd="/ws/birchpathmarker/birchrepo",
                                tool="mcp__birchtoolmarker__ping", branch="feat/birchbranchmarker"),
            ]),
            ("-ws-alderrepo-esc", "escape1.jsonl", [
                _transcript_row(t, cwd="/ws/alderpathmarker/alderrepo",
                                tool="mcp__escapetoolmarker__run", branch="feat/escapebranchmarker"),
                _transcript_row(t, cwd="/ws/birchpathmarker/birchrepo",
                                tool="mcp__escapetoolmarker__run", branch="feat/escapebranchmarker"),
            ]),
        ]:
            p = tdir / folder
            p.mkdir(parents=True)
            (p / fname).write_text("\n".join(json.dumps(r) for r in rows) + "\n")

        fake_here = Path(d, "bench_here")
        (fake_here / "runs").mkdir(parents=True)
        (fake_here / "runs" / "smoke.jsonl").write_text("\n".join([
            json.dumps({"ts": t, "repo": "alderrepo", "task": "alderbenchtask", "model": "haiku",
                        "executor": "model", "pass": False, "cost_usd": 0.1,
                        "fail_detail": "alderbenchfail"}),
            json.dumps({"ts": t, "repo": "birchrepo", "task": "birchbenchtask", "model": "haiku",
                        "executor": "model", "pass": False, "cost_usd": 0.2,
                        "fail_detail": "birchbenchfail"}),
        ]) + "\n")

        home = Path(d, "home")
        (home / ".claude" / "projects" / "birchhost").mkdir(parents=True)
        (home / ".claude" / "projects" / "birchhost" / "h.jsonl").write_text("{}\n")

        pushed = []

        class _Resp:
            status = 200
            def __enter__(self): return self
            def __exit__(self, *a): return False

        def recorder(req, timeout=30):
            pushed.append((req.full_url, req.get_method(), req.data))
            return _Resp()

        saved_env = {k: os.environ.get(k) for k in (
            "HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME",
            "XDG_DATA_HOME", "KIT_CONFIG_OPERATOR", "FORGE_ADMIN_TOKEN")}
        saved_here, saved_open = dashboard.HERE, urllib.request.urlopen
        saved_argv, saved_out, saved_err = sys.argv, sys.stdout, sys.stderr
        saved_cwd = os.getcwd()
        out_file = Path(d, "pushed.json")
        stats_buf = io.StringIO()
        try:
            for k, v in _sandbox_env(home).items():
                if k in saved_env:
                    os.environ[k] = v
            os.environ["FORGE_ADMIN_TOKEN"] = "recorder-token"
            os.chdir(d)
            dashboard.HERE = fake_here
            urllib.request.urlopen = recorder

            sys.stdout, sys.stderr = stats_buf, io.StringIO()
            sys.argv = ["dashboard.py", "stats", "--log-dir", str(log_dir),
                        "--transcripts-dir", str(tdir), "--repos", "alderrepo"]
            dashboard.main()

            sys.stdout, sys.stderr = io.StringIO(), io.StringIO()
            sys.argv = ["dashboard.py", "export", "--log-dir", str(log_dir),
                        "--transcripts-dir", str(tdir), "--repos", "alderrepo",
                        "--out", str(out_file), "--push", "https://recorder.invalid"]
            dashboard.main()
        finally:
            os.chdir(saved_cwd)
            dashboard.HERE, urllib.request.urlopen = saved_here, saved_open
            sys.argv, sys.stdout, sys.stderr = saved_argv, saved_out, saved_err
            for k, v in saved_env.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v

        stats_bytes = stats_buf.getvalue().encode()
        assert len(pushed) == 1
        url, method, body_bytes = pushed[0]
        assert url == "https://recorder.invalid/admin/observe" and method == "PUT"
        assert body_bytes == out_file.read_bytes()

        forbidden = [
            b"birchrepo", b"birchpathmarker", b"birchbranchmarker",
            b"birchtoolmarker", b"birchreasonmarker", b"birchdebtmarker",
            b"birchbenchtask", b"birchbenchfail",
            b"escapebranchmarker", b"escapetoolmarker",
            b"Agent runtimes on this host",
        ]
        for word in forbidden:
            assert word not in stats_bytes, f"forbidden marker in stats: {word!r}"
            assert word not in body_bytes, f"forbidden marker in pushed body: {word!r}"
        for expected in (b"alderrepo", b"alderdebtmarker"):
            assert expected in stats_bytes, f"missing team marker in stats: {expected!r}"
        for expected in (
            b"alderrepo", b"alderbranchmarker", b"aldertoolmarker",
            b"alderreasonmarker", b"alderdebtmarker", b"alderbenchtask", b"alderbenchfail",
        ):
            assert expected in body_bytes, f"missing team marker in pushed body: {expected!r}"


def test_no_tests_defined_after_main_guard():
    """No test_ function may be defined behind the __main__ guard."""
    import ast
    tree = ast.parse(Path(__file__).read_text())
    main_line = next(
        n.lineno for n in tree.body
        if isinstance(n, ast.If) and isinstance(n.test, ast.Compare)
        and any(isinstance(c, ast.Constant) and c.value == "__main__" for c in n.test.comparators))
    late = [n.name for n in tree.body
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
            and n.name.startswith("test_") and n.lineno > main_line]
    assert not late, f"test functions behind __main__: {late}"


if __name__ == "__main__":
    fns =[v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for fn in fns:
        fn()
        print(f"ok {fn.__name__}")
    print(f"PASSED {len(fns)}/{len(fns)}")
