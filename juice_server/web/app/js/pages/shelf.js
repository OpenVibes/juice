// Shelf screen: newest 3 feed events strip + one bar-counter section per computer.
// Updates ShelfStage canvases in place on SSE so level changes ease, slosh, and pour smoothly.

import { get, patch, post } from "../api.js";
import { h, button, link, empty, toast } from "../ui.js";
import { createShelfStage, triggerPour } from "../glass/shelf.js";
import { openGlassDetail } from "../detail.js";
import { eventIcon, EVENT_META, glassName, osGlyph, refreshIcon } from "../parts.js";
import { ago } from "../time.js";

function latestFetchedAt(comp) {
  const times = (comp.glasses || [])
    .map((g) => (g.fetched_at ? new Date(g.fetched_at).getTime() : 0))
    .filter(Boolean);
  if (times.length) return new Date(Math.max(...times)).toISOString();
  return comp.last_seen || null;
}

export async function shelf(_, ctx) {
  ctx.setTitle("Shelf");
  const root = h("div.shelf-page");
  const strip = h("div.feed-strip");
  const stack = h("div.shelf-stack");
  root.append(strip, stack);

  const stages = new Map(); // computer.id -> { card, metaEl, updatedEl, hiddenBar, stage }
  const refreshingSet = new Set();
  let currentData = null;
  let drawer = null;
  let alive = true;

  ctx.onCleanup(() => {
    alive = false;
    drawer?.close();
    for (const s of stages.values()) s.stage?.destroy();
    stages.clear();
  });

  function renderStrip(events) {
    const newest = [...(events || [])].slice(-3).reverse();
    if (!newest.length) {
      strip.hidden = true;
      return;
    }
    strip.hidden = false;
    strip.replaceChildren(
      ...newest.map((ev) => {
        const meta = EVENT_META[ev.type] || { cls: "" };
        return h(
          "button.strip-chip",
          {
            type: "button",
            class: meta.cls,
            onclick: () => {
              if (ev.glass_id) openGlass(ev.glass_id);
              else location.hash = "#/feed";
            },
          },
          eventIcon(ev.type),
          h("span.strip-text", {}, ev.title || ev.body || ev.type),
          h("span.strip-time", {}, ago(ev.at)),
        );
      }),
      link("All events →", "feed", "strip-more"),
    );
  }

  function findGlass(glassId) {
    for (const c of currentData?.computers || []) {
      const g = (c.glasses || []).find((x) => x.id === glassId);
      if (g) return { glass: g, computer: c };
    }
    return null;
  }

  function updateSelectionHighlights(selId) {
    for (const entry of stages.values()) {
      entry.stage?.update({ selectedId: selId || null });
    }
  }

  function openGlass(glassId) {
    const found = findGlass(glassId);
    if (drawer) drawer.close();
    updateSelectionHighlights(glassId);
    drawer = openGlassDetail({
      glassId,
      initialGlass: found?.glass || null,
      computerName: found?.computer?.name || "",
      settings: currentData?.settings || {},
      onClose: () => {
        drawer = null;
        updateSelectionHighlights(null);
      },
      onChanged: () => {
        loadShelf();
      },
    });
  }

  async function refreshComputer(comp) {
    refreshingSet.add(comp.id);
    const entry = stages.get(comp.id);
    entry?.stage?.update({ refreshing: true });
    try {
      await post("/refresh", { computer_id: comp.id });
      const visibleIds = (comp.glasses || [])
        .filter((g) => !g.hidden && g.state !== "missing" && g.state !== "error")
        .map((g) => g.id);
      triggerPour(visibleIds);
      toast(`Refreshing ${comp.name}…`);
    } catch (err) {
      toast(err.message);
    } finally {
      setTimeout(() => {
        refreshingSet.delete(comp.id);
        stages.get(comp.id)?.stage?.update({ refreshing: false });
      }, 1800);
    }
  }

  function syncShelf(data) {
    currentData = data;
    const computers = data?.computers || [];
    const settings = data?.settings || {};

    if (!computers.length) {
      for (const s of stages.values()) {
        s.stage?.destroy();
        s.card.remove();
      }
      stages.clear();
      stack.replaceChildren(
        h(
          "div.empty-hero",
          {},
          h("h2", {}, "No computers yet"),
          h("p.muted", {}, "Create a reporter key in Settings and run the reporter on a computer to fill your shelf."),
          link("Open Settings", "settings", "btn primary"),
        ),
      );
      return;
    }

    // Remove empty hero if present
    stack.querySelector(".empty-hero")?.remove();

    const aliveIds = new Set(computers.map((c) => c.id));
    for (const [id, entry] of stages.entries()) {
      if (!aliveIds.has(id)) {
        entry.stage?.destroy();
        entry.card.remove();
        stages.delete(id);
      }
    }

    computers.forEach((comp) => {
      const visible = (comp.glasses || []).filter((g) => !g.hidden);
      const hidden = (comp.glasses || []).filter((g) => g.hidden);
      const latest = latestFetchedAt(comp);
      const updatedStr = latest ? `updated ${ago(latest)}` : comp.online ? "online" : "offline";

      let entry = stages.get(comp.id);
      if (!entry) {
        const titleEl = h("h2", {}, comp.name);
        const dotEl = h("span.online-dot", { class: comp.online ? "on" : "", title: comp.online ? "Online" : "Offline" });
        const osEl = osGlyph(comp.os);
        const updatedEl = h("span", {}, updatedStr);
        const metaEl = h("div.computer-meta", {}, updatedEl);
        const refBtn = button(
          [refreshIcon(14), h("span", {}, "Refresh")],
          () => refreshComputer(entry.comp),
          "quiet small",
        );
        const head = h(
          "div.computer-head",
          {},
          h("div.computer-id", {}, dotEl, osEl, titleEl),
          h("div.computer-actions", {}, metaEl, refBtn),
        );

        const stage = visible.length
          ? createShelfStage({
              glasses: visible,
              settings,
              selectedId: drawer?.id || null,
              refreshing: refreshingSet.has(comp.id),
              onSelect: (g) => openGlass(g.id),
            })
          : null;

        const hiddenBar = h("div.hidden-bar", { hidden: true });
        const emptySlot = h("div.empty", { hidden: visible.length > 0 }, "All glasses on this computer are hidden.");
        const card = h("section.computer-card", {}, head, stage ? stage.el : emptySlot, hiddenBar);
        stack.append(card);
        entry = { card, head, titleEl, dotEl, updatedEl, stage, emptySlot, hiddenBar, comp };
        stages.set(comp.id, entry);
      } else {
        entry.comp = comp;
        entry.titleEl.textContent = comp.name;
        entry.dotEl.className = comp.online ? "online-dot on" : "online-dot";
        entry.dotEl.title = comp.online ? "Online" : "Offline";
        entry.updatedEl.textContent = updatedStr;

        if (visible.length && entry.stage) {
          entry.stage.update({
            glasses: visible,
            settings,
            selectedId: drawer?.id || null,
            refreshing: refreshingSet.has(comp.id),
          });
          entry.emptySlot.hidden = true;
        } else if (visible.length && !entry.stage) {
          const stage = createShelfStage({
            glasses: visible,
            settings,
            selectedId: drawer?.id || null,
            refreshing: refreshingSet.has(comp.id),
            onSelect: (g) => openGlass(g.id),
          });
          entry.emptySlot.replaceWith(stage.el);
          entry.stage = stage;
        } else if (!visible.length && entry.stage) {
          entry.stage.destroy();
          entry.stage.el.replaceWith(entry.emptySlot);
          entry.emptySlot.hidden = false;
          entry.stage = null;
        }
      }

      // Sync hidden glasses bar
      if (hidden.length) {
        entry.hiddenBar.hidden = false;
        entry.hiddenBar.replaceChildren(
          h("span.dim", {}, "Hidden:"),
          ...hidden.map((hg) =>
            button(
              `+ ${glassName(hg)}`,
              async () => {
                await patch(`/glasses/${encodeURIComponent(hg.id)}`, { hidden: false });
                toast(`${glassName(hg)} back on shelf.`);
                await loadShelf();
              },
              "hidden-chip",
              { title: `Unhide ${glassName(hg)}` },
            ),
          ),
        );
      } else {
        entry.hiddenBar.hidden = true;
      }

      // Keep open drawer in sync with live SSE updates
      if (drawer) {
        const g = (comp.glasses || []).find((x) => x.id === drawer.id);
        if (g) drawer.updateGlass(g);
      }
    });
  }

  async function loadShelf() {
    if (!alive) return;
    const data = await get("/shelf");
    if (!alive) return;
    syncShelf(data);
  }

  async function loadFeed() {
    if (!alive) return;
    try {
      const f = await get("/feed?limit=3");
      if (alive) renderStrip(f.events || []);
    } catch {}
  }

  const [shelfData, feedData] = await Promise.all([
    get("/shelf"),
    get("/feed?limit=3").catch(() => ({ events: [] })),
  ]);
  if (!alive) return root;

  syncShelf(shelfData);
  renderStrip(feedData.events || []);

  // Live SSE updates (debounced slightly so bursts coalesce smoothly)
  let shelfTimer = null;
  const scheduleShelf = () => {
    clearTimeout(shelfTimer);
    shelfTimer = setTimeout(() => loadShelf().catch(() => {}), 180);
  };
  ctx.on("shelf", scheduleShelf);
  ctx.on("connected", () => {
    scheduleShelf();
    loadFeed();
  });
  ctx.on("feed", () => loadFeed());

  // Keep relative countdowns & "updated X ago" fresh every 30s
  ctx.every(30000, () => {
    if (!alive || !currentData) return;
    for (const c of currentData.computers || []) {
      const entry = stages.get(c.id);
      const latest = latestFetchedAt(c);
      if (entry && latest) entry.updatedEl.textContent = `updated ${ago(latest)}`;
      entry?.stage?.update({});
    }
    loadFeed();
  });

  // Open deep-linked glass from ⌘K or Feed (`#/shelf?glass=3:claude`)
  const wantedGlass = ctx.query.get("glass");
  if (wantedGlass) {
    setTimeout(() => {
      if (alive) openGlass(wantedGlass);
    }, 60);
  }

  return root;
}
