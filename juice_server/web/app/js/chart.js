// Inline SVG history chart of percent left per window. Crisp at any size, shows refill jumps clearly.

import { h } from "./ui.js";
import { chartAxisLabel, when } from "./time.js";

const NS = "http://www.w3.org/2000/svg";

function svgEl(tag, attrs = {}) {
  const el = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v != null) el.setAttribute(k, String(v));
  }
  return el;
}

const FALLBACK_COLORS = ["#FF6F91", "#7FE0C4", "#FFC24B", "#9F8CFF"];

function seriesColors(glassColors, count) {
  const c1 = glassColors?.[0] || FALLBACK_COLORS[0];
  const c2 = glassColors?.[1] || null;
  if (count === 1) return [c1];
  if (count === 2) return [c1, c2 || "#E6E0E2"];
  return [c1, c2 || "#7FE0C4", "#FFC24B", "#B8A8FF"];
}

export function historyChart({ windows = [], colors = [], hours = 24, height = 172, compact = false }) {
  const valid = windows.filter((w) => Array.isArray(w.points) && w.points.length > 0);
  if (!valid.length) {
    return h("div.chart-empty", {}, "No history yet for this range.");
  }

  const allTs = [];
  for (const w of valid) {
    for (const p of w.points) allTs.push(new Date(p.at).getTime());
  }
  const now = Date.now();
  const minT = Math.min(...allTs, now - hours * 3600e3);
  const maxT = Math.max(...allTs, now);
  const spanT = Math.max(60e3, maxT - minT);

  const W = 620;
  const H = height;
  const padL = compact ? 30 : 34;
  const padR = 12;
  const padT = 12;
  const padB = compact ? 22 : 26;
  const plotW = W - padL - padR;
  const plotH = H - padT - padB;

  const xOf = (t) => padL + ((t - minT) / spanT) * plotW;
  const yOf = (pct) => padT + (1 - Math.max(0, Math.min(100, pct)) / 100) * plotH;

  const svg = svgEl("svg", {
    viewBox: `0 0 ${W} ${H}`,
    class: "history-svg",
    role: "img",
    "aria-label": `Usage history over ${hours} hours`,
  });

  // horizontal grid lines at 0, 50, 100
  for (const tick of [0, 50, 100]) {
    const y = yOf(tick);
    svg.append(
      svgEl("line", {
        x1: padL,
        y1: y,
        x2: W - padR,
        y2: y,
        stroke: tick === 0 ? "rgba(255,255,255,0.14)" : "rgba(255,255,255,0.06)",
        "stroke-dasharray": tick === 50 ? "3 4" : undefined,
        "stroke-width": 1,
      }),
    );
    const label = svgEl("text", {
      x: padL - 6,
      y: y + 3.5,
      "text-anchor": "end",
      fill: "#7D6F74",
      "font-size": 10,
      "font-family": "ui-monospace, Menlo, monospace",
    });
    label.textContent = `${tick}%`;
    svg.append(label);
  }

  // time axis labels
  const xTicks = compact ? 3 : 4;
  for (let i = 0; i < xTicks; i++) {
    const t = minT + (spanT * i) / (xTicks - 1);
    const x = xOf(t);
    const lbl = svgEl("text", {
      x,
      y: H - 5,
      "text-anchor": i === 0 ? "start" : i === xTicks - 1 ? "end" : "middle",
      fill: "#7D6F74",
      "font-size": 10,
      "font-family": "ui-monospace, Menlo, monospace",
    });
    lbl.textContent = chartAxisLabel(t, hours);
    svg.append(lbl);
  }

  const palette = seriesColors(colors, valid.length);
  const legendItems = [];

  valid.forEach((w, idx) => {
    const col = palette[idx % palette.length];
    const pts = [...w.points]
      .map((p) => ({ t: new Date(p.at).getTime(), v: Number(p.percent_left ?? 0), at: p.at }))
      .sort((a, b) => a.t - b.t);

    if (pts.length === 1) {
      svg.append(
        svgEl("circle", {
          cx: xOf(pts[0].t),
          cy: yOf(pts[0].v),
          r: 3.5,
          fill: col,
        }),
      );
    } else {
      let d = "";
      for (let i = 0; i < pts.length; i++) {
        const x = xOf(pts[i].t);
        const y = yOf(pts[i].v);
        d += i === 0 ? `M${x.toFixed(1)},${y.toFixed(1)}` : ` L${x.toFixed(1)},${y.toFixed(1)}`;
      }
      // soft subtle fill under primary window only
      if (idx === 0) {
        const areaD = `${d} L${xOf(pts[pts.length - 1].t).toFixed(1)},${yOf(0).toFixed(1)} L${xOf(pts[0].t).toFixed(1)},${yOf(0).toFixed(1)} Z`;
        svg.append(
          svgEl("path", {
            d: areaD,
            fill: col,
            "fill-opacity": 0.08,
          }),
        );
      }
      svg.append(
        svgEl("path", {
          d,
          fill: "none",
          stroke: col,
          "stroke-width": idx === 0 ? 2.2 : 1.5,
          "stroke-opacity": idx === 0 ? 0.95 : 0.65,
          "stroke-dasharray": idx === 0 ? undefined : "4 3",
          "stroke-linejoin": "round",
          "stroke-linecap": "round",
        }),
      );
      // Mark big upward refill jumps clearly
      for (let i = 1; i < pts.length; i++) {
        if (pts[i].v - pts[i - 1].v >= 25) {
          svg.append(
            svgEl("circle", {
              cx: xOf(pts[i].t),
              cy: yOf(pts[i].v),
              r: 2.8,
              fill: "#120E10",
              stroke: "#7FE0C4",
              "stroke-width": 1.6,
            }),
          );
        }
      }
      // Latest dot
      const last = pts[pts.length - 1];
      svg.append(
        svgEl("circle", {
          cx: xOf(last.t),
          cy: yOf(last.v),
          r: 3.2,
          fill: col,
          stroke: "#120E10",
          "stroke-width": 1.2,
        }),
      );
    }

    const last = pts[pts.length - 1];
    legendItems.push(
      h(
        "span.chart-legend-item",
        {},
        h("span.legend-line", {
          style: `background:${col};${idx > 0 ? "border-top:1px dashed " + col + ";background:transparent;height:0" : ""}`,
        }),
        h("span", {}, `${w.title || w.id} · ${Math.round(last.v)}%`),
      ),
    );
  });

  // Hover tooltip readout
  const tip = h("div.chart-tip", { hidden: true });
  const cursorLine = svgEl("line", {
    x1: 0,
    y1: padT,
    x2: 0,
    y2: padT + plotH,
    stroke: "rgba(255,255,255,0.22)",
    "stroke-width": 1,
    visibility: "hidden",
  });
  svg.append(cursorLine);

  const wrap = h("div.chart-wrap", {}, svg, tip, legendItems.length ? h("div.chart-legend", {}, legendItems) : null);

  svg.addEventListener("pointermove", (e) => {
    const r = svg.getBoundingClientRect();
    const vx = ((e.clientX - r.left) / Math.max(1, r.width)) * W;
    const frac = Math.max(0, Math.min(1, (vx - padL) / plotW));
    const targetT = minT + frac * spanT;
    const snapX = padL + frac * plotW;
    cursorLine.setAttribute("x1", String(snapX));
    cursorLine.setAttribute("x2", String(snapX));
    cursorLine.setAttribute("visibility", "visible");

    const lines = [];
    valid.forEach((w, idx) => {
      let best = w.points[0];
      let bestD = Infinity;
      for (const p of w.points) {
        const d = Math.abs(new Date(p.at).getTime() - targetT);
        if (d < bestD) {
          bestD = d;
          best = p;
        }
      }
      if (best) {
        lines.push(`${w.title || w.id}: ${Math.round(best.percent_left ?? 0)}%`);
      }
    });
    tip.textContent = `${when(targetT)} · ${lines.join(" · ")}`;
    tip.hidden = false;
  });
  svg.addEventListener("pointerleave", () => {
    cursorLine.setAttribute("visibility", "hidden");
    tip.hidden = true;
  });

  return wrap;
}
