#!/usr/bin/env python3
"""Replay the harvest sweep's pick (hooks/harvest_sweep.py pick_homes) on a labelled set.

Usage: python3 judge_replay.py <kit-root> <queries.json> <evidence.json> [batch] > picks.json

Each harvest row of the set becomes a sweep candidate (its slug, and its newest stored
evidence line from evidence.json {"evidence": {slug: line}}), and pick_homes runs on them
in batches of `batch` (default 9, about the sweep's mean candidates per run), exactly as
annotate_candidates calls it, including the real extractor call. The output freezes, per
slug, the judged pick ("" when the judge said none) and the code hits the judge saw, so
`recall.py --picks` scores it without another model call. A slug left out fell back to the
slug query (no code hit, or the judge call failed).
"""
import importlib.util
import json
import os
import sys

kit, qfile, evfile = sys.argv[1:4]
batch = int(sys.argv[4]) if len(sys.argv) > 4 else 9
spec = importlib.util.spec_from_file_location("hs", os.path.join(kit, "hooks", "harvest_sweep.py"))
hs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hs)
os.environ.setdefault("HARVEST_SWEEP_PRECEDENT", os.path.join(kit, "bin", "precedent"))

shown = {}
real_code_hits = hs._code_hits


def recording_code_hits(hits):
    out = real_code_hits(hits)
    shown[recording_code_hits.slug] = [hs._home_of(h) for h in out]
    return out


hs._code_hits = recording_code_hits
real_query = hs.retrieval_query


def recording_query(pattern):
    recording_code_hits.slug = pattern
    return real_query(pattern)


hs.retrieval_query = recording_query
ev = json.load(open(evfile))["evidence"]
cands = [{"pattern": q["words"].replace(" ", "-"), "evidence": ev.get(q["words"].replace(" ", "-"), "")}
         for q in json.load(open(qfile))["queries"]
         if q.get("source", "").startswith("harvest") and "clauses" not in q]
picks = {}
for i in range(0, len(cands), batch):
    for slug, hit in hs.pick_homes(cands[i:i + batch]).items():
        picks[slug] = {"pick": hs._home_of(hit) if hit else "", "hits": shown.get(slug, [])}
json.dump({"about": "pick_homes replay, batch %d, %d of %d judged" % (batch, len(picks), len(cands)),
           "picks": picks}, sys.stdout, indent=1, sort_keys=True)
