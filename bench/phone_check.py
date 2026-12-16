#!/usr/bin/env python3
"""Check that the phone keeps working with the signed approvals patch, on a sandbox copy of the
board server, never the live board.

    python3 -B bench/phone_check.py

The sandbox server's remote listener binds this Mac's network address, with only a stand-in
phone address (192.0.2.10, reserved for examples) on its allow list. A sandbox-only shim makes
connections from this Mac to that listener look like they come from the phone, so this script
plays the phone. It reads the token from the page as the phone does, and sends, chooses, chats
and replies with only that token, in verify mode and in enforce mode. In enforce mode it also
checks that an unsigned send from this Mac on the loopback listener is refused.
"""

import json
import os
import socket
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402
from approval_http import Report, card, page_token, request  # noqa: E402

PATCH = sandbox.REPO / "patches" / "board-server-touchid.patch"
PHONE = "192.0.2.10"


def mac_address() -> str:
    """This Mac's address on its main network. A UDP connect picks the route and sends nothing."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))
        return s.getsockname()[0]


def set_config(root: Path, **keys) -> None:
    path = root / "config.json"
    path.write_text(json.dumps({**json.loads(path.read_text()), **keys}))


def wait_for_remote(root: Path) -> str:
    for _ in range(100):
        line = next((l for l in (root / "state" / "server.log").read_text().splitlines() if "remote listener" in l), "")
        if line:
            return line
        time.sleep(0.05)
    return "no remote listener line in the server log"


def phone_round(report: Report, mode: str, phone: str, host: str, local: str, cards: dict) -> None:
    """Send, choose, chat and reply as the phone, with only the token from the page."""
    token = page_token(phone, host)
    report.expect(len(token) > 20, f"{mode}: the phone reads the token from the page", "page served over the remote listener")

    status, body = request(phone, f"/api/cards/{cards['send']}/send", {}, token, host=host)
    report.expect(status == 200 and body.get("ok") and card(local, cards["send"])["status"] == "sent",
                  f"{mode}: phone send", f"{status} {body}")

    status, body = request(phone, f"/api/cards/{cards['ignored']}/send", {}, token,
                           {"X-Board-Signature": "bm90IGEgc2lnbmF0dXJl", "X-Board-Timestamp": "1", "X-Board-Nonce": "x"}, host=host)
    report.expect(status == 200 and body.get("ok"), f"{mode}: the phone listener ignores signature headers",
                  f"{status} {body} (a bad, old signature still sends, as before the patch)")

    request(phone, "/api/cards/fx-watcher/reopen", {}, token, host=host)
    status, body = request(phone, "/api/cards/fx-watcher/choose", {"choice": "Retry"}, token, host=host)
    report.expect(status == 200 and card(local, "fx-watcher")["choice"] == "Retry", f"{mode}: phone choose", f"{status} {body}")

    status, body = request(phone, "/api/cards/fx-choice-task/choose", {"choice": "Approve plan"}, token, host=host)
    # The sandbox cannot run tasks, so the server answers with that error, past any approval check.
    report.expect("refused" not in body and status != 403, f"{mode}: phone outward choice needs no signature",
                  f"{status} {str(body.get('error', body))[:70]} (the sandbox cannot run the task)")

    status, body = request(phone, "/api/chat", {"text": f"phone chat in {mode} mode"}, token, host=host)
    report.expect(status == 200 and body.get("ok"), f"{mode}: phone chat", f"{status}")

    status, body = request(phone, "/api/cards/fx-big-brief/reply", {"text": f"phone reply in {mode} mode"}, token, host=host)
    report.expect(status == 200 and body.get("ok"), f"{mode}: phone reply", f"{status} {body}")

    status, body = request(phone, "/api/chat", {"text": "no token"}, None, host=host)
    report.expect(status == 403, f"{mode}: the phone still needs the token", f"{status} {body}")


def run(report: Report) -> None:
    mac = mac_address()
    proc, root, local, port = sandbox.start(
        sandbox.DEFAULT_FLEET, server_patch=[PATCH], phone={"phone": PHONE, "mac": mac},
        config={"board_remote_bind": mac, "board_remote_clients": [PHONE]})
    try:
        host = f"{mac}:{port}"
        set_config(root, board_extra_hosts=[host])
        proc = sandbox.restart(proc, sandbox.DEFAULT_FLEET, root, port)
        line = wait_for_remote(root)
        report.expect("remote listener on" in line, "the phone listener starts", line.split("board: ", 1)[-1])
        phone = f"http://{host}"

        phone_round(report, "verify", phone, host, local, {"send": "fx-bench-send", "ignored": "fx-slack-thread"})

        set_config(root, board_approval_mode="enforce")
        phone_round(report, "enforce", phone, host, local, {"send": "fx-email-new", "ignored": "fx-email-reply"})

        before = card(local, "fx-github-inline")
        status, body = request(local, "/api/cards/fx-github-inline/send", {}, page_token(local))
        after = card(local, "fx-github-inline")
        report.expect(status == 403 and body.get("refused") == "unsigned" and after["log"] == before["log"],
                      "enforce: an unsigned send from this Mac is refused", f"{status} {body}")
    finally:
        sandbox.stop(proc, root)


if __name__ == "__main__":
    os.chdir(sandbox.REPO)
    rep = Report()
    run(rep)
    sys.exit(rep.finish())
