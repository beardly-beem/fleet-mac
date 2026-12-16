#!/usr/bin/env python3
"""Safari spot check: run the engine-bound metrics in real Safari and compare with the baseline.

Starts a sandbox board (see sandbox.py), opens it in a Safari tab without bringing Safari
forward, with the benchmark hash, and waits for the page to post its numbers to a local receiver. Compares the
medians of opening a card and the send round trip with bench/results/web-baseline.json and
saves bench/results/safari-spot-check.json. If Safari was not running before, it is quit again.
The numbers only count when the tab is visible, so run it while a Safari window is on screen.
A tab in a hidden window is throttled, and the check refuses those numbers.

Cold load is recorded but not compared: Safari keeps its web process and font cache warm
between pages, while the runner starts every cold load from a new, empty web view.
"""

import json
import os
import signal
import statistics
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402

RESULTS = sandbox.REPO / "bench" / "results"
RUNS = 15
TOLERANCE = 0.20
received = threading.Event()
payload = {}


class Receiver(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        payload.update(json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0")))))
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        received.set()


def safari_pids() -> set:
    run = subprocess.run(["pgrep", "-x", "Safari"], capture_output=True, text=True)
    return {int(p) for p in run.stdout.split()}


def main() -> None:
    baseline = json.loads((RESULTS / "web-baseline.json").read_text())["summary"]
    receiver = ThreadingHTTPServer(("127.0.0.1", 0), Receiver)
    threading.Thread(target=receiver.serve_forever, daemon=True).start()
    already_running = bool(safari_pids())
    proc, root, url, _ = sandbox.start(sandbox.DEFAULT_FLEET, str(sandbox.REPO / "bench" / "measure.js"))
    try:
        page = f"{url}/#bench-safari={receiver.server_address[1]}&runs={RUNS}"
        subprocess.run(["open", "-g", "-a", "Safari", page], check=True)
        if not received.wait(timeout=300):
            raise SystemExit("Safari sent no results within 5 minutes")
    finally:
        sandbox.stop(proc, root)
        receiver.shutdown()
        if not already_running:
            for pid in safari_pids():
                os.kill(pid, signal.SIGTERM)

    if payload.get("visibility") != "visible":
        raise SystemExit(f"the Safari tab was {payload.get('visibility')}, so its numbers are throttled. "
                         "Run again with a Safari window on screen.")
    rows = []
    for metric in ("open_card", "send_round_trip"):
        samples = payload[f"{metric}_ms"]
        safari = statistics.median(samples)
        runner = baseline[metric]["median"]
        diff = (safari - runner) / runner
        rows.append({"metric": metric, "safari_runs": len(samples), "safari_median_ms": round(safari, 1),
                     "runner_median_ms": runner, "difference": round(diff, 3), "within_20_percent": abs(diff) <= TOLERANCE})
    report = {"user_agent": payload.get("user_agent"), "visibility": payload.get("visibility"), "metrics": rows,
              "samples_ms": {k: v for k, v in payload.items() if k.endswith("_ms")}}
    (RESULTS / "safari-spot-check.json").write_text(json.dumps(report, indent=2) + "\n")
    print("Metric            Safari ms   Runner ms   Diff")
    for r in rows:
        mark = "ok" if r["within_20_percent"] else "OVER 20%"
        print(f"{r['metric']:<17} {r['safari_median_ms']:>9.1f} {r['runner_median_ms']:>11.1f} {r['difference']:>+7.0%}  {mark}")
    print(f"cold load in Safari (warm process, not compared): {payload['cold_load_ms'][0]:.1f} ms")


if __name__ == "__main__":
    main()
