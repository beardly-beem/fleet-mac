#!/usr/bin/env python3
"""Run a throwaway copy of the board server against fixture cards.

The copy lives in a new temp folder and listens on a spare port. It never reads or writes
the real fleet folder after the initial copy of three source files, and nothing in it can
reach Slack, email, GitHub, Rex or Linear:

- the connector module is replaced by a fake that answers every call after a fixed delay
  and records the call in the sandbox's own state folder
- the shared library gets overrides that turn waking the chief, Rex, 1Password and Linear
  into no-ops or errors
- PATH starts with stub `gh`, `claude` and `rex` commands that refuse to run
- HOME points into the sandbox
- the server runs under guard.py, an audit hook that blocks any access to the real fleet
  folder, any write outside the sandbox, any new process and any non-local connection

Commands:
  sandbox.py serve [--bench-js FILE]   print one JSON line (url, root, port, cards), then
                                       serve until stdin closes or SIGTERM, then clean up.
                                       A "restart" line on stdin restarts the server,
                                       "down" stops it and "up" starts it again.
  sandbox.py record OUTDIR              save GET /api/cards and /api/chat as fixtures

Options before the command:
  --server-patch FILE   apply this patch to the copied fleet unless it is already in it (repeatable)
  --config JSON         keys to add to the sandbox config.json, for example an approval key
"""

import argparse
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
FIXTURES = REPO / "Fixtures"
DEFAULT_FLEET = Path(os.environ.get("FLEET_ROOT", str(Path.home() / "fleet")))
LIVE_PORT = 4317
SEND_DELAY = 0.05

FAKE_CONNECTOR = '''"""Sandbox connector: answers every call after a fixed delay. Nothing leaves this Mac."""
import json
import time
from pathlib import Path

DELAY = {delay}
LOG = Path(__file__).resolve().parent.parent / "state" / "fake-connector.jsonl"


def call_once(name, args):
    time.sleep(DELAY)
    with LOG.open("a") as f:
        f.write(json.dumps({{"at": time.time(), "tool": name, "args": args}}) + "\\n")
    if name.endswith("create_or_update_draft"):
        result = {{"draft_id": "sandbox-draft"}}
    else:
        result = {{"ok": True, "url": "https://sandbox.invalid/sent/%d" % int(time.time() * 1000)}}
    return {{"results": [json.dumps(result)], "cost": 0, "err": "", "sent_args": args}}


def run_calls(*args, **kwargs):
    raise RuntimeError("sandbox: run_calls is disabled")
'''

LIB_OVERRIDES = '''

# ---- sandbox overrides: nothing reaches Rex, the chief, 1Password or Linear ----
def rex(*args, check=True):
    # A key for a chief pane (the Stop button's Esc) is recorded here, never sent.
    if args[:1] == ("send-key",):
        with open(STATE / "rex-keys.jsonl", "a") as f:  # checks read these
            f.write(json.dumps({"at": now(), "args": list(args)}) + "\\n")
        return ""
    raise RuntimeError("sandbox: rex is disabled")


def rex_json(*args):
    # Chief windows a check asked for in the sandbox config, so a key has a pane to go to.
    windows = load_config().get("sandbox_rex_windows")
    if args[:2] == ("window", "ls") and windows is not None:
        return {"windows": windows}
    raise RuntimeError("sandbox: rex is disabled")


def wake_chief(text, role="events"):
    return False


def op_secret(ref):
    return None


def linear_key():
    return None


def linear_graphql(query, variables=None):
    with open(STATE / "linear-calls.log", "a") as f:  # checks count these
        f.write(now() + "\\n")
    raise RuntimeError("sandbox: linear is disabled")
'''

# Stands in for the network in the phone check: a connection from this Mac to the remote
# listener looks like it comes from the phone's address. Only connections from the Mac's own
# bind address are renamed, so any real peer is still refused by the allow list.
PHONE_NET = '''"""Sandbox only: this Mac plays the phone on the remote listener."""
import runpy
import socketserver
from pathlib import Path

PHONE, MAC = {phone!r}, {mac!r}
_get_request = socketserver.TCPServer.get_request


def get_request(self):
    sock, addr = _get_request(self)
    if getattr(self, "remote_only", None) is not None and addr[0] == MAC:
        addr = (PHONE,) + tuple(addr[1:])
    return sock, addr


socketserver.TCPServer.get_request = get_request
runpy.run_path(str(Path(__file__).with_name("server.py")), run_name="__main__")
'''

STUB = '#!/bin/sh\necho "sandbox: $(basename "$0") is disabled" >&2\nexit 1\n'


def spare_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    if port == LIVE_PORT:
        raise SystemExit("refusing the live board port")
    return port


