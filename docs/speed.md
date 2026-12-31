# Speed report

Measured on the user's MacBook Pro, last run on 2026-12-08 after the Quest log fix, (macOS 26.7.3) against the bench sandbox, never the live board. The web figures are the phase 0 baseline in `bench/results/web-baseline.json` (the web board in a WKWebView). The app figures are in `bench/results/app-native.json`, written by `scripts/app-check.sh native-speed` (open card, new card, cold load, cold launch) and `scripts/app-check.sh native-actions` (send). All figures are in milliseconds.

| Metric | App median | App p95 | Web median | Web p95 | Target | Result |
|:---|---:|---:|---:|---:|:---|:---|
| New card shows | 78.4 | 95.4 | 7989.5 | 18853.2 | 1 s | app faster, target met |
| Open a card | 47.3 | 54.2 | 5.0 | 5.0 | 100 ms | target met, web faster (plain stacks since 2026-12-08) |
| Back to the Quest log, first card the size of the user's biggest | 226.5 | 265.9 | none | none | 100 ms | over the target, was 431.2 median, 120.0 with a lazy Tell panel that moved while the user scrolled |
| Send round trip | 92.7 | 100.7 | 73.5 | 91.0 | server time plus 50 ms | target met (app share p95 28.5), web faster |
| Cold load (board built in a running process) | 199.8 | 246.5 | 273.9 | 428.0 | none | app faster |
| Cold launch (process start to first board drawn) | 377.9 | 422.6 | none | none | 1.5 s | target met |

## What changed for opening a card

Before this issue a card opened in 86.5 ms median and 103.5 ms at the 95th percentile, over the 100 ms target. Sampling showed almost all of it in SwiftUI layout of the detail, and the large brief's two tables (about 40 rows) were the biggest part, one SwiftUI view per cell.

- Tables are now drawn by one AppKit view (`TableGridView`), with links in cells still opening on a click.
- Runs of paragraphs, headings and lists are drawn by TextKit 2 in one text view (`TextRunView`). Code blocks and quotes stay SwiftUI.
- The detail's stacks were lazy, so blocks below the fold were laid out when they scrolled in.

The large brief went from about 100 ms to about 36 ms, and the median over the test cards from 86.5 to about 31 ms.

On 2026-12-08 the app froze twice inside SwiftUI's lazy stack placement (a card rewritten while open, then a plain refetch with a long card selected), so the detail and its Markdown are plain stacks again. Every block is laid out when a card opens: 62.3 ms median and 71.4 ms p95, still under the target.

## What is still slower than the web board

- Opening a card. About 13 ms is the list and the rest of the window updating for the new selection, and the detail's own SwiftUI views take the rest. The web figure (5 ms) is the page's DOM update only. The native figure includes a full synchronous layout and draw of the window. Closing the rest of the gap would mean moving the whole detail to AppKit, which this issue did not do.
- The send round trip. The app signs each send for Touch ID (a software key plays it in the check) and the server checks the signature, which the unsigned web baseline does not do. The app's own share past the server stays under the 50 ms target.

## Going back to the Quest log

The user felt a lag going back to the Quest log on 2026-12-08. The switch opens the Quest log's first card, and theirs was the biggest card on the board (24 KB: five code blocks, a table, a 2.8 KB draft and a 7.6 KB Tell panel thread). With that card and 340 others the switch took 369 ms median. The speed check now measures it from Everything, Waiting on people and the chat, on a synthetic card of the same shape (`NativeSpeedCheck.bigCard`).

- Card ids in text became links by searching every text run once per card on the board, about 350 searches a run. The text is now split into words once and each word looked up (`Linker`, FleetModel). Building the card's detail went from 47 to 3 ms.
- The Tell panel log laid out every note. It was made lazy, like the full chat, so only the notes on screen were laid out. That was undone the same day: a lazy log guesses the height of notes off screen and corrects it as they come into view, and a log anchored to its end moved by each correction while the user scrolled up (on a real alert card with 19 notes, the height swung 12 to 26 points mid-scroll). The Tell panel is laid out whole again, and the switch with the biggest card went back up to about 225 ms median. The check's bound is 250 ms median until the detail is laid out in steps.
- A text view remembers its height at each width SwiftUI asks for, not only the last one.

On the synthetic card the switch went from 431.2 to 120.0 ms median with the lazy log, and is about 225 ms with the Tell panel laid out whole. A card of normal size switches in about 50 ms. The biggest card stays over 100 ms because every block of its found is laid out when it opens. Getting under would mean laying the detail out in steps, which the 2026-12-08 freezes argue against without a repro.

So the target criterion is met on every metric but the Quest log switch with the biggest card, and the "at or below the web board" criterion is met for new card and cold load only.
