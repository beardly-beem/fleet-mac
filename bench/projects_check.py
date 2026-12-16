"""Checks the project summary patch (patches/board-server-projects.patch) in a sandbox.

    python3 -B bench/projects_check.py

1. The join, as a pure function, on fixtures with a name mismatch, a card with no project
   URL, a project missing from the project list and a card that matches nothing.
2. The cache job: a good read writes the cache in one step, a failed read keeps the last good
   copy and records the error.
3. The endpoint on a sandbox copy of the board: it answers from the cache in under 50 ms at
   the 95th percentile, says how old the Linear data is, and no Linear call happens during
   a request (the sandbox's Linear raises, and its call count is read before and after).

Nothing here touches the real fleet folder beyond reading the board's source files.
"""

from __future__ import annotations

import importlib.util
import json
import re
import statistics
import sys
import tempfile
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
PATCHES = [REPO / "patches" / "board-server-touchid.patch", REPO / "patches" / "board-server-projects.patch"]
FIX = REPO / "Fixtures" / "sandbox" / "projects"
NOW = datetime(2026, 12, 7, 19, 0, tzinfo=timezone.utc)
results: list[tuple[bool, str, str]] = []


def expect(ok: bool, name: str, detail: str) -> None:
    results.append((ok, name, detail))
    print(f"{'PASS' if ok else 'FAIL'}  {name}: {detail}")


