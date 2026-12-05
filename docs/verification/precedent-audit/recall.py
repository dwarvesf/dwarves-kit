#!/usr/bin/env python3
"""Recall eval for `precedent find --surface inventory` on the live registry.

Usage: python3 recall.py <queries.json> <kit-root> <repo-root> [--show] [--picks FILE]

--picks FILE scores the harvest sweep's judged pick instead (a judge_replay.py output): a
row the judge answered uses its frozen pick, and hit@5 reads the first five code hits the
judge saw; a row it left out runs the slug query below, as the sweep falls back to it.

A query with a "clauses" list is a /kit:wrap step 7b call: the ;-joined words run once with
--clauses and --limit 3 per clause, as commands/wrap.md says, and each labelled clause scores on its own:
  clause hit  a gold label is among the first 3 x clauses distinct homes
  clause none a gold-free clause: counted, never a hit (the joined call cannot say per clause)

Each query runs as the harvest sweep runs it (`find --surface inventory --json <words>`,
default limit). Hits flatten in JSON section order, as hooks/harvest_sweep.py
`_precedent_hits` does, then dedupe by home.
  pick@1  the harvest pick (first code hit, else first hit) is gold
  hit@5   a gold label is among the first 5 distinct homes
  none    a gold-free query returns no hit at all (harvest reports NEW)
  cover   gold labels found in the first 10 distinct homes / gold labels
"""
import json, os, re, subprocess, sys, time

META = {"data_marker", "records", "total_hits", "sections_with_hits", "nothing_matched"}
PROSE = re.compile(r"(^|/|\s)memory([/.]|\s|$)|(^|/|\s)research/|_meta/handoffs/")


def home(hit):
    return hit.split("  , ", 1)[0].split("  -> ", 1)[0].strip()


def is_gold(h, gold):
    return any(re.search(r"(^|[\s/`])" + re.escape(g) + r"($|[\s/`])", h) for g in gold)


def run(kit, root, words, limit=None, clauses=False):
    t = time.perf_counter()
    lim = (["--limit", str(limit)] if limit else []) + (["--clauses"] if clauses else [])
    out = subprocess.run([os.path.join(kit, "bin", "precedent"), "find", "--surface",
                          "inventory", "--json", "--repo-root", root] + lim + [words],
                         capture_output=True, text=True).stdout
    dt = time.perf_counter() - t
    data = json.loads(out)
    homes = []
    for k, v in data.items():
        if k in META or not isinstance(v, dict):
            continue
        for h in v.get("hits") or []:
            hm = home(h)
            if hm not in homes:
                homes.append(hm)
    return homes, dt


def main():
    qfile, kit, root = sys.argv[1:4]
    show = "--show" in sys.argv
    judged = json.load(open(sys.argv[sys.argv.index("--picks") + 1]))["picks"] \
        if "--picks" in sys.argv else {}
    qs = json.load(open(qfile))["queries"]
    if any("clauses" in q for q in qs):
        return joined(qs, kit, root, show)
    pos = [q for q in qs if q["gold"]]
    neg = [q for q in qs if not q["gold"]]
    p1 = h5 = nn = 0
    cov_num = cov_den = 0
    times = []
    logged = {"p1": 0, "n": 0}
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(int(os.environ.get("RECALL_JOBS", "1"))) as ex:
        results = list(ex.map(lambda q: ([], 0.0) if q["words"].replace(" ", "-") in judged
                              else run(kit, root, q["words"]), qs))
    for q, (homes, dt) in zip(qs, results):
        times.append(dt)
        code = next((h for h in homes if not PROSE.search(h.lower())), None)
        pick = code if code is not None else (homes[0] if homes else "")
        j = judged.get(q["words"].replace(" ", "-"))
        if j is not None:
            homes, pick = j["hits"], j["pick"]
            homes = homes if pick or q["gold"] else []
        if q["gold"]:
            ok1 = bool(pick) and is_gold(pick, q["gold"])
            ok5 = any(is_gold(h, q["gold"]) for h in homes[:5])
            found = {g for g in q["gold"] for h in homes[:10] if is_gold(h, [g])}
            p1 += ok1
            if q.get("source") != "harvest-shape":
                logged["n"] += 1
                logged["p1"] += ok1
            h5 += ok5
            cov_num += len(found)
            cov_den += len(q["gold"])
            mark = "%s %s cover %d/%d" % ("P1" if ok1 else "--", "H5" if ok5 else "--",
                                         len(found), len(q["gold"]))
        else:
            ok = not homes
            nn += ok
            mark = "NONE ok" if ok else "NONE miss (%d hits)" % len(homes)
        if show:
            print("%-4s %-22s %s | pick: %s" % (q["id"], mark, q["words"][:60], pick[:70]))
    times.sort()
    print("pick@1 %d/%d (logged %d/%d)  hit@5 %d/%d  gold cover %d/%d  none %d/%d  "
          "median %.2fs  max %.2fs"
          % (p1, len(pos), logged["p1"], logged["n"], h5, len(pos), cov_num, cov_den, nn,
             len(neg), times[len(times) // 2], times[-1]))


def joined(qs, kit, root, show):
    hit = scored = 0
    times = []
    for q in qs:
        k = len(q["words"].split(";"))
        homes, dt = run(kit, root, q["words"], 3 * k, clauses=True)
        times.append(dt)
        top = homes[:3 * k]
        for c in q["clauses"]:
            if not c["gold"]:
                continue
            scored += 1
            ok = any(is_gold(h, c["gold"]) for h in top)
            hit += ok
            if show:
                print("%-4s %-3s %s" % (q["id"], "OK" if ok else "--", c["words"][:70]))
        if show:
            print("%-4s %d homes from %d clauses" % (q["id"], len(homes), k))
    times.sort()
    print("clause hit %d/%d  median %.2fs" % (hit, scored, times[len(times) // 2]))


if __name__ == "__main__":
    main()
