"""Tests the two Stop patches on the bench sandbox: python3 bench/stop_check.py

Rex is stubbed in the sandbox, so the Esc is recorded in its state folder and never sent.
Nothing touches the real board or port 4317."""
import json, sys, time, urllib.request, urllib.error
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox

P = Path(__file__).resolve().parent.parent / "patches"
patches = [str(P / "board-server-stop.patch"), str(P / "fleetlib-interrupt-chat.patch")]
config = {"chief_window": "chief-chat", "events_window": "chief-events",
          "sandbox_rex_windows": [{"label": "chief-chat", "window_id": "w-chat"}, {"label": "chief-events", "window_id": "w-events"}]}
proc, root, url, port = sandbox.start(sandbox.DEFAULT_FLEET, server_patch=patches, config=config)
results = []
def expect(ok, what, detail=""):
    results.append(ok); print(("PASS " if ok else "FAIL ") + what + (f": {detail}" if detail else ""))
def post(path, body=None, token=True):
    token_value = (root / "state" / "board-token").read_text().strip()
    req = urllib.request.Request(url + path, data=json.dumps(body or {}).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "Host": f"127.0.0.1:{port}",
                                          **({"X-Board-Token": token_value} if token else {})})
    try:
        with urllib.request.urlopen(req, timeout=5) as r: return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")
keys = lambda: [json.loads(l)["args"] for l in (root / "state" / "rex-keys.jsonl").read_text().splitlines()] if (root / "state" / "rex-keys.jsonl").exists() else []
try:
    s, b = post("/api/chat/stop", token=False)
    expect(s == 403 and keys() == [], "stop without the write key is refused", f"{s} {b}")
    s, b = post("/api/chat/stop")
    expect(s == 200 and b.get("stopped") is True, "stop sends Esc", f"{s} {b}")
    expect(keys() == [["send-key", "-s", "sandbox", "-w", "w-chat", "escape"]], "one Esc, to the chat pane only", str(keys()))
    s, b = post("/api/chat/stop")
    expect(s == 200 and b.get("repeat") is True and len(keys()) == 1, "a repeat within 3 s is ignored", f"{b} keys={len(keys())}")
    time.sleep(3.2)
    s, b = post("/api/chat/stop")
    expect(s == 200 and b.get("stopped") is True and len(keys()) == 2, "a stop after 3 s sends again", f"{b} keys={len(keys())}")
    expect(all(k[4] == "w-chat" for k in keys()), "the events pane never gets a key", str(keys()))

    cid = "fx-big-brief"
    s, b = post(f"/api/cards/{cid}/reply/cancel", token=False)
    expect(s == 403, "cancel without the write key is refused", str(s))
    s, b = post(f"/api/cards/{cid}/reply/cancel")
    expect(s == 404, "cancel with no note is 404", f"{s} {b}")
    s, b = post(f"/api/cards/{cid}/reply", {"text": "Stop test note"})
    expect(s == 200, "a note is queued", f"{s} {b}")
    s, b = post(f"/api/cards/{cid}/reply/cancel")
    expect(s == 200 and b.get("cancelled") == 1, "an undelivered note is cancelled", f"{s} {b}")
    ev = [json.loads(l) for l in (root / "state" / "events.jsonl").read_text().splitlines()]
    closes = [e for e in ev if e.get("type") == "close" and e.get("disposition") == "no_effect"]
    expect(len(closes) >= 1, "its event is closed as no_effect", str(closes[-1:] ))
    time.sleep(1.1)  # the server keys a note by the second, so a second note in the same second is dropped
    s, b = post(f"/api/cards/{cid}/reply", {"text": "Second note"})
    ev = [json.loads(l) for l in (root / "state" / "events.jsonl").read_text().splitlines()]
    last = [e for e in ev if e.get("type") == "event"][-1]
    with open(root / "state" / "events.jsonl", "a") as f:
        f.write(json.dumps({"type": "delivered", "ids": [last["id"]], "at": "2026-12-07T00:00:00Z"}) + "\n")
    s, b = post(f"/api/cards/{cid}/reply/cancel")
    expect(s == 409 and b.get("delivered") is True, "a delivered note is not cancelled", f"{s} {b}")
    print(f"{sum(results)} of {len(results)} passed")
finally:
    sandbox.stop(proc, root)
sys.exit(0 if results and all(results) else 1)
