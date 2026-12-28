# Server patches

Patches for the board server in the fleet folder. Each is a unified diff relative to the fleet folder (`~/fleet`). The app's checks apply them to their sandbox copy of the server, never to the real one.

## board-server-touchid.patch

Signed approvals for the Mac app. Ships in verify mode, so nothing changes for the page in Dia or for the phone.

What it changes in `board/server.py`:

- At start, after the port is bound, it writes the per-start write key to `state/board-token` with mode 600, so only the user's account can read it. The page still carries the same key, as today.
- `GET /api/cards` gains `api_version` (1), `approval` (the mode and the choices that need a signature) and a `draft_sha256` on every draft.
- On the loopback listener only, every send and the choices Approve plan, Push and open draft PR, Force-push onto my PR and Apply patch are checked when they carry a signature. The signature is ECDSA P-256 over the six-line text in the app's `ApprovalMessage`, checked with `/usr/bin/openssl` against the key pinned in `board_approval_key`.
- It refuses a signature older than 60 seconds, a reused nonce and a send whose `draft_sha256` no longer matches the draft. Refusals answer 403 or 409 with `refused` set to `signature`, `stale`, `replay`, `draft_changed`, `unsigned` or `no_key`, and nothing is sent.
- `board_approval_mode` is `verify` (the default, unsigned requests still pass and are logged) or `enforce` (unsigned sends and those choices are refused on the loopback listener). Any other value counts as `enforce`.
- The remote (phone) listener handles requests exactly as before. It now refuses to start when `board_remote_clients` holds one of this Mac's own addresses, because those requests would skip the signature check.

## Apply

1. Apply the patch and restart the board:

   ```sh
   cd ~/fleet && patch -p1 < ~/fleet-mac/patches/board-server-touchid.patch && bin/fleet restart board
   ```

2. Pin the app's key. Add this line to `~/fleet/config.guard.json` (the file the chief cannot edit), then restart the board again. Without it, signed requests are refused with `no_key` and unsigned ones still pass in verify mode.

   ```json
   "board_approval_key": "<the base64 public key the app prints in Settings>"
   ```

   That is the public key of the Touch ID key already made on this Mac. `~/Applications/Fleet.app/Contents/MacOS/Fleet --approval-key` prints it again.

3. Check: `ls -l ~/fleet/state/board-token` shows `-rw-------`, and `curl -s http://127.0.0.1:4317/api/cards | grep -o '"api_version": 1'` prints a match.

## Roll back

```sh
cd ~/fleet && patch -R -p1 < ~/fleet-mac/patches/board-server-touchid.patch && rm -f state/board-token && bin/fleet restart board
```

Remove `board_approval_key` and `board_approval_mode` from `config.guard.json` if you added them. The page and the phone work as before. The Mac app then cannot read the write key and says so on its next write.

## Tested

`python3 -B bench/approval_check.py` applies the patch to a sandbox copy of the server, pins a software key and checks the token file, the cards response, an unsigned send in verify mode, a good signature, a bad one, an old one, a replay, a changed draft, send all, signed choices, enforce mode and the allow list refusal. `python3 -B bench/phone_check.py` plays the phone on the remote listener and checks send, choose, chat and reply with only the page's token, in verify mode and in enforce mode.

## board-server-projects.patch

The Projects view's data. Adds `GET /api/projects` and a Linear cache job. Nothing else in the board changes.

What it changes:

- New `board/projects.py`. `summarize()` is a pure join of the project list (`out/projects/registry.json`), the project field on cards, the task log (`state/tasks.jsonl`) and the Linear cache. The key is the id at the end of each Linear project or initiative URL, so names that differ between sources still join. A card with only a project name falls back to a name match against the list and Linear. Anything unmatched goes under Other. A project seen on a card or task but missing from the list shows with `in_registry: false`.
- `board/server.py` serves `GET /api/projects` from files only: one entry per project with its Linear status, health, target, current milestone and progress, issues In Progress, open cards, running tasks, waiting items and last change. `linear` gives `fetched_at`, `age_seconds` and the last read's `error`.
- At start the board runs a cache job every 15 minutes (`board_projects_refresh_s` in config, 0 turns it off). It reads Linear once per run with the fleet's own Linear key through `fleetlib.linear_graphql`, which needs no model turn. It writes `state/linear-projects.json` through a temp file and a rename. A failed read keeps the last good copy and records the error.
- No request calls Linear. The app and the phone never hold a Linear key.

The issue asked for the board's existing connector. The connector starts a model call for every read, and a direct read with the fleet's key does the same job at no cost every 15 minutes, so the patch uses that instead. Say if you want the connector.

Tested by `python3 -B bench/projects_check.py` on a sandbox copy with both patches: fixtures with a name mismatch, a card with no project URL, a project missing from the list and a failed Linear read. The endpoint answered 50 requests at a 2.0 ms p95, and the sandbox's Linear counted no calls during them. The GraphQL query itself has not run against the real Linear yet. Step 3 below runs it once.

## Apply the projects patch

1. Apply and restart the board:

   ```sh
   cd ~/fleet && patch -p1 < ~/fleet-mac/patches/board-server-projects.patch && bin/fleet restart board
   ```

2. Wait a few seconds, then check the cache: `python3 -m json.tool ~/fleet/state/linear-projects.json | head -20` shows `fetched_at` with no `error`. An `error` line names what Linear refused.