def build(root: Path, fleet: Path, port: int, bench_js, server_patch=None, config=None, phone=None) -> None:
    """Lay out a fleet-shaped folder in root with the board's code and the fixtures."""
    for sub in ("board", "lib", "watcher", "out/cards", "out/board", "out/chloe", "state", "fakebin"):
        (root / sub).mkdir(parents=True, exist_ok=True)

    shutil.copy(fleet / "board" / "server.py", root / "board" / "server.py")
    # The projects patch adds this module. Once it is applied, the server imports it.
    if (fleet / "board" / "projects.py").exists():
        shutil.copy(fleet / "board" / "projects.py", root / "board" / "projects.py")
    # The library is copied before the patches, so a patch to it applies to the copy too. The
    # sandbox overrides go on after them.
    shutil.copy(fleet / "lib" / "fleetlib.py", root / "lib" / "fleetlib.py")
    for patch in server_patch or []:
        apply_patch(root, Path(patch))
    if phone:
        (root / "board" / "phone_net.py").write_text(PHONE_NET.format(phone=phone["phone"], mac=phone["mac"]))
    page = (fleet / "board" / "index.html").read_text()
    if bench_js:
        page = page.replace("</body>", "<script>\n" + Path(bench_js).read_text() + "\n</script>\n</body>")
    (root / "board" / "index.html").write_text(page)
    lib = (root / "lib" / "fleetlib.py").read_text()
    (root / "lib" / "fleetlib.py").write_text(lib + LIB_OVERRIDES)
    shutil.copy(fleet / "lib" / "tasks.py", root / "lib" / "tasks.py")
    (root / "watcher" / "connector.py").write_text(FAKE_CONNECTOR.format(delay=SEND_DELAY))
    shutil.copy(REPO / "Resources" / "chloe-512.png", root / "out" / "chloe" / "chloe-512.png")

    (root / "config.json").write_text(json.dumps({
        "board_port": port, "rex_session": "sandbox", "claude_bin": str(root / "fakebin" / "claude"),
        "connector": {"model": "none", "max_budget_usd": 0}, **(config or {}),
    }))
    for card in (FIXTURES / "cards").iterdir():
        shutil.copy(card, root / "out" / "cards" / card.name)
    sb = FIXTURES / "sandbox"
    for name in ("attack.json", "claude-usage.json", "chat.jsonl"):
        shutil.copy(sb / name, root / "out" / "board" / name)
    shutil.copy(sb / "board-state.json", root / "state" / "board.json")
    shutil.copy(sb / "events.jsonl", root / "state" / "events.jsonl")
    # The project summary's sources: the project list, the task log and a Linear cache.
    (root / "out" / "projects").mkdir(parents=True, exist_ok=True)
    shutil.copy(sb / "projects" / "registry.json", root / "out" / "projects" / "registry.json")
    shutil.copy(sb / "projects" / "tasks.jsonl", root / "state" / "tasks.jsonl")
    shutil.copy(sb / "projects" / "linear-projects.json", root / "state" / "linear-projects.json")
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    (root / "state" / "watcher.json").write_text(json.dumps({"last_run": now}))
    for tool in ("gh", "claude", "rex"):
        stub = root / "fakebin" / tool
        stub.write_text(STUB)
        stub.chmod(0o755)


def apply_patch(root: Path, patch: Path) -> None:
    """Patch the sandbox copy of the fleet, with paths as in the fleet folder. A patch the copy
    already has (one the user applied) is left out rather than applied twice. That check allows more
    fuzz, because a later patch can change the lines around an earlier one's hunks."""
    def run(*extra):
        return subprocess.run(["/usr/bin/patch", "-p1", "--quiet", "-d", str(root), *extra, "-i", str(patch)],
                              capture_output=True, text=True)
    if run("--dry-run", "--reverse", "--force", "--fuzz", "3").returncode == 0:
        return
    r = run("--forward")
    if r.returncode != 0:
        raise SystemExit(f"{patch.name} does not apply to the board server: {(r.stdout + r.stderr).strip()}")


def check_isolated(root: Path, fleet: Path, port: int) -> None:
    tmp = Path(tempfile.gettempdir()).resolve()
    if tmp not in root.resolve().parents:
        raise SystemExit(f"sandbox root {root} is not under {tmp}")
    if fleet.resolve() in root.resolve().parents or root.resolve() == fleet.resolve():
        raise SystemExit("sandbox root is inside the fleet folder")
    if port == LIVE_PORT:
        raise SystemExit("refusing the live board port")


def get_json(url: str):
    with urllib.request.urlopen(url, timeout=5) as r:
        return json.loads(r.read())


