# Parity audit

Run on 2026-12-07 against the bench sandbox, never the live board. Each item is a feature of the web board (`board/index.html`). Every check was run in one pass after the last Phase 5 change, and every one passed:

- native-parity 11/11, native-keys 12/12, native-actions 26/26, native-live 8/8
- notify 14/14, menubar 11/11, links 6/6
- search 4/4, projects 7/7, projects-web 6/6, help 4/4, settings 6/6, store 3/3, quick 14/14, native-shots 2/2
- `bench/phone_check.py` 18/18

## Keyboard and mouse

The keyboard pass sends real key events through the window and the menus (native-keys, native-actions, search, help, projects, quick). The mouse pass runs each control's own action against the sandbox, which is what its button runs (native-actions, menubar, links). Real pointer clicks could not be driven headless: SwiftUI publishes no accessibility tree in an off-screen window with no assistive app attached. So one short walk with the mouse stays in the user's final sitting (FIRST-RUN.md, "Final sitting").

## Checklist

| Web board item | In the app | Check |
|:---|:---|:---|
| Eight views in order, tiles with counts, Done tiles, rows with meta lines | Sidebar, same order and counts, one line a row with the count as a badge and the meta line as its tooltip, plus Projects as view 9 | native-parity |
| Everything grouped by project, Waiting grouped by person, empty texts | Same groups and texts | native-parity |
| List rows: chips, Draft ready, 2 min, Focus, Your call, Send failed, ages, updated | Same chips and meta | native-parity |
| Card detail: title, status, source, project, created and updated, Open source, sections, legacy Markdown, problems | Same fields | native-parity |
| Markdown: paragraphs, headings, lists, tables with alignment and pipes, code with Copy, quotes, inline code, links, card and Linear ids as links | Same rules (Markdown in FleetModel). Tables are drawn by AppKit and text runs by TextKit | native-parity, native-shots |
| Drafts: Slack, email (new, reply, reply all), GitHub (inline and conversation), text, multi-item | Same fields, save edits, send, send all, copy | native-actions |
| Done, Dismiss, Snooze (presets and custom), Reopen, choices | Same, keyboard and buttons | native-actions, native-keys |
| One request per action at a time, buttons disabled during a refresh | Same | native-actions |
| Touch ID on sends and outward choices | One click, then Touch ID, no confirm sheet | native-actions |
| The Tell panel on cards and waiting items, with attachments | Inspector panel, Cmd+R | native-actions |
| Chat with attachments, paste images, the agent's dots | Chat view and Cmd+. | native-actions, quick |
| Waiting detail: context, related card, also waiting | Same | native-parity |
| Search (Cmd+K), groups, snippets, keyboard | Same groups and order | search (10 queries against the page's own) |
| Keys 1 to 8, Esc, Cmd+K, Cmd+., Cmd+Return | Same keys, plus arrows, Return and menu shortcuts | native-keys, help |
| Usage ring, watcher banner, unreachable server, Updated time | Same | native-live |
| Live refresh without losing place | Same, a card leaving the view stays until the user moves | native-live |
| Card links open the card, other links the browser | Same | native-parity, links |
| Notifications (five kinds), once each, clicks | Native notifications open native views | notify, links |
| Badge in the title | Window title, Dock badge and menu bar count | menubar, native-live |
| Phone page and remote listener | Unchanged, the phone path check passes in verify and enforce mode | phone_check.py |
| Projects (with the page patch) | View 9, same fields on both | projects, projects-web |

## Deliberate exceptions

- No light theme. The app is dark only, and the Theme button has no counterpart.
- No phone layout. The phone keeps the web page.
- The system font in place of Inter.
- No chat explainer above the chat list (the user, 2026-12-07).
- No web view inside the app. Cmd+E opens the board page in the browser instead.
- Sends take one click and Touch ID, where the page asks to confirm first.
- Opening a card and the send round trip are under their targets, but slower than the web board (`docs/speed.md`).
