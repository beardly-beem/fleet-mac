# Fleet board for Mac

A native Mac client for the fleet board. The Python board server stays the single source of truth. This app only reads and writes through its HTTP API.

The fleet repo's `bootstrap.sh` clones this repo to `~/fleet-mac` and builds it with `scripts/bundle.sh`. Fixtures and checks use made-up data only. Every commit runs `scripts/leak-check --staged` (gitleaks plus the local customer denylist at `~/.config/fleet/denylist.txt`), and CI runs gitleaks and a pattern scan. Turn the hook on once per clone with `git config core.hooksPath .githooks`.

The app is called Fleet. Your agent has the name you chose in `bootstrap.sh`, saved as `agent_name` in `~/.config/fleet/onboarding.json`. The app reads it at launch (`AgentName` in FleetModel) and shows it in every label that means the agent, such as "Tell <name>", or "your agent" when there is no name. This page writes "the agent" there, and "the Tell panel" for the panel under "Tell <name>".

## Layout

| Target | Owns | Depends on |
|---|---|---|
| FleetModel | Card types and pure rules, no I/O | nothing |
| FleetAPI | Talking to the board server | FleetModel |
| FleetUI | Views and view models | FleetModel |
| FleetApp | App lifecycle, windows, menus and system features | all three |

## Build and test

Command Line Tools only (Swift 6.3 or later). No Xcode.

```sh
swift build              # debug build
scripts/check.sh         # build and test, warnings are errors
```

## App bundle

```sh
scripts/bundle.sh        # build, sign ad hoc, install to ~/Applications/Fleet.app
```

The icon is the agent's picture filling the macOS icon shape edge to edge. `scripts/make-icon.py` crops the scene inside the round frame of `Resources/chloe-full.png` (1254 pixels) into the standard 824 point shape on a 1024 canvas, `Resources/AppIcon-1024.png`, and the bundle script scales every size down from it with `sips` and `iconutil`. It writes `Info.plist` with `plutil` and signs with `codesign -s -`. Each build gets a new build number, so macOS sees every rebuild as a new signed app. `Fleet.app/Contents/MacOS/Fleet --self-check` prints the bundle id, build and window appearance, then quits. The app is always dark. Tooltips show after 0.75 seconds, half the macOS delay (`NSInitialToolTipDelay`, registered in `main.swift`).

## The board window

