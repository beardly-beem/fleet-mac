/* Benchmark hooks for the board page. bench/sandbox.py inlines this file into the sandbox copy
   of the page only. It runs after the page's own script, so it can use the page's globals
   (cards, selected, switchView, api, refresh). Each measure ends when the DOM shows the result
   and layout is forced, so the numbers hold whether or not the window is on screen. */
(() => {
  const list = document.getElementById("list");
  const detail = document.getElementById("detail");
  const layout = () => { detail.getBoundingClientRect(); return document.body.offsetHeight; };

  /* Resolves with performance.now() once check() is true, checking after every DOM change. */
  function when(root, check, timeoutMs = 30000) {
    return new Promise((resolve, reject) => {
      if (check()) return resolve(performance.now());
      const timer = setTimeout(() => { obs.disconnect(); reject(new Error("timed out")); }, timeoutMs);
      const obs = new MutationObserver(() => {
        if (check()) { obs.disconnect(); clearTimeout(timer); resolve(performance.now()); }
      });
      obs.observe(root, { childList: true, subtree: true, characterData: true, attributes: true });
    });
  }
  const itemIn = (id) => list.querySelector(`[data-id="${CSS.escape(id)}"]`);
  const titleShown = (id) => {
    const c = cards.find((x) => x.id === id);
    const h = detail.querySelector(".d-title");
    return c && h && h.textContent === c.title;
  };
  const statusChip = () => { const chip = detail.querySelector(".d-meta .chip"); return chip ? chip.textContent : ""; };

  const bench = {
    firstList: null,       // Date.now() when the first card row is in the list
    seen: {},              // card id -> Date.now() when its row appeared
    visibility: () => document.visibilityState,

    /* Watch for a card row that does not exist yet. */
    arm(id) {
      when(list, () => itemIn(id), 120000).then(() => { bench.seen[id] = Date.now(); }, () => {});
    },

    async showEverything() {
      if (!list.querySelector('[data-view="all"].on')) switchView("all");
      await when(list, () => list.querySelector('[data-view="all"].on'));
    },

    /* Click a card row. Ends when its title is in the detail and layout is done. */
    async openCard(id) {
      const row = itemIn(id);
      if (!row) throw new Error(`no row for ${id}`);
      const t0 = performance.now();
      row.click();
      await when(detail, () => titleShown(id));
      layout();
      return performance.now() - t0;
    },

    /* On the selected card: click Send, then time from the confirming click to the Sent chip. */
    async sendRoundTrip(id) {
      if (selected !== id) await bench.openCard(id);
      await when(detail, () => { const b = document.getElementById("send"); return b && !b.disabled && statusChip() === "Needs you"; });
      const button = document.getElementById("send");
      button.click();  // arms "Confirm send"
      const t0 = performance.now();
      document.getElementById("send").click();
      await when(detail, () => statusChip() === "Sent");
      layout();
      return performance.now() - t0;
    },

    async reopen(id) {
      await api(`/api/cards/${encodeURIComponent(id)}/reopen`, {});
      await refresh(true);
    },

    /* Safari spot check: run the engine-bound metrics in place and post them to the receiver. */
    async safari(receiver, runs) {
      await when(list, () => bench.firstList !== null, 60000);
      const out = { cold_load_ms: [bench.firstList - performance.timeOrigin], open_card_ms: [], send_round_trip_ms: [],
                    visibility: document.visibilityState, user_agent: navigator.userAgent };
      await bench.showEverything();
      for (let i = 0; i < runs; i++) {
        await bench.openCard("fx-slack-thread");
        out.open_card_ms.push(await bench.openCard("fx-big-brief"));
      }
      for (let i = 0; i < runs; i++) {
        out.send_round_trip_ms.push(await bench.sendRoundTrip("fx-bench-send"));
        await bench.reopen("fx-bench-send");
      }
      navigator.sendBeacon(receiver, JSON.stringify(out));
      setTimeout(() => location.replace("about:blank"), 500);
    },
  };
  window.__bench = bench;

  when(list, () => list.querySelector(".item, .qitem"), 60000).then(() => { bench.firstList = Date.now(); }, () => {});

  const m = location.hash.match(/bench-safari=(\d+)&runs=(\d+)/);
  if (m) bench.safari(`http://127.0.0.1:${m[1]}/result`, Number(m[2]));
})();
