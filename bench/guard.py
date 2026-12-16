"""Run the sandbox copy of the board server under an audit hook that enforces the sandbox.

    guard.py <sandbox root> <fleet folder> <server script>

Blocks, by raising PermissionError, and logs:
- any file access inside the real fleet folder
- any write, rename, delete or new folder outside the sandbox root
- starting any program except openssl, which the server uses to check approval signatures
- any network connection that is not to this Mac

On exit it adds to state/guard.json in the sandbox: how many events it checked and what it
blocked. sandbox.py prints that summary when it stops the server.
"""

import atexit
import json
import os
import runpy
import signal
import sys

root, fleet, server = sys.argv[1], sys.argv[2], sys.argv[3]
ROOTS = {os.path.abspath(root), os.path.realpath(root)}
FLEETS = {os.path.abspath(fleet), os.path.realpath(fleet)}
WRITE_FLAGS = os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_APPEND | os.O_TRUNC
LOOPBACK = {"127.0.0.1", "::1", "localhost"}
ALLOWED_PROGRAMS = {"/usr/bin/openssl"}
counts = {"checked": 0}
blocked = []
allowed = []


def under(path, bases) -> bool:
    p = os.path.abspath(os.fsdecode(path))
    return any(p == b or p.startswith(b + os.sep) for b in bases)


def block(event: str, detail) -> None:
    blocked.append(f"{event}: {detail}")
    raise PermissionError(f"sandbox guard blocked {event}: {detail}")


def hook(event, args):
    if event == "open":
        path, mode, flags = args
        if path is None or isinstance(path, int):
            return
        counts["checked"] += 1
        writing = bool(mode and any(c in mode for c in "wax+")) or bool((flags or 0) & WRITE_FLAGS)
        if under(path, FLEETS):
            block(event, path)
        if writing and not under(path, ROOTS) and not os.fsdecode(path).startswith("/dev/"):
            block(event, path)
    elif event in ("os.rename", "os.replace", "os.remove", "os.rmdir", "os.mkdir", "os.unlink", "shutil.rmtree"):
        counts["checked"] += 1
        targets = args[:2] if event in ("os.rename", "os.replace") else args[:1]
        for target in targets:
            if isinstance(target, (str, bytes, os.PathLike)) and not under(target, ROOTS):
                block(event, target)
    elif event in ("subprocess.Popen", "os.system", "os.exec", "os.posix_spawn", "os.spawn", "os.fork", "os.forkpty"):
        counts["checked"] += 1
        if event == "subprocess.Popen" and (args[0] or args[1][0]) in ALLOWED_PROGRAMS:
            allowed.append(f"{event}: {args[1][:3]}")
            return
        block(event, args[:2])
    elif event == "socket.connect":
        counts["checked"] += 1
        address = args[1]
        if isinstance(address, tuple) and address[0] not in LOOPBACK:
            block(event, address)


def summary() -> None:
    """Adds this run to the summary, so a restarted server keeps what earlier runs saw."""
    path = os.path.join(root, "state", "guard.json")
    try:
        with open(path) as f:
            before = json.load(f)
    except (OSError, ValueError):
        before = {"checked": 0, "blocked": []}
    with open(path, "w") as f:
        json.dump({"checked": before["checked"] + counts["checked"], "blocked": before["blocked"] + blocked,
                   "allowed": before.get("allowed", []) + allowed}, f)


sys.addaudithook(hook)
atexit.register(summary)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
runpy.run_path(server, run_name="__main__")