3. Check the endpoint: `curl -s http://127.0.0.1:4317/api/projects | python3 -m json.tool | head -40`.

Roll back:

```sh
cd ~/fleet && patch -R -p1 < ~/fleet-mac/patches/board-server-projects.patch && rm -f state/linear-projects.json && bin/fleet restart board
```

## board-page-projects.patch

The Projects view on the board page, so the phone has it too. It needs `board-server-projects.patch` for `GET /api/projects`. Without that endpoint the view says the board has no project summary yet.

What it changes in `board/index.html`:

- A ninth view, Projects (key 9 in a desktop browser), in the sidebar under Chat with the agent. Its subtitle says how many projects are open.
- The page fetches `/api/projects` beside `/api/cards` at every refresh. A board without it answers 404, and the rest of the page works as before.
- One row per open project in the board's order, then Other, with the same fields as the Mac app: name, initiative, Linear status, health, target, milestone with progress, counts, the first three items, who it waits on and the last change. When the Linear copy is over 30 minutes old, or its last refresh failed, the list and the detail say how old it is and why.
- A project's detail lists its Linear issues, tasks, cards and waiting items. An issue or task opens in Linear, a card opens on the page, a waiting item opens in Waiting on people. Open in Linear opens the project.
- Its styles use the page's dark palette and fit a phone screen. No other view, key or request changes.

`scripts/app-check.sh projects-web` applies it to a sandbox copy of the page and checks that every row field and every detail item match the app on the same fixtures, that key 9 opens the view, that the other eight views show the same text as before, and that the view fits 390 points wide (picture in `docs/screens/phone-projects.png`).

### Apply

The server reads the page on every request, so no restart is needed. Reload the page on the phone.

```sh
cd ~/fleet && patch -p1 < ~/fleet-mac/patches/board-page-projects.patch
```

### Roll back

```sh
cd ~/fleet && patch -R -p1 < ~/fleet-mac/patches/board-page-projects.patch
```

## board-server-stop.patch and fleetlib-interrupt-chat.patch

The Stop button (the user's option 3). Tested on the bench sandbox, see Tested below.

What they change:

- `lib/fleetlib.py` gains `interrupt_chat()`. It presses Esc once in the chat pane (role chat) with `rex send-key ... escape` and never touches the events pane. It returns False when the chat pane is not open.
- `board/server.py` gains `POST /api/chat/stop`. It calls `interrupt_chat()` once and ignores a repeat within 3 seconds, so a double press cannot open Claude Code's rewind menu. The first press after a server start always goes through. The answer is `{"ok": true, "stopped": true}`, or `"repeat": true` for an ignored press.
- `board/server.py` gains `POST /api/cards/<id>/reply/cancel`. It closes the card's open board/reply events as `no_effect` only when none of them has been delivered, and adds "The user cancelled a note before the agent had it" to the card log. It answers 404 when there is no open note, and 409 with `"delivered": true` when the agent already has it.
- Both need the board write key, as every write does, and neither needs Touch ID, because nothing goes outward.

Both diffs were made from the live files as they were on 2026-12-07 (board/server.py sha256 0b6742af..., lib/fleetlib.py sha256 a6cddf0e...).

### Apply

```sh
cd ~/fleet && patch -p1 < ~/fleet-mac/patches/fleetlib-interrupt-chat.patch && patch -p1 < ~/fleet-mac/patches/board-server-stop.patch && bin/fleet restart board
```

The library patch goes first, because the server patch calls `interrupt_chat()`.

### Roll back

```sh
cd ~/fleet && patch -R -p1 < ~/fleet-mac/patches/board-server-stop.patch && patch -R -p1 < ~/fleet-mac/patches/fleetlib-interrupt-chat.patch && bin/fleet restart board
```

### Tested

`python3 bench/stop_check.py` runs both patches on the bench sandbox, 12 of 12 passed on 2026-12-07. The sandbox copies the library before it applies patches, and its stubbed Rex records a key in the sandbox state folder in place of sending it. It checks:

- Stop without the write key is refused (403).
- Stop sends one Esc, to the chat pane only. A repeat within 3 seconds is ignored, and a press after 3 seconds goes through. The events pane never gets a key.
- Cancel without the write key is refused (403), and with no note it answers 404.
- A queued note is cancelled, and its event is closed as `no_effect`. A delivered note is refused with 409.

The first run found a bug, fixed in the patch: the first press after a server start counted as a repeat, because the server's clock starts near zero.

The key name `escape` is valid. `rex send-key` to a block that does not exist answers "block not found" for `escape` and "invalid key" for a made-up name, so no key went to a real pane.

Dry run: both patches reverse cleanly with no fuzz from the sandbox's own patched copy of the live files (server.py sha256 0b6742af..., fleetlib.py sha256 a6cddf0e..., unchanged since the diffs were made).

Patch hashes (sha256):

- `board-server-stop.patch` 60e76a026c446e3322e721e18f6f0559b835d02c112bcf8b0c83fe8e306fb597
- `fleetlib-interrupt-chat.patch` 9ac1635d7c4afdf0fe2e264178fb4c6854d23594d528b1048f575450ea090260

A note on the live server, outside these patches: it keys a Tell panel note by the second, so a second note on the same card within the same second is dropped.
