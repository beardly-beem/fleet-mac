"""Helpers for the approval and phone checks: a software signing key, signed requests and a report.

The key is made with the openssl that ships with macOS and lives in a temp folder. It plays the
Mac app's Touch ID key, so the checks never show a prompt.
"""

import base64
import hashlib
import json
import secrets
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

OPENSSL = "/usr/bin/openssl"
VERSION = "board-approval/1"


class SoftKey:
    def __init__(self):
        self.folder = Path(tempfile.mkdtemp(prefix="approval-key-"))
        self.pem = self.folder / "key.pem"
        subprocess.run([OPENSSL, "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(self.pem)], check=True)
        der = subprocess.run([OPENSSL, "ec", "-in", str(self.pem), "-pubout", "-outform", "DER"],
                             check=True, capture_output=True).stdout
        self.public_b64 = base64.b64encode(der).decode()

    def sign(self, message: bytes) -> str:
        sig = subprocess.run([OPENSSL, "dgst", "-sha256", "-sign", str(self.pem)], input=message,
                             check=True, capture_output=True).stdout
        return base64.b64encode(sig).decode()


def message(method: str, path: str, stamp: int, nonce: str, raw: bytes) -> bytes:
    return "\n".join([VERSION, method, path, str(stamp), nonce, hashlib.sha256(raw).hexdigest()]).encode()


def signed_headers(key: SoftKey, path: str, raw: bytes, stamp=None, nonce=None) -> dict:
    stamp = int(time.time()) if stamp is None else stamp
    nonce = nonce or secrets.token_urlsafe(18)
    return {"X-Board-Signature": key.sign(message("POST", path, stamp, nonce, raw)),
            "X-Board-Timestamp": str(stamp), "X-Board-Nonce": nonce}


def request(url: str, path: str, body=None, token=None, headers=None, host=None):
    """(status, JSON body). A POST when body is given."""
    raw = None if body is None else (body if isinstance(body, bytes) else json.dumps(body).encode())
    req = urllib.request.Request(url + path, data=raw, method="GET" if raw is None else "POST")
    if raw is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("X-Board-Token", token)
    if host:
        req.add_header("Host", host)
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read() or b"{}")


def page_token(url: str, host=None) -> str:
    req = urllib.request.Request(url + "/")
    if host:
        req.add_header("Host", host)
    with urllib.request.urlopen(req, timeout=10) as r:
        page = r.read().decode()
    return page.split('const TOKEN = "', 1)[1].split('"', 1)[0]


def card(url: str, cid: str, host=None) -> dict:
    return next(c for c in request(url, "/api/cards", host=host)[1]["cards"] if c["id"] == cid)


class Report:
    def __init__(self):
        self.lines = []

    def expect(self, ok: bool, name: str, detail) -> None:
        self.lines.append((bool(ok), name, str(detail)))
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {detail}", flush=True)

    def finish(self) -> int:
        passed = sum(ok for ok, _, _ in self.lines)
        print(f"{passed} of {len(self.lines)} passed")
        return 0 if self.lines and passed == len(self.lines) else 1