def load_module(root: Path):
    spec = importlib.util.spec_from_file_location("projects", root / "board" / "projects.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def fixtures():
    registry = json.loads((FIX / "registry.json").read_text())
    cache = json.loads((FIX / "linear-projects.json").read_text())
    tasks = [{k: v for k, v in json.loads(l).items() if k != "type"} for l in (FIX / "tasks.jsonl").read_text().splitlines() if l]
    cards = [
        {"id": "url-card", "title": "Has the URL", "status": "open", "created": "2026-12-07T10:00:00Z",
         "project": {"name": "Sample rollout", "url": "https://linear.app/example/project/sample-rollout-0a1b2c3d4e5f"}},
        {"id": "name-card", "title": "Name only, as Linear names it", "status": "open", "created": "2026-12-07T11:00:00Z",
         "project": {"name": "sample ROLLOUT"}},
        {"id": "listed-name-card", "title": "Name only, as the list names it", "status": "snoozed", "created": "2026-12-07T11:00:00Z",
         "project": {"name": "Data export"}},
        {"id": "unlisted-card", "title": "A project not in the list", "status": "open", "created": "2026-12-07T12:00:00Z",
         "project": {"name": "Side quest", "url": "https://linear.app/example/project/side-quest-9f8e7d6c5b4a"}},
        {"id": "lost-card", "title": "Matches nothing", "status": "open", "created": "2026-12-07T12:00:00Z", "project": {"name": "Nobody's project"}},
        {"id": "bare-card", "title": "No project", "status": "open", "created": "2026-12-07T12:00:00Z"},
        {"id": "closed-card", "title": "Closed", "status": "done", "created": "2026-12-07T12:00:00Z",
         "project": {"name": "Sample rollout", "url": "https://linear.app/example/project/sample-rollout-0a1b2c3d4e5f"}},
    ]
    waiting = [{"person": "Robin", "what": "Sign off", "card": "url-card", "since": "2026-12-05T17:00:00Z"},
               {"person": "IT", "what": "A key", "card": None}]
    return registry, cards, tasks, waiting, cache


LINEAR_LIMIT = 10_000


def query_cost(query: str) -> float:
    """Linear's complexity score for a query, estimated: an object costs 1, a scalar 0.1, and a
    connection (a field with `nodes`) costs `first` (Linear's default is 50) times one node."""
    tokens = re.findall(r"[{}]|\([^)]*\)|\w+", query.split("{", 1)[1])

    def selection(i: int) -> tuple[float, int]:
        """The cost of the selection that starts at tokens[i], and the index after its `}`."""
        cost = 0.0
        while tokens[i] != "}":
            name, args, i = tokens[i], "", i + 1
            if tokens[i].startswith("("):
                args, i = tokens[i], i + 1
            if tokens[i] != "{":
                cost += 0.1
                continue
            if tokens[i + 1] == "nodes" and tokens[i + 2] == "{":
                node, i = selection(i + 3)
                i += 1  # the connection's own "}"
                first = re.search(r"first:\s*(\d+)", args)
                cost += (int(first.group(1)) if first else 50) * (1 + node)
            else:
                inner, i = selection(i + 1)
                cost += 1 + inner
        return cost, i + 1

    return selection(0)[0]


def check_query_cost(mod) -> None:
    now, old = query_cost(mod.QUERY), query_cost(mod.QUERY.replace("first: 25", "first: 50"))
    expect(now < LINEAR_LIMIT < old, "the Linear query stays under the complexity limit",
           f"estimated {now:.0f} of {LINEAR_LIMIT}; the same query with first 50, which Linear refused at 14,975, estimates {old:.0f}")


def check_join(mod) -> None:
    registry, cards, tasks, waiting, cache = fixtures()
    out = mod.summarize(registry, cards, tasks, waiting, cache, NOW)
    by = {p["key"]: p for p in out["projects"]}
    rollout, export, side = by.get("0a1b2c3d4e5f"), by.get("1b2c3d4e5f60"), by.get("9f8e7d6c5b4a")
    ids = lambda rows: sorted(r["id"] for r in rows)
    expect(rollout is not None and rollout["name"] == "Rollout (sample)" and ids(rollout["cards"]) == ["name-card", "url-card"],
           "a name mismatch joins on the URL id",
           f"the list's \"Rollout (sample)\", Linear's \"Sample rollout\" and a task's \"Sample Rollout Program\" are one project with {ids(rollout['cards']) if rollout else '-'}")
    expect(ids(export["cards"]) == ["listed-name-card"] and ids(rollout["cards"]).count("name-card") == 1,
           "a card with no project URL falls back to the name", "\"sample ROLLOUT\" matched Linear's name, \"Data export\" matched the list's name")
    expect(side is not None and not side["in_registry"] and ids(side["cards"]) == ["unlisted-card"] and ids(side["tasks"]) == ["tk_fx0002"],
           "a project missing from the list still shows", "Side quest comes from a card URL and a task, tagged in_registry false")
    expect(ids(out["other"]["cards"]) == ["bare-card", "lost-card"] and ids(out["other"]["tasks"]) == ["tk_fx0003"]
           and [w["what"] for w in out["other"]["waiting"]] == ["A key"], "anything unmatched goes under Other",
           f"cards {ids(out['other']['cards'])}, task tk_fx0003 and the waiting item with no card")
    lin = rollout["linear"] or {}
    expect(lin.get("status") == "In Progress" and lin.get("health") == "atRisk" and lin.get("milestone", {}).get("name") == "General release"
           and [i["id"] for i in lin.get("in_progress", [])] == ["EX-101"] and ids(rollout["tasks"]) == ["tk_fx0001"]
           and [w["what"] for w in rollout["waiting"]] == ["Sign off"] and rollout["last_change"] == "2026-12-07T17:30:00Z",
           "each project carries status, milestone, work and waiting",
           "status, health, the first unfinished milestone at 40%, EX-101 in progress, one running task (the done one left out), Robin's sign off, last change from Linear")
    expect(out["linear"]["age_seconds"] == 3600 and out["linear"]["error"] is None, "the summary says how old the Linear data is",
           "fetched 18:00, now 19:00, age 3600 s")


def check_cache(mod) -> None:
    registry, *_ = fixtures()
    folder = Path(tempfile.mkdtemp(prefix="projects-cache-"))
    path = folder / "linear-projects.json"
    good = json.loads((FIX / "linear-projects.json").read_text())
    asked = []
    cache = mod.refresh_cache(registry, path, lambda q, v: asked.append(v) or {"projects": {"nodes": good["projects"]}}, NOW)
    first = json.loads(path.read_text())
    expect(asked == [{"ids": ["0a1b2c3d4e5f", "1b2c3d4e5f60"]}] and first["fetched_at"] == "2026-12-07T19:00:00Z" and len(first["projects"]) == 2
           and not list(folder.glob(".*tmp")), "a good read writes the cache in one step",
           "one Linear read for the list's two projects, written through a temp file and a rename")

    def fail(q, v):
        raise RuntimeError("linear: rate limited")
    later = datetime(2026, 12, 7, 19, 15, tzinfo=timezone.utc)
    cache = mod.refresh_cache(registry, path, fail, later)
    kept = json.loads(path.read_text())
    out = mod.summarize(registry, [], [], [], kept, later)
    expect(kept["projects"] == first["projects"] and kept["fetched_at"] == first["fetched_at"] and kept["error"] == "linear: rate limited"
           and out["linear"]["age_seconds"] == 900 and out["linear"]["error"] == "linear: rate limited",
           "a failed Linear read keeps the last good copy", "the 19:00 data stays, the error and its time are recorded, and the age reads 15 minutes")


def get(url: str):
    t = time.perf_counter()
    with urllib.request.urlopen(url, timeout=5) as r:
        body = json.loads(r.read())
    return body, (time.perf_counter() - t) * 1000


def check_endpoint() -> None:
    proc, root, url, _ = sandbox.start(sandbox.DEFAULT_FLEET, server_patch=[str(p) for p in PATCHES])
    try:
        mod = load_module(root)
        # The sandbox's Linear raises, so the cache job at start records a failed read.
        deadline = time.time() + 5
        while time.time() < deadline and not json.loads((root / "state" / "linear-projects.json").read_text()).get("error"):
            time.sleep(0.05)
        cache = json.loads((root / "state" / "linear-projects.json").read_text())
        body, _ = get(url + "/api/projects")
        expect(cache.get("error") == "sandbox: linear is disabled" and len(cache["projects"]) == 2 and body["linear"]["error"] == cache["error"]
               and body["linear"]["fetched_at"] == "2026-12-07T18:00:00Z", "the board's cache job keeps the last good copy",
               "the sandbox refuses Linear, the board logged it, and the served data is still the fixture's 18:00 copy")
        names = [p["name"] for p in body["projects"]]
        rollout = next(p for p in body["projects"] if p["key"] == "0a1b2c3d4e5f")
        expect(sorted(c["id"] for c in rollout["cards"]) == ["fx-big-brief", "fx-choice-task", "fx-github-multi", "fx-slack-thread"],
               "the endpoint joins the board's own cards", f"projects {names}; the rollout holds the three URL cards and fx-choice-task by name")

        calls = root / "state" / "linear-calls.log"
        calls_before = calls.read_text().count("\n")
        times = [get(url + "/api/projects")[1] for _ in range(50)]
        calls_after = calls.read_text().count("\n")
        p95 = sorted(times)[int(len(times) * 0.95) - 1]
        expect(p95 < 50, "the endpoint answers in under 50 ms", f"50 requests: median {statistics.median(times):.1f} ms, p95 {p95:.1f} ms")
        expect(calls_before == 1 and calls_after == calls_before, "no Linear call happens during a request",
               f"the sandbox's Linear counted {calls_before} call (the cache job at start) and none across 50 requests")
    finally:
        sandbox.stop(proc, root)


def main() -> None:
    fleet = sandbox.DEFAULT_FLEET
    # The pure parts run on the patch's own projects.py, taken from a scratch copy of the fleet.
    scratch = Path(tempfile.mkdtemp(prefix="projects-src-"))
    (scratch / "board").mkdir()
    (scratch / "board" / "server.py").write_text((fleet / "board" / "server.py").read_text())
    if (fleet / "board" / "projects.py").exists():
        (scratch / "board" / "projects.py").write_text((fleet / "board" / "projects.py").read_text())
    for p in PATCHES:
        sandbox.apply_patch(scratch, p)
    mod = load_module(scratch)
    check_query_cost(mod)
    check_join(mod)
    check_cache(mod)
    check_endpoint()
    passed = sum(ok for ok, _, _ in results)
    print(f"{passed} of {len(results)} passed")
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