def start(fleet: Path, bench_js=None, server_patch=None, config=None, phone=None):
    """phone: {"phone": ip, "mac": ip} makes connections from the Mac's ip to the remote listener come from ip."""
    port = spare_port()
    root = Path(tempfile.mkdtemp(prefix="board-sandbox-"))
    check_isolated(root, fleet, port)
    build(root, fleet, port, bench_js, server_patch, config, phone)
    proc, ids = launch(fleet, root, port)
    expected = {p.stem for p in (FIXTURES / "cards").iterdir()}
    if ids != expected:
        proc.kill()
        raise SystemExit(f"sandbox serves unexpected cards: {sorted(ids ^ expected)}")
    return proc, root, f"http://127.0.0.1:{port}", port


def launch(fleet: Path, root: Path, port: int):
    """Start the server under the guard and wait until it serves cards. Returns the process and card ids."""
    env = {"PATH": f"{root / 'fakebin'}:/usr/bin:/bin", "HOME": str(root), "LANG": "en_US.UTF-8"}
    guard = Path(__file__).resolve().parent / "guard.py"
    entry = root / "board" / "phone_net.py"
    entry = entry if entry.exists() else root / "board" / "server.py"
    proc = subprocess.Popen([sys.executable, "-B", str(guard), str(root), str(fleet), str(entry)],
                            env=env, cwd=str(root),
                            stdout=open(root / "state" / "server.log", "a"), stderr=subprocess.STDOUT)
    url = f"http://127.0.0.1:{port}"
    for _ in range(100):
        try:
            return proc, {c["id"] for c in get_json(url + "/api/cards")["cards"]}
        except OSError:
            time.sleep(0.05)
    proc.kill()
    raise SystemExit("sandbox server did not start:\n" + (root / "state" / "server.log").read_text())


def restart(proc, fleet: Path, root: Path, port: int):
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
    return launch(fleet, root, port)[0]


def stop(proc, root: Path) -> None:
    """Stop the server, report what the guard saw, and delete the sandbox folder."""
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()
    try:
        guard = json.loads((root / "state" / "guard.json").read_text())
    except (OSError, ValueError):
        guard = {"checked": None, "blocked": ["guard summary missing"]}
    sent = root / "state" / "fake-connector.jsonl"
    fake_sends = len(sent.read_text().splitlines()) if sent.exists() else 0
    print(f"sandbox guard: {guard['checked']} file, process and network events checked, "
          f"{len(guard['blocked'])} blocked, {len(guard.get('allowed', []))} openssl checks allowed, "
          f"{fake_sends} sends answered by the fake connector", file=sys.stderr)
    for line in guard["blocked"]:
        print(f"  blocked {line}", file=sys.stderr)
    shutil.rmtree(root, ignore_errors=True)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fleet", type=Path, default=DEFAULT_FLEET, help="where board/server.py is copied from")
    ap.add_argument("--server-patch", action="append", help="patch for the copied fleet, repeatable")
    ap.add_argument("--config", type=json.loads, default=None, help="JSON object of keys to add to the sandbox config")
    sub = ap.add_subparsers(dest="cmd", required=True)
    serve = sub.add_parser("serve")
    serve.add_argument("--bench-js", help="script to inline into the sandbox copy of the page")
    record = sub.add_parser("record")
    record.add_argument("outdir", type=Path)
    args = ap.parse_args()

    proc, root, url, port = start(args.fleet, getattr(args, "bench_js", None), args.server_patch, args.config)
    try:
        if args.cmd == "record":
            args.outdir.mkdir(parents=True, exist_ok=True)
            for name, path in (("cards.json", "/api/cards"), ("chat.json", "/api/chat")):
                (args.outdir / name).write_text(json.dumps(get_json(url + path), indent=2, sort_keys=True) + "\n")
            return
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        print(json.dumps({"url": url, "port": port, "root": str(root), "cards": str(root / "out" / "cards")}), flush=True)
        # Serve until the caller closes stdin or exits. A "restart" line restarts the server on
        # the same port and folder, so it comes back with a new token, like a real restart.
        # "down" stops the server and "up" starts it again, to test an unreachable board.
        for line in sys.stdin:
            cmd = line.strip()
            if cmd == "restart":
                proc = restart(proc, args.fleet, root, port)
                print("restarted", flush=True)
            elif cmd == "down":
                proc.terminate()
                proc.wait(timeout=5)
                print("down", flush=True)
            elif cmd == "up":
                proc = launch(args.fleet, root, port)[0]
                print("up", flush=True)
    finally:
        stop(proc, root)


if __name__ == "__main__":
    main()
