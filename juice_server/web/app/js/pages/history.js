// History screen: all glasses' inline SVG charts across 24 h / 7 d / 30 d.

import { get } from "../api.js";
import { h, button, title, empty } from "../ui.js";
import { garnishCanvas } from "../glass/garnish.js";
import { historyChart } from "../chart.js";
import { openGlassDetail } from "../detail.js";
import { glassName } from "../parts.js";

const RANGES = [
  [24, "24 h"],
  [168, "7 d"],
  [720, "30 d"],
];

export async function history(_, ctx) {
  ctx.setTitle("History");
  let hours = 24;
  let filterComp = "all";
  let alive = true;
  let drawer = null;

  ctx.onCleanup(() => {
    alive = false;
    drawer?.close();
  });

  const rangeBar = h("div.seg", { role: "group", "aria-label": "Time range" });
  const compBar = h("div.filter-bar");
  const grid = h("div.history-grid");
  const root = h("div.history-page", {}, title("History", rangeBar), compBar, grid);

  let shelfData = await get("/shelf");

  function drawRangeBar() {
    rangeBar.replaceChildren(
      ...RANGES.map(([hrs, label]) =>
        button(
          label,
          () => {
            hours = hrs;
            drawRangeBar();
            loadCharts();
          },
          hours === hrs ? "seg-btn on" : "seg-btn",
        ),
      ),
    );
  }

  function drawCompBar() {
    const comps = shelfData.computers || [];
    if (comps.length <= 1) {
      compBar.hidden = true;
      return;
    }
    compBar.hidden = false;
    compBar.replaceChildren(
      button(
        "All computers",
        () => {
          filterComp = "all";
          drawCompBar();
          loadCharts();
        },
        filterComp === "all" ? "pill accent" : "pill",
      ),
      ...comps.map((c) =>
        button(
          c.name,
          () => {
            filterComp = String(c.id);
            drawCompBar();
            loadCharts();
          },
          filterComp === String(c.id) ? "pill accent" : "pill",
        ),
      ),
    );
  }

  async function loadCharts() {
    const comps = (shelfData.computers || []).filter((c) => filterComp === "all" || String(c.id) === filterComp);
    const entries = [];
    for (const c of comps) {
      for (const g of c.glasses || []) {
        if (g.state === "missing" || g.hidden) continue;
        entries.push({ comp: c, glass: g });
      }
    }

    if (!entries.length) {
      grid.replaceChildren(empty("No glasses with history yet."));
      return;
    }

    const cards = entries.map(({ comp, glass }) => {
      const slot = h("div.chart-empty", {}, "Loading…");
      const pctText = glass.state === "error" ? "—" : `${Math.round(glass.percent_left ?? 0)}%`;
      const pctCls = glass.state === "low" || glass.state === "stale" ? "warn" : glass.state === "empty" ? "dim" : "";
      const card = h(
        "article.history-card",
        {},
        h(
          "div.history-card-head",
          {},
          h(
            "button.history-card-title",
            {
              type: "button",
              style: "background:none;border:none;padding:0;text-align:left;cursor:pointer",
              onclick: () => {
                drawer?.close();
                drawer = openGlassDetail({
                  glassId: glass.id,
                  initialGlass: glass,
                  computerName: comp.name,
                  settings: shelfData.settings || {},
                  onClose: () => (drawer = null),
                  onChanged: async () => {
                    shelfData = await get("/shelf");
                    if (alive) loadCharts();
                  },
                });
              },
            },
            garnishCanvas(glass.garnish || "none", 32),
            h("div", {}, h("h3", {}, glassName(glass)), h("small", {}, comp.name)),
          ),
          h("span.history-pct", { class: pctCls }, pctText),
        ),
        slot,
      );
      return { glass, card, slot };
    });

    grid.replaceChildren(...cards.map((x) => x.card));

    const myHours = hours;
    await Promise.all(
      cards.map(async ({ glass, slot }) => {
        try {
          const hist = await get(`/glasses/${encodeURIComponent(glass.id)}/history?hours=${myHours}`);
          if (!alive || hours !== myHours) return;
          slot.replaceWith(
            historyChart({
              windows: hist.windows || [],
              colors: glass.colors || [],
              hours: myHours,
              height: 158,
              compact: true,
            }),
          );
        } catch {
          if (alive && hours === myHours) {
            slot.textContent = "Could not load history.";
          }
        }
      }),
    );
  }

  drawRangeBar();
  drawCompBar();
  await loadCharts();

  ctx.on("shelf", async () => {
    try {
      shelfData = await get("/shelf");
      if (alive) loadCharts();
    } catch {}
  });

  return root;
}