The main window is the native board, with every action the web board has. It is built from the system's own parts, dark only: the views in a glass source-list sidebar with their counts as badges, the chosen view's list, the card or waiting item in a rounded panel edged only by a hairline (no glass, whose rim drew a bright outline on screen), and the card's Tell panel log in the inspector, on the sidebar's own glass (the same AppKit glass view in the sidebar's variant), set in from the window's edges as the sidebar is, with its title and close button in the title bar's row, level with the window buttons. Detail sections are grouped the way System Settings groups rows, buttons use the system glass styles, and the composer floats on glass. Colors are system colors, with status tints for chips. Panels, boxes and rules share one low-contrast edge color (`Palette.border`). The title bar shows no title. Its left pill holds the agent's picture, the greeting and the "needs you" count, and the right pill whether the server is reachable, the 7-day Claude usage ring, the bell (what needs you) and the chat button, at the detail's right edge. The window title still carries the count, for the Window menu and Mission Control. A red glass warning shows when the watcher has not run for 15 minutes, or never ran.

Closing a window leaves Fleet running in the menu bar, and clicking the Dock icon brings the board back.

### Actions

Every card action is native. `ActionStore` (FleetApp) runs them through `BoardClient`, and `ActionsModel` (FleetUI) holds what the buttons read: one request per card and action at a time (`InFlight`), the error line under each part of the card, your unsaved edits and the unsent text of each conversation. The rules themselves live in FleetModel (`CardAction`, `DraftEdits`, `Snooze`, `Attachments`, `Conversation`) with tests.

- **Drafts.** Open drafts take edits: To, Cc and Subject for a new email, and the message. Save edits (Cmd+S) lights up only after a change. Edits survive refetches and drop out once the server holds them. Address lists compare as the server splits them. When there are no unsaved edits the boxes follow the board, so a draft the agent rewrites shows at once. When the agent rewrites a draft you have unsaved edits in, your text stays and an orange "Draft changed on the board" notice shows the board's new text with Use new and Keep mine. Send, Send all and Save edits do nothing for that draft until you pick, so nothing goes out that differs from both. When the draft is replaced by several (or the other way round), your edits no longer fit and are set aside with Copy my edits and Discard, never saved. A new item added to a card (a thread reply after a send) leaves edits to the others alone. `scripts/app-check.sh draft-sync` checks each case on the text boxes themselves. Text drafts have Copy (Shift+Cmd+C). Closed cards and sent items are read only.
- **Card id.** A copy button shows when the pointer is on the id line under the title. It copies the whole id, which a double-click cannot select past a hyphen, and shows a check for a moment. `scripts/app-check.sh native-actions` clicks it and reads what it copied.
- **Sends.** Send (Cmd+Return), one item, or Send all (Shift+Cmd+Return) save edits first, then ask for Touch ID. The prompt names the target and is the only confirm, so there is no sheet. The signature covers the hashes of the drafts as the app showed them, and the server refuses a draft that changed underneath. A confirmed send shows Sent with the server's answer, before the refetch. Send all stops at the first failure and names the item.
- **Choices.** Buttons show Working and wait for each other. Approve plan, Push and open draft PR, Force-push onto my PR and Apply patch go straight to Touch ID. Every other choice acts at once, from a click or from the keyboard (Option+Cmd+1 to 4). No action asks in a sheet.
- **Done, Dismiss, Reopen and Snooze.** Cmd+D, Shift+Cmd+D and Shift+Cmd+R. Snooze is a menu, and Option+Cmd+S opens the same list in the card, where 1 to 5 pick and Esc closes. Pick a time opens a date picker: Return snoozes, Esc closes. The times follow the web board's math.
- **Chat and the Tell panel.** One composer for the chat, a card's Tell panel and a waiting item's note (framed as on the web board): the paperclip, the text and Send in one row, growing with the text. Its placeholder wraps. Return sends, Shift+Return adds a line, Cmd+V pastes text or files. Cmd+R opens the Tell panel with the cursor in its box, and pressed again closes it. The panel also hides with the close button in its header (in the title bar's row, held by the status pill's toolbar item in the room it keeps for the panel, since that item takes clicks there) or Esc while it has the keyboard, and Esc in its box first leaves the box. Its left edge drags to resize it, from 260 to 520 points, and it opens again at the last width you dragged it to, also after a relaunch. Only your drag is kept (a resize of the Tell panel's split pane while the mouse button is down and the window is not being resized), never a width the layout passes through. The status pill (Live, the usage ring and the chat button) sits at the detail's right edge, left of the panel, and follows its edge through a drag and as the panel slides open or shut, in the same animation. Cmd+. opens the chat with the cursor in its box. On Send the message leaves the box and shows in the log at once, with the agent's working dots under it, and the status line sits above the box, so the box keeps its size and place. The log stays on its newest message through the send and the reply. Typing dots show while you wrote last, and Queued until the agent has a card note. The not-delivered lines match the web board.
- **Attachments.** The paperclip (Shift+Cmd+A), paste and drag and drop, on the chat, the Tell panel and the quick command. Limits and messages match the web board: 6 files, 10 MB each, the same file types. Pasted images are named `pasted-<UTC time>.png`. In the log, images show inline and other files as links.

The app has no web view. **Card > Open Board in Browser** (Cmd+E) opens the board page, the one the phone uses, in the default browser.

Only one Fleet runs at a time. A second copy with the same bundle id (another install) prints a line and quits at launch.

Only the install in ~/Applications is the real Fleet. `scripts/bundle.sh --dest <dir>` builds a check copy with its own identity, so check runs never share your settings, Application Support state, notifications, crash dialogs, links or login item: the bundle id `com.example.chloe.check.<checkout folder>`, the name "Fleet Check <checkout folder>" and no `chloe` scheme. A check copy runs only with `--check`, `--self-check` or `--approval-key`, and quits otherwise. `scripts/app-check.sh` refuses to run a check on a copy with the real identity.

### Views and lists

`BoardLists` (FleetModel) holds every rule the web page applies to its lists: which cards each view holds and in what order, the tile counts and Done tiles, the meta lines with late and new counts, Everything grouped by project with "Other" last, Waiting grouped by person, and every empty text. `CardDetail` and `WaitingDetail` hold the detail's fields. The views only lay them out. The window remembers the last view. The list column scrolls without a scroll bar: the list measures its rows at its full width, so an always-shown bar (with a mouse plugged in) would leave a row that wraps too short, under the row or group header below it.

### Card text

`Markdown` (FleetModel) is a port of the page's own Markdown rules, so a card reads the same in both: paragraphs, headings, lists, quotes, tables with column alignment and escaped pipes, fenced code with its own Copy button, inline code, bold, italic, links and bare URLs. Card ids and Linear ids become links (set your workspace and team keys in `LinearLinks`, FleetModel), in card text and in chat, bold or not. A card link opens that card in the app. Your own chat messages keep their line breaks, and fenced code or a code span over several lines (a pasted log) shows as a monospaced block that scrolls sideways. The swift-markdown package was not used, because its CommonMark rules differ from the page's in small ways (joined lines, underscores inside words, pipes in code) and the two boards must agree.

A card's `sources` (`[{url, title, summary}]`, numbered from 1) turn each `[n]` in its text, and in the agent's replies on it, into a small `[n]` pill that opens the source in the default browser, as on the page. An `[n]` with no source n, or a source without an http or https url, stays text, as does one in code. Resting the pointer on a pill for 120 ms shows a floating preview (`CitationPreview`): the site, the title in bold and the summary. A click on it opens the source, and it hides 200 ms after the pointer leaves both. Pills in tables and quotes open the source but show no preview.

### Keys

| Keys | Does |
|---|---|
| 1 to 9, or Cmd+1 to Cmd+9 | switch view (the plain numbers do nothing while a text field is being typed in). Holding Command a moment shows each view's key in the sidebar, and a quick Cmd+key never flashes them |
| Up, Down | previous or next card, from anywhere |
| Cmd+Up, Cmd+Down | previous or next item: scroll the detail when it has the keyboard (in a project, move through its items), or move through the list. In a text box they keep their own meaning, the start or end of the text |
| Cmd+[, Cmd+] | back and forward through the places visited (each page and every card opened, cards in the same list included, with scroll and the Tell panel), as in Safari. Also the toolbar arrows, a two-finger swipe and the mouse's back and forward buttons. The keys and the swipe are off while a text box has the keyboard |
| Shift+Cmd+. | Stop: stops the agent's turn in the chat window while the dots show, or cancels a Tell panel note while it shows Queued. Stop takes Send's place then. Needs the two Stop patches on the board server |
| Ctrl+Cmd+S | fold the sidebar to a rail of icons with their counts, or unfold it. The toolbar's sidebar button does the same |
| Return, Esc | read the detail, back to the list (in a project, Return opens the item). Esc in a text box leaves the box, keeping its text, so the plain keys work again |
| Cmd+O | open the card's source, or the project in Linear |
| Cmd+K or Ctrl+K | search cards and waiting items (Up, Down, Return, Esc inside it) |
| Cmd+/ | the sheet of every shortcut (also Help > Keyboard Shortcuts) |
| Cmd+=, Cmd+-, Cmd+0 | bigger or smaller text, or back to the default (also the slider in Settings, saved across launches). Card text is 15 pt by default, from 12 to 21, and every text style scales with it |
| Tab, Shift+Tab | move between list, detail and inspector |
| Cmd+E | open the board page in the browser |

`Shortcuts` (FleetModel) is the one list of commands and keys. The View, Go, Card and Help menus and the shortcut sheet are built from it, and the window routes plain keys through it. A test keeps it free of two commands on one key and of keys macOS keeps for itself (`Shortcuts.reserved`). Menu shortcuts can be remapped in System Settings > Keyboard > Keyboard Shortcuts > App Shortcuts by their menu titles. `scripts/app-check.sh help` launches with Done and Search remapped and presses the new keys. The sheet shows the default keys.

### Hang reports

A background thread pings the main queue every half second (`HangWatchdog`). When the main thread has not answered for 2 seconds it writes one report to `~/Library/Application Support/com.example.chloe/hangs/<time>.txt`: the main thread's stack (read by walking its frame pointers while it is paused, then symbolicated), the version, build and commit (`ChloeCommit`, from `scripts/bundle.sh`), the view and selection as of its last answer, and the last fetches and actions. It keeps the newest 20.

A record the app cannot read (a card, a Quest log item, a waiting item or a chat message) is left out, and the rest of the board loads (`LossyList`, FleetModel). A banner over the detail names the first reason, for example "Couldn't read waiting item 8 (Robin): missing person". When a whole response cannot be read, the status says why in place of "Board server unreachable", which now means only that the server did not answer. Each change in what cannot be read is written to `decode-<time>.log` in the same folder as the hang reports, which keeps the newest 20.

Every sound the app makes, or nearly makes, gets a line in `sounds.log` in the same hangs folder (`SoundLog`, FleetApp): each error beep with the key behind it, its window, the first responder and the call stack (AppKit's `noResponder(for:)` is routed through the log in every window), and each notice with the sound it asked for. A notice plays the chime picked in Settings by its name in ~/Library/Sounds, or nothing when that chime cannot be found; the Mac's default tone plays only when "macOS default" is picked. `scripts/app-check.sh sound-log` checks both.

### Settings

Fleet > Settings (Cmd+,) holds the quick command hotkey, which notification kinds are on, the notification sound, the text size, starting at login and the board address. Each change takes effect at once and is kept in the app's defaults (`AppSettings` in FleetModel reads and writes them). A new hotkey is refused before it is tried when Fleet's own menus, a standard Mac shortcut or a macOS shortcut that is on in System Settings uses it, and when macOS refuses it the old key stays. Starting at login uses the system login item service, or a launch agent in ~/Library/LaunchAgents when the service refuses the ad hoc signed app. `--board` on the command line wins over the board address. The sound is one of three chimes or the macOS default, each with a Play button. The chimes are short square-wave arpeggios made by `scripts/make-chimes.py` into `Resources/Sounds`, and `scripts/bundle.sh` puts them in the app's resources. Notification Center does not find a named sound in the app's bundle (it plays its fallback tone, and keeps doing so for that name while it runs), so `ChimeLibrary` copies each chime to ~/Library/Sounds under a name made from its content, such as `chloe-coin-56bd0c15.caf`, and the notification names that file. `scripts/app-check.sh settings` changes every setting against a sandbox board and checks each takes effect without a relaunch. It plays the login item with a stand-in, so it never touches the real login items.

The agent's working dots pulse in turn, as the web board's do (`WorkingDots` and `DotPulse` in FleetUI, timed from the page's `@keyframes dot`). They run from the display's clock, so they keep going when the window is not key, and they stop when they hide. `scripts/app-check.sh dots` checks both off screen.

A 2 point line runs along the top of the pane that has the keyboard. On a quick card it is yellow and on a focus card purple (`Palette.quick` and `Palette.focus`, the system yellow and purple), the same colors as the sidebar's Quick and Focus icons, and the accent on anything else. While something is being done on the card (one of your actions in flight, a send the board is still making, or a Tell panel note on its way or with the agent, by `EdgeLook` in FleetModel; a Queued note is not work yet), the line becomes a loading bar, a band sweeping across a dim track. Core Animation plays it, so the main thread does nothing per frame, and a board fetch does not restart it. With Reduce Motion the track pulses in place. `scripts/app-check.sh effort-line` checks each state in the board window off screen and saves pictures to `.build/effort-line`.

A card's Activity (what the board logged on it, newest first, without your own notes, which are in the Tell panel) sits at the end of the card under one header with its count, folded. A click on the header unfolds it, and it stays unfolded for every card until you fold it or quit (`BoardModel.activityOpen`, never saved). `scripts/app-check.sh activity` checks it.

### Search

Cmd+K (or Ctrl+K) opens a glass palette over the window. It searches cards and waiting items by the web board's rules, in `Search` (FleetModel): every word must match the title, id, source, project or body (background, what the agent found, the recommendation, the draft, legacy text), or a waiting item's person, what and context. Results come in the page's groups (Quest log, Quick, Focus, Other open, Waiting on people, Snoozed, Closed), a title with every word first, then the newest, at most 25 a group and 10 Closed. A result shows a snippet around the first hit with the words highlighted, or its project and source. Up and Down move (and wrap), Return opens the result in its view, and Esc, Cmd+K or a click outside closes. `scripts/app-check.sh search` compares 10 queries with the page's own search and times 500 cards.

### Projects

The ninth view (9 or Cmd+9) reads the board's `GET /api/projects`, which comes with the projects patch, and refetches with the board. One row per open project in the board's order (listed projects first, then initiatives, by name), with Linear status and health, target, the current milestone with a progress bar, counts of open cards, running tasks and Linear issues in progress, the first three items, who it waits on and the last change. What matched no project shows last as Other. A project Linear marks Completed or Canceled leaves the view. When the board's Linear copy is over 30 minutes old, or its last refresh failed, the view says how old it is and why. Return reads a project: every issue, task, card and waiting item. The arrows walk them, Return opens one (a card or waiting item in the app, an issue in the browser) and Cmd+O opens the project in Linear. A board without the endpoint says so. The rules live in `ProjectRules` (FleetModel) with tests, and `scripts/app-check.sh projects` checks every field and count against the endpoint, a keyboard-only run and a live update.

### Staying in place

A refetch updates the board in place. The view, the selection and the list order stay put, and a rewritten card keeps its row because the server orders cards by when it first saw them. A card that leaves the view (closed on the phone, say) keeps its row until the selection moves.

## App links

`chloe://card/<id>`, `chloe://chat` and `chloe://board` open the native board on that card, on the chat or as it is (`AppLink`, FleetModel). Notifications carry the link, and the menu bar's Quest log items, Open Board, the quick command's chat button (Cmd+O in the panel) and links from other apps all open through it. The real install declares the `chloe` scheme, and a check copy declares none. `scripts/app-check.sh links` checks each entry point.

## Live updates

`BoardFeed` (FleetAPI) fetches `GET /api/cards` and `GET /api/chat` together whenever a board file changes, and every 20 seconds in case a change was missed. An FSEvents watcher on `out/cards`, `out/board` and `state` under the fleet folder (`--fleet-root`, default `~/fleet`) reports changed paths only. It never opens a file, and only the cards folder, `state/board.json`, `out/board/chat.jsonl` and `out/board/attack.json` start a fetch. Fetches never overlap: a change during a fetch queues one more.

`BoardStore` (FleetApp) holds the latest board and chat. `BoardEvents` (FleetModel) lists what may need you in a board: open cards, the agent's chat messages and card replies, failed sends and a stale watcher. `BoardDiff` passes each event on once. Its first look only records what is there.

Writes carry the token from the token file, read for each write. The app never reads the token from the page. When the server refuses the token anyway (a restart in between), the client reads the file again and retries once.

## Notifications

Six kinds: meeting prep (below), a new open card, a chat reply from the agent, the agent's reply on a card's Tell panel thread, a failed send and a stale watcher (no run for 15 minutes, the board banner's rule). `NoticeRules` (FleetModel) writes each one from its board event. Snoozed and closed cards hold no events, so they never notify. The notification id is the event key, and what has been announced is saved in `~/Library/Application Support/com.example.chloe/attention.json`, so neither a refetch nor a relaunch repeats one. On the first launch the app only records what is already on the board. Clicking a notification opens its card or the chat in the window. A click that launches the app is held until the first board arrives, then opens. A notice about a card names it: its title in the notification title ("New card: <title>", "The agent replied on <title>", "Send failed on <title>") and its id at the start of the body ("Card <id>: ..."). A reply you are reading as it lands posts nothing, no banner and no chime: the agent's chat reply while the chat is in front, or a Tell panel reply while that card is open, with Fleet the active app and the board its key window (`BoardEvent.isRead`). It counts as seen at once.

Meeting prep: 15 minutes before each meeting, a notification from that meeting's prep card (`prep-YYYY-MM-DD-<slug>`) names the meeting (the card title less "Prep: ") and who is on the call (the first line of the card's found), and a click opens the card. The start is the card's `meeting_start` (ISO, UTC). Without it, a prep card for today takes its Quest log item's `when` ("10:30 AM MT"), read as today in Mountain time, and gets no alert when that does not parse. `MeetingAlerts` (FleetModel) works out the alerts on every fetch, and the app schedules them with the system: a new or moved time replaces the pending alert, a deleted or closed card cancels it, and a time already past schedules nothing. A launch first clears the alerts left from the last one. Settings can turn them off like the other kinds.

At the same time a banner runs across the top of the window, above every column, with the meeting, its time and who is on it, and View, Snooze 5 min, Snooze 10 min and Dismiss. View opens the prep card. A banner stays until you view or dismiss it, or until 15 minutes into the meeting. Several due at once stack, soonest first. Acting on a banner takes its notification out of Notification Center, and clicking the notification closes the banner. When a snooze ends only the banner comes back. Views, snoozes and dismissals are saved in `prep-banners.json` beside `attention.json`, keyed by card and start, so a relaunch keeps them and a moved meeting is a new banner (`PrepBanners`, FleetModel; `PrepBannerController`, FleetApp).

The app asks for notification permission only when macOS has never been asked for this bundle. Headless checks never ask and swap the system for a recorder, so they post nothing.

## Menu bar and Dock badge

The menu bar item is the agent's picture (`Resources/chloe-512.png`, the one the board shows) drawn as a full-color 18 point circle, with the bell's count in a red badge over its top right corner. It is drawn on demand, so it is sharp at 2x. The Dock icon and the title bar bell show the same count: everything the bell lists (`Attention` sends that one number to all three). Unseen items are new cards and the agent's replies (chat and card threads) not yet opened in the app. Opening a card in the window clears it and its replies, and opening the chat clears the chat replies. A reply that lands on the card or chat already on screen counts as seen, and a card closed from the phone leaves the count. The count is saved with what has been announced. Its menu opens with Needs you, at most 5: the unseen new cards, chat replies and card replies, newest first, then the open cards that wait on you whatever you have seen (a failed send, a failing watcher source or check, a choice to make), newest first, then a stale watcher. Each shows what it is under its title. Picking one opens the app on that card or the chat, and an unseen one leaves the list and the count. The bell in the window's title bar (left of the chat button) lists the same items in full, with their number in a badge that grows to fit (`Unseen.needsYou`, FleetModel, is the one list for both). Each item has a mark as read check, and the list has Clear all. Picking an item opens it and marks it read, the same as its check. A read item leaves the list and the count. A card that waits on you comes back when the card changes (its `updated` stamp, so a new reply or a new choice), and a stale watcher comes back after a later run. The read marks are saved with the count, and marks for cards gone from the board drop. Then come the top of today's Quest log, Ask the agent, Open Board and Quit. The item is saved as `chloe-menu-bar`. The first time, it is placed near the right of the menu bar, since macOS puts an item it has never seen at the far left, where a tool such as Ice hides it. Checks and trials name their items `chloe-check-<name>`, so they never move or remove the app's.

The page tells the app what it shows through a small script that wraps its `renderDetail`, so cards opened by click, keyboard, search or a notification all count.

The menu lists the first five open items of today's Quest log (picking one opens that card), Ask the agent, Open Board and Quit.

## Quick command

A global hotkey opens a small floating "Ask the agent" panel over any app, full-screen ones included, without bringing the board forward. It looks like Spotlight: one large field on rounded glass, with no title bar and no buttons. Return sends the text to the board chat, Shift+Return starts a new line, and Esc or a click anywhere outside closes the panel and keeps what was typed for next time. The field handles Cmd+V itself, because the panel takes the keyboard without making Fleet the active app, so the Edit menu may never see the key. Cmd+V pastes text into the field, or an image as a thumbnail chip that goes with the message as a PNG attachment. If the send fails, the panel shows why and keeps the text. Ask the agent in the menu bar menu opens the same panel. The agent's picture in the panel is drawn from the full 512 pixel file at the screen's scale.

The key is a setting in the app's own defaults, Control+Option+C unless changed (Control+Option+Space is taken by another app's quick entry on this Mac). To change it, quit Fleet, then:

```sh
defaults write com.example.chloe quickCommandHotkey "control+option+k"
```

Modifiers are control, option, shift and command, joined to one key with "+". A key with no modifier, or a name the app does not know, falls back to the default. The hotkey is registered through Carbon, which needs no permission.

The panel's messages carry the token from the token file, like every write from the app.

## Touch ID approvals

Sends and outward choices from the Mac are signed with a P-256 key in the Secure Enclave that needs your current Touch ID for every signature. The key is an encrypted blob that only this Mac's Secure Enclave can use, kept in `~/Library/Application Support/com.example.chloe/approval-key.blob`, so a rebuilt app keeps it.

`ApprovalMessage` (FleetModel) is the exact text signed, six lines joined by a newline: `board-approval/1`, the method, the path, the Unix time in seconds, a one-time nonce and the SHA-256 of the body bytes in lowercase hex. The server rebuilds the same text to check the signature.

The server side is one patch for the fleet board server, `patches/board-server-touchid.patch`. `patches/README.md` says what it changes, how to apply it and how to roll it back. `python3 -B bench/approval_check.py` tests it on a sandbox copy of the server with a software key: a good signature, a bad one, an old one, a replay, a changed draft, unsigned sends in verify mode and enforce mode. The sandbox guard lets the server start `/usr/bin/openssl`, which checks the signatures, and no other program.

`BoardClient` (FleetAPI) signs through any `ApprovalSigner` the app passes in: the Touch ID key in the app, a `SoftwareSigner` in tests and checks. `send` names the `draft_sha256` of each draft as the card showed it (`SendRequest`, FleetModel), so a draft changed since then is refused. A refusal comes back as an `ApprovalRefusal` with its own message: cancelled, Touch ID cancelled, signature refused, draft changed, expired, replayed, unsigned, no key pinned, or a server without signed approvals.

Every sandbox copy of the server gets the patch, unless the copied server already has it.

### How the server tells the Mac app and the phone apart

By the listener a request arrives on, never by anything the request says. The Mac app, and any browser on this Mac, reach the loopback listener (`127.0.0.1`). The phone reaches the remote listener, which binds the Tailscale address and answers only the addresses on its allow list (`board_remote_clients`). On the loopback listener, sends and outward choices are checked for a Touch ID signature: in verify mode a missing one is logged and allowed, in enforce mode it is refused. The remote listener never checks signatures, so the phone sends with the page's token alone in both modes. The server refuses to start the remote listener when its allow list holds one of this Mac's own addresses, since a program on this Mac could then skip the check by going through it.

`python3 -B bench/phone_check.py` tests this on a sandbox copy of the server. Its remote listener binds this Mac's network address on a spare port for a few seconds, with only `192.0.2.10` (an address reserved for examples) allowed. A sandbox-only shim makes connections from this Mac to that listener look like they come from `192.0.2.10`, so the script can play the phone. Any other peer is refused, as on the real board.

### Touch ID on sends

Every Send, Send all and outward choice goes through `ActionStore` (FleetApp). `ApprovalPlan` (FleetModel) decides from the cards the server serves at that moment. A server without signed approvals, or a choice that is not outward, posts as before. Otherwise the app asks for Touch ID once and sends the signed request with the hashes of the drafts it named. Done, Dismiss, Snooze, saving, the Tell panel and chat never ask.

One click, then the finger. Touch ID is the only confirm: its prompt names what goes out and where (`TouchIDReason`, FleetModel), for example "Fleet is trying to send a Slack message to #team" or "send 3 replies on PR 1234". A single click on Send, an item's Send or Send all goes straight to Touch ID. The board page in a browser and on the phone keeps its two-click send. Cancelling Touch ID sends nothing and leaves the card as it was.

To print the public key for the server to pin (creates the key on first use, asks for nothing):

```sh
~/Applications/Fleet.app/Contents/MacOS/Fleet --approval-key
```

## Headless checks

The checks that compare with the web board (parity, actions, search and the side by side pictures) load the page in `fleet-bench --page`, a separate process from `bench/Runner`, so WebKit stays out of the app. `scripts/app-check.sh` builds it and names it in `CHLOE_PAGE_DRIVER`.

```sh
scripts/app-check.sh store     # new cards reach the store, across a server restart
scripts/app-check.sh notify    # the five event notification kinds, card names, quiet cards, a reply on what you are reading, relaunch and clicks
scripts/app-check.sh meeting-alerts # prep alerts 15 minutes before: schedule, move, cancel, past times, the Quest log fallback
scripts/app-check.sh prep-banner    # the prep banner on a moved clock: show, View, both snoozes, Dismiss, relaunch, moved meeting, notification click, two stacked
scripts/app-check.sh menubar   # unseen count, Dock badge equal to the bell at every step, Needs you and Quest log menu, menu bar picture
scripts/app-check.sh status-item # the menu bar item exists, visible and on screen, under its own name (checks never touch the app's)
scripts/app-check.sh bad-records # a bad card, Quest log item, waiting item and chat message are left out with their reasons, the rest loads, the decode log gets them once
scripts/app-check.sh wide-table # a long card with a wide table settles at every window and Tell panel width, and the Tell panel's width never lays the other columns out again
scripts/app-check.sh tell-chloe-panel # The Tell panel against the sidebar in a picture (glass, gutters, edges, corner), its title and close button level with the window buttons, a click on the close button, the box, the drag width and the pill's slide
scripts/app-check.sh text-size # Cmd+=, Cmd+- and Cmd+0 step the text size, and at the default and largest sizes a long card, the Tell panel, the chat and the list lay out whole
scripts/app-check.sh bell      # the title bar bell: same list as the menu, its count shown whole up to 99+, a pick opens the card or chat and marks it read until the card changes, the check marks read, Clear all across a relaunch
scripts/app-check.sh quick     # quick command: chat, clipboard image, errors, the panel's setup
scripts/app-check.sh approval-key   # a throwaway Touch ID key refuses to sign when it may not ask
scripts/app-check.sh native-parity  # every view and every card match the web board on the same server
scripts/app-check.sh native-keys    # the board from the keyboard, the menus, Cmd+E to the browser
scripts/app-check.sh native-actions # every action against the sandbox, side by side with the page
scripts/app-check.sh native-live    # new, rewritten and closed cards in place, Open Board in Browser, banner, unreachable server
scripts/app-check.sh native-speed   # open card, new card, cold start, back to the Quest log on a big board, 200-row table; writes bench/results/app-native.json
scripts/app-check.sh native-shots   # parts sheet in Light and Dark, side by side pictures in docs/screens
scripts/app-check.sh links          # notifications, menu bar, quick command and chloe:// links open the native board
scripts/app-check.sh chat-scroll    # Cmd+. shows a 200-message chat at once, at the newest message with the box focused, and it stays there through a send; the Tell panel the same, on every card it shows; a finger scroll up holds through refreshes and new notes
scripts/app-check.sh real-card-scroll   # a long card from the running board (big-alert-card, or CHLOE_SCROLL_CARD; read at run time, never saved): a trackpad and a wheel scroll up its body and its Tell panel log through fetches, then it must hold still for 3 s, and the Tell panel's height must not change with the same notes
scripts/app-check.sh settings       # every setting takes effect at once, a hotkey clash is reported
scripts/app-check.sh hang-report    # a 3 second main-thread block leaves one hang report with a readable stack, the newest 20 kept
scripts/app-check.sh choice-hang    # a choice on a long card, and on the last card of its list, keeps the main thread answering
scripts/app-check.sh main-thread-cost # each main-thread step after a fetch at 150 cards and 1,000 chat messages, under 150 ms
scripts/app-check.sh list-clipping  # on the live board (or the fixtures), cards moving between groups in Everything and a narrower and wider window leave no row shorter than its content, launched asking for scroll bars always shown, which the app must override with overlay bars
scripts/app-check.sh rerender-settles # a long card's text runs update a bounded number of times after a Tell panel reply and after a choice
scripts/app-check.sh citations      # a card from the running board with sources (recall-lobby-auto-admit, or CHLOE_CITE_CARD; read at run time, never saved): one pill per cited [n] with no link tooltip of its own, the preview after about 120 ms and not before, hidden on leaving, a click on the preview or the pill opens the source, no text sets
scripts/app-check.sh help           # the shortcut sheet against the menus, and two remapped shortcuts
scripts/app-check.sh search         # search results against the page's own, keyboard only, 500 cards timed
scripts/app-check.sh projects-web   # the page patch's Projects view against the app, other views unchanged, phone width
scripts/app-check.sh projects       # the Projects view against /api/projects, keyboard only, live
scripts/app-check.sh screens        # a picture of every screen in docs/screens/glass (CHLOE_SHOTS_PREFIX names them)
CHLOE_SHOTS_DIR=<folder> scripts/app-check.sh live-screens  # every main screen drawn from the running board (read at run time, never saved), in Dark and with macOS in Light, 1512 points wide or CHLOE_SHOTS_WIDTH, into a folder outside the checkout
scripts/key-check.sh           # the approval key survives a rebuild
```

Each check builds the app into `.build/check-app`, registers no hotkey and no menu bar item unless it tests them, quits when its script ends (however it ends) and quits on its own after 5 minutes. It starts its own sandbox copy of the board server (see Speed benchmark), works in a window placed off screen, prints one PASS or FAIL line per result and exits non-zero on any failure. No check asks for a permission or posts a real notification. Send `restart` on the sandbox's stdin (`Sandbox.restart()` in Swift) to restart its server with a new token, and `down` and `up` (`Sandbox.down()` and `up()`) to stop and start it.

The window check drives every page action through the page's own buttons and confirms each one on the server: number keys, open, save, send with its confirm click, send one item, send all, done, dismiss, reopen, snooze, a choice, the Tell panel, chat with an attachment, search and Cmd+. for chat. It also checks outside links, the file picker, recovery after a server restart and that closing the window keeps the app running. The Copy buttons are left out because they would overwrite the clipboard.

The actions check plays Touch ID with a software key the sandbox pins (`CountingSigner`), so it counts prompts and can cancel one. It sends every draft kind, cancels at Touch ID, double clicks, refetches during a slow send, saves edits and compares them with the page's own save, edits one item's To, Bcc and Subject on a card of three emails and checks the send carries them, runs Done, Dismiss, Reopen, Snooze and a choice on twin cards in the app and the page and compares the server results, checks outward choices are signed, sends card notes, waiting notes and chat messages, compares unread counts with the page, attaches files by picker, Cmd+V and drop, hits each limit and opens uploaded files. It also times 30 sends (`send_round_trip` and `send_app_share` in `bench/results/app-native.json`).

`python3 -B bench/projects_check.py` checks the projects patch (see `patches/README.md`).

## Card types and contract tests

FleetModel decodes everything `GET /api/cards` and `GET /api/chat` serve. Each object keeps the fields the app does not know in `unknownFields`, and enums accept new values as `.unknown`. `ContractReport.unknowns(in:)` lists both with their paths, so a server change shows up as a report instead of a crash.

- `Fixtures/cards/` holds one fixture card per draft kind and card state. A test runs the board's own Python validator on them (needs the fleet folder at `FLEET_ROOT`, default `~/fleet`).
- `Fixtures/api/` is what a sandbox copy of the server served for those cards. Refresh it with `python3 -B bench/sandbox.py record Fixtures/api`.
- The live contract test decodes every card on the running board with GET requests only:

```sh
FLEET_LIVE_BOARD=http://127.0.0.1:4317 scripts/check.sh --filter LiveContract
```

## Platform trial

`scripts/trial.sh` builds the app and runs its platform trial (`Fleet --trial first|rebuild|quiet`): notifications, a Secure Enclave key that needs Touch ID, the global hotkey (the quick command key, Control+Option+C by default) and the menu bar item. It rebuilds between runs to prove permission and the key survive a new build. `scripts/trial.sh quiet` does the same without any prompt. Results go to `TRIAL-RESULTS.md`.

## Speed benchmark

```sh
scripts/bench.sh                    # about 12 minutes, prints median and p95 per metric
python3 -B bench/safari_check.py    # same page in real Safari, needs a Safari window on screen
```

`bench/sandbox.py` copies the board server, its page and its shared library from the fleet folder into a new temp folder, adds the fixture cards and starts it on a spare port. It swaps the connector for a fake that answers every send in 50 ms, puts stub `gh`, `claude` and `rex` first on PATH, and runs the server under `bench/guard.py`, an audit hook that blocks any access to the real fleet folder, any write outside the sandbox, any new process and any non-local connection. When it stops it prints what the guard checked and blocked, then deletes the folder.

`fleet-bench` (in `bench/Runner`) loads the sandbox page in a WKWebView, in a window placed far off every screen, so nothing shows on the desktop. WebKit's occlusion check is turned off for that view, so the page runs as visible and is not throttled. The results file records the page visibility. The Safari spot check compares opening a card and the send round trip with real Safari (`bench/results/safari-spot-check.json`). Cold load is recorded there but not compared, because Safari keeps its web process and font cache warm between pages. `bench/measure.js` is inlined into the sandbox copy of the page only.

| Metric | Start | End |
|---|---|---|
| New card shows | a card file is renamed into the cards folder | its row is in the list |
| Open a card | click on the large fixture card | its detail is rendered and laid out |
| Send round trip | the confirming click on Send | the Sent chip shows |
| Cold load | a fresh web view with empty storage starts loading | the first card row is in the list |

The baseline is `bench/results/web-baseline.json`, with every sample kept. The native board's figures are in `bench/results/app-native.json` (from `scripts/app-check.sh native-speed`). Each native sample runs the model change and a synchronous layout and draw of the window, so it covers more than the page's DOM timing.

## Notes

Use `scripts/check.sh` for tests. The Command Line Tools keep Swift Testing in a folder SwiftPM does not search, so a plain `swift test` builds but runs no tests. The script passes the right search paths.

## Scroll log

When a log moves without you scrolling it (a jump of more than 40 points, a pin to the end, a new scroll view), the app writes one line to the system log, never one a frame. To read the last 15 minutes:

```
/usr/bin/log show --last 15m --info --predicate 'subsystem == "com.example.chloe" AND category == "scroll"'
```

(In zsh, plain `log` is a shell builtin, so give the full path.)
