#!/usr/bin/env python3
"""Check the signed approvals patch on a sandbox copy of the board server, never the live board.

    python3 -B bench/approval_check.py

Applies patches/board-server-touchid.patch to the sandbox copy, pins a software key that plays
the Mac app's Touch ID key, and checks on the loopback listener: the token file, the version and
draft hashes in the cards response, an unsigned send in verify mode, a good signature, a bad
one, an old one, a replay, a changed draft, signed choices, send all, enforce mode, and that the
phone listener refuses an allow list holding this Mac's own address.
"""

import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402
from approval_http import Report, SoftKey, card, page_token, request, signed_headers  # noqa: E402

PATCH = sandbox.REPO / "patches" / "board-server-touchid.patch"


def set_config(root: Path, **keys) -> None:
    path = root / "config.json"
    path.write_text(json.dumps({**json.loads(path.read_text()), **keys}))


def unchanged(url: str, cid: str, before: dict) -> bool:
    after = card(url, cid)
    return after["status"] == before["status"] and after["log"] == before["log"]


def run(report: Report) -> None:
    key, other = SoftKey(), SoftKey()
    proc, root, url, _ = sandbox.start(sandbox.DEFAULT_FLEET, server_patch=[PATCH],
                                       config={"board_approval_key": key.public_b64})
    try:
        token_file = root / "state" / "board-token"
        mode = oct(token_file.stat().st_mode & 0o777)
        report.expect(token_file.read_text() == page_token(url) and mode == "0o600", "token file",
                      f"state/board-token holds the page's token, mode {mode}")

        data = request(url, "/api/cards")[1]
        bench = card(url, "fx-bench-send")
        multi = card(url, "fx-github-multi")
        report.expect(data.get("api_version") == 1 and data["approval"]["mode"] == "verify"
                      and len(bench["draft"]["draft_sha256"]) == 64 and all(len(d["draft_sha256"]) == 64 for d in multi["drafts"]),
                      "cards response", f"api_version {data.get('api_version')}, approval {data['approval']}, a draft_sha256 on every draft")

        tok = page_token(url)
        status, body = request(url, "/api/cards/fx-bench-send/send", {}, tok)
        report.expect(status == 200 and body.get("ok") and card(url, "fx-bench-send")["status"] == "sent",
                      "unsigned send works in verify mode", f"{status} {body}")

        def signed(path, payload, signer=key, **kw):
            raw = json.dumps(payload).encode()
            return request(url, path, raw, tok, signed_headers(signer, path, raw, **kw))

        slack = card(url, "fx-slack-thread")
        path = "/api/cards/fx-slack-thread/send"
        payload = {"draft_sha256": slack["draft"]["draft_sha256"]}

        status, body = signed(path, payload, signer=other)
        report.expect(status == 403 and body.get("refused") == "signature" and unchanged(url, "fx-slack-thread", slack),
                      "bad signature is refused", f"{status} {body}, card untouched")

        status, body = signed(path, payload, stamp=int(time.time()) - 61)
        report.expect(status == 403 and body.get("refused") == "stale" and unchanged(url, "fx-slack-thread", slack),
                      "old signature is refused", f"{status} {body}, card untouched")

        status, body = request(url, path, json.dumps(payload).encode(), tok,
                               {**signed_headers(key, path, json.dumps(payload).encode()), "X-Board-Timestamp": str(int(time.time()) - 1)})
        report.expect(status == 403 and body.get("refused") == "signature", "changed timestamp is refused", f"{status} {body}")

        raw = json.dumps(payload).encode()
        headers = signed_headers(key, path, raw)
        status, body = request(url, path, raw, tok, headers)
        after = card(url, "fx-slack-thread")
        steps = [entry["what"] for entry in after["log"]][len(slack["log"]):]
        report.expect(status == 200 and body.get("ok") and after["status"] == "sent", "good signature sends",
                      f"{status} {body}, card log {steps}")
        report.expect(len(steps) >= 2 and steps[0] == "send started (slack)" and steps[-1].startswith("sent "),
                      "signed send logs like an unsigned one", f"{steps}")

        status, body = request(url, path, raw, tok, headers)
        report.expect(status == 403 and body.get("refused") == "replay", "replay is refused", f"{status} {body}")

        reply = card(url, "fx-email-reply")
        old_hash = reply["draft"]["draft_sha256"]
        request(url, "/api/cards/fx-email-reply/save", {"body": "Edited after the confirm."}, tok)
        edited = card(url, "fx-email-reply")
        status, body = signed("/api/cards/fx-email-reply/send", {"draft_sha256": old_hash})
        report.expect(status == 409 and body.get("refused") == "draft_changed" and unchanged(url, "fx-email-reply", edited)
                      and edited["draft"]["draft_sha256"] != old_hash,
                      "changed draft is refused", f"{status} {body}, card untouched")

        status, body = signed("/api/cards/fx-email-reply/send", {"draft_sha256": edited["draft"]["draft_sha256"]})
        report.expect(status == 200 and body.get("ok"), "the edited draft sends with its new hash", f"{status} {body}")

        hashes = [d["draft_sha256"] for d in multi["drafts"]]
        status, body = signed("/api/cards/fx-github-multi/send", {"all": True, "draft_sha256": hashes[:2] + ["0" * 64]})
        report.expect(status == 409 and body.get("refused") == "draft_changed" and unchanged(url, "fx-github-multi", multi),
                      "send all with one changed draft sends nothing", f"{status} {body}")
        status, body = signed("/api/cards/fx-github-multi/send", {"index": 2, "draft_sha256": hashes[2]})
        report.expect(status == 200 and body.get("ok") and card(url, "fx-github-multi")["drafts"][2]["status"] == "sent",
                      "signed send of one item", f"{status} {body}")

        choice = card(url, "fx-choice-task")
        status, body = signed("/api/cards/fx-choice-task/choose", {"choice": "Approve plan"}, signer=other)
        report.expect(status == 403 and body.get("refused") == "signature" and unchanged(url, "fx-choice-task", choice),
                      "outward choice with a bad signature is refused", f"{status} {body}")
        status, body = signed("/api/cards/fx-choice-task/choose", {"choice": "Approve plan"})
        # The sandbox has no task runner, so the choice fails after the approval passed.
        report.expect(status != 403 and "refused" not in body, "outward choice with a good signature passes the check",
                      f"{status} {body.get('error', body)[:80]} (the sandbox cannot run the task)")
        status, body = request(url, "/api/cards/fx-watcher/choose", {"choice": "Retry"}, tok)
        report.expect(status == 200, "other choices need no signature", f"{status} {body}")

        set_config(root, board_approval_mode="enforce")
        before = card(url, "fx-email-new")
        status, body = request(url, "/api/cards/fx-email-new/send", {}, tok)
        report.expect(status == 403 and body.get("refused") == "unsigned" and unchanged(url, "fx-email-new", before),
                      "enforce mode refuses an unsigned send", f"{status} {body}")
        status, body = request(url, "/api/cards/fx-choice-task/choose", {"choice": "Push and open draft PR"}, tok)
        report.expect(status == 403 and body.get("refused") == "unsigned", "enforce mode refuses an unsigned outward choice",
                      f"{status} {body}")
        status, body = signed("/api/cards/fx-email-new/send", {"draft_sha256": before["draft"]["draft_sha256"]})
        report.expect(status == 200 and body.get("ok"), "enforce mode takes a signed send", f"{status} {body}")
        status, body = request(url, "/api/chat", {"text": "enforce mode chat"}, tok)
        report.expect(status == 200, "enforce mode leaves chat alone", f"{status}")
        set_config(root, board_approval_mode="enforec")
        status, body = request(url, "/api/cards/fx-github-inline/send", {}, tok)
        report.expect(status == 403 and body.get("refused") == "unsigned", "a misspelled mode counts as enforce", f"{status} {body}")
    finally:
        sandbox.stop(proc, root)

    mac_ip = sandbox_mac_ip()
    proc, root, url, _ = sandbox.start(sandbox.DEFAULT_FLEET, server_patch=[PATCH],
                                       config={"board_remote_bind": mac_ip, "board_remote_clients": [mac_ip, "192.0.2.10"]})
    try:
        time.sleep(0.3)
        log = (root / "state" / "server.log").read_text()
        report.expect("remote listener not started" in log and "remote listener on" not in log,
                      "phone allow list with this Mac's own address is refused",
                      next(line for line in log.splitlines() if "remote listener" in line))
    finally:
        sandbox.stop(proc, root)


def sandbox_mac_ip() -> str:
    """This Mac's address on its main network. A UDP connect picks the route and sends nothing."""
    import socket
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))
        return s.getsockname()[0]


if __name__ == "__main__":
    os.chdir(sandbox.REPO)
    rep = Report()
    run(rep)
    sys.exit(rep.finish())
