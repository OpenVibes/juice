// Interactive, retina-sharp bar-counter shelf renderer for one computer's glasses.
// Draws the dark bar backdrop, soft reflections (masked via offscreen canvas), animated glasses,
// and labels underneath. Smoothly eases level changes with a gentle slosh & optional pour stream.

import { BRAND, GlassGeo, JColor, clamp, h01, hashSeed } from "./geo.js";
import { drawGlass } from "./painter.js";
import { countdown, ago } from "../time.js";

const ROUND_FONT = '"SF Pro Rounded", ui-rounded, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif';
const MONO_FONT = 'ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace';
const reducedMotion = () => window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

const stateCache = new Map(); // glass.id -> animated state { level, target, vel, slosh, foam, pour, rimGlow, lastPct, lift, tilt, hoverX, ripple }

function getAnim(g) {
  const pct = g.percent_left ?? null;
  const target = g.state === "missing" || g.state === "empty" ? 0 : pct != null ? clamp(pct / 100, 0, 1) : 0;
  let a = stateCache.get(g.id);
  if (!a) {
    a = {
      level: target,
      target,
      vel: 0,
      slosh: 0,
      surf: 0,
      surfVel: 0,
      foam: 0,
      pour: null,
      pourStart: 0,
      rimGlow: 0,
      lift: 0,
      targetLift: 0,
      tilt: 0,
      hoverX: null,
      ripple: 0,
      lastPct: pct,
      lastState: g.state,
    };
    stateCache.set(g.id, a);
    return a;
  }

  // Trigger gentle slosh / pour when the reading changes live.
  if (pct !== a.lastPct || g.state !== a.lastState) {
    const prev = a.target;
    const nowT = performance.now() / 1000;
    if (pct != null && a.lastPct != null && Math.abs(pct - a.lastPct) >= 0.4) {
      const delta = target - prev;
      a.slosh = Math.min(8.5, Math.max(a.slosh, 2.2 + Math.abs(delta) * 14));
      a.surfVel += clamp(delta * 1.4, -0.5, 0.5);
      if (delta >= 0.06) {
        a.pour = 0;
        a.pourStart = nowT;
        a.foam = Math.min(1, a.foam + 0.55);
        a.rimGlow = 1;
      }
    } else if (a.lastState === "empty" && g.state === "ok") {
      a.pour = 0;
      a.pourStart = nowT;
      a.foam = 0.7;
      a.rimGlow = 1;
      a.slosh = 6;
    }
    a.target = target;
    a.lastPct = pct;
    a.lastState = g.state;
  }
  return a;
}

export function triggerPour(glassIds) {
  const nowT = performance.now() / 1000;
  for (const id of glassIds) {
    const a = stateCache.get(id);
    if (!a) continue;
    a.pour = 0;
    a.pourStart = nowT;
    a.slosh = Math.max(a.slosh, 5);
    a.foam = Math.max(a.foam, 0.55);
    a.rimGlow = 0.9;
  }
}

export function triggerSlosh(glassId) {
  const a = stateCache.get(glassId);
  if (!a) return;
  a.slosh = Math.max(a.slosh, 5.5);
  a.surfVel += 0.35;
}

function drawBackdrop(ctx, width, height, counterTop, baseY, u) {
  // base warm wall gradient
  ctx.fillStyle = "#120E10";
  ctx.fillRect(0, 0, width, height);

  const wallPool = ctx.createRadialGradient(
    width * 0.5,
    Math.max(40, counterTop * 0.6),
    0,
    width * 0.5,
    Math.max(40, counterTop * 0.6),
    Math.max(width, height) * 0.65,
  );
  wallPool.addColorStop(0, "rgba(58,30,40,0.52)");
  wallPool.addColorStop(0.55, "rgba(36,21,25,0.22)");
  wallPool.addColorStop(1, "rgba(18,14,16,0)");
  ctx.fillStyle = wallPool;
  ctx.fillRect(0, 0, width, counterTop + 4);

  // subtle out-of-focus bokeh circles
  const bokehCols = [
    JColor.hex("#FF6F91"),
    JColor.hex("#FFB454"),
    JColor.hex("#7FE0C4"),
    JColor.hex("#FF8A5C"),
    JColor.hex("#9F8CFF"),
  ];
  const bSeed = hashSeed("bokeh");
  const top = Math.max(40, counterTop - 16);
  for (let k = 0; k < 10; k++) {
    const bx = h01(bSeed, k * 3) * width;
    const by = (0.14 + 0.6 * h01(bSeed, k * 3 + 1)) * top;
    const r = (16 + 42 * h01(bSeed, k * 3 + 2)) * Math.max(0.65, u);
    const c = bokehCols[k % bokehCols.length];
    const bg = ctx.createRadialGradient(bx, by, r * 0.2, bx, by, r);
    bg.addColorStop(0, c.css(0.08));
    bg.addColorStop(0.55, c.css(0.04));
    bg.addColorStop(1, c.css(0));
    ctx.fillStyle = bg;
    ctx.beginPath();
    ctx.arc(bx, by, r, 0, Math.PI * 2);
    ctx.fill();
  }

  // bar counter surface
  const cGrad = ctx.createLinearGradient(0, counterTop, 0, height);
  cGrad.addColorStop(0, "#241A1E");
  cGrad.addColorStop(0.45, "#1A1215");
  cGrad.addColorStop(1, "#130E10");
  ctx.fillStyle = cGrad;
  ctx.fillRect(0, counterTop, width, height - counterTop);

  // subtle warm pool on counter
  ctx.save();
  ctx.translate(width / 2, baseY);
  ctx.scale(1, 0.24);
  const pr = width * 0.62;
  const pGrad = ctx.createRadialGradient(0, 0, 0, 0, 0, pr);
  pGrad.addColorStop(0, "rgba(90,42,58,0.34)");
  pGrad.addColorStop(1, "rgba(90,42,58,0)");
  ctx.fillStyle = pGrad;
  ctx.beginPath();
  ctx.arc(0, 0, pr, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();

  // faint horizontal wood/stone grain lines
  const gSeed = hashSeed("counter");
  ctx.lineWidth = 1;
  for (let k = 0; k < 22; k++) {
    const y = counterTop + 3 + h01(gSeed, k) * Math.max(20, height - counterTop);
    const x0 = h01(gSeed, k + 50) * width * 0.55;
    const len = width * (0.25 + 0.6 * h01(gSeed, k + 90));
    ctx.beginPath();
    ctx.moveTo(x0, y);
    ctx.lineTo(Math.min(width, x0 + len), y + h01(gSeed, k + 120) * 1.4 - 0.7);
    ctx.strokeStyle = `rgba(255,255,255,${(0.012 + 0.011 * h01(gSeed, k + 150)).toFixed(4)})`;
    ctx.stroke();
  }

  // wall shadow + counter front bevel highlight
  const sh = ctx.createLinearGradient(0, counterTop - 14, 0, counterTop);
  sh.addColorStop(0, "rgba(0,0,0,0)");
  sh.addColorStop(1, "rgba(0,0,0,0.32)");
  ctx.fillStyle = sh;
  ctx.fillRect(0, counterTop - 14, width, 14);

  ctx.fillStyle = "rgba(90,64,72,0.72)";
  ctx.fillRect(0, counterTop, width, 1.2);

  const bev = ctx.createLinearGradient(0, counterTop + 1.2, 0, counterTop + 11);
  bev.addColorStop(0, "rgba(255,255,255,0.06)");
  bev.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = bev;
  ctx.fillRect(0, counterTop + 1.2, width, 10);
}

function drawLabel(ctx, g, x, labelTop, lu, slotW, showAccounts, c1, isRefreshing, time) {
  const nameText = g.custom_name || g.name || g.provider_id;
  const cream = BRAND.cream.css();
  const dim = BRAND.dim.css();
  const amber = BRAND.amber.css();
  let y = labelTop;

  // row 1: colour dot + name (+ spinner if refreshing)
  const nameSize = 15.5 * lu;
  const nameH = 20 * lu;
  ctx.font = `600 ${nameSize}px ${ROUND_FONT}`;
  const maxNameW = Math.max(40, slotW - 28 * lu);
  let label = nameText;
  if (ctx.measureText(label).width > maxNameW) {
    while (label.length > 2 && ctx.measureText(label + "…").width > maxNameW) {
      label = label.slice(0, -1);
    }
    label += "…";
  }
  const nw = ctx.measureText(label).width;
  const dot = 7 * lu;
  const gap = 5.5 * lu;
  const spin = isRefreshing ? 11 * lu : 0;
  const total = dot + gap + nw + (isRefreshing ? gap + spin : 0);
  let cx = x - total / 2;
  const cy = y + nameH / 2;

  ctx.beginPath();
  ctx.arc(cx + dot / 2, cy, dot / 2, 0, Math.PI * 2);
  ctx.fillStyle = c1.css(g.state === "missing" ? 0.35 : 1);
  ctx.fill();
  cx += dot + gap;

  ctx.fillStyle = g.state === "missing" ? dim : cream;
  ctx.textAlign = "left";
  ctx.textBaseline = "middle";
  ctx.fillText(label, cx, cy);

  if (isRefreshing) {
    const sx = cx + nw + gap + spin / 2;
    ctx.beginPath();
    const a0 = time * 6.0;
    ctx.arc(sx, cy, spin / 2 - 1, a0, a0 + 4.2);
    ctx.strokeStyle = "rgba(244,237,239,0.75)";
    ctx.lineWidth = 1.6;
    ctx.lineCap = "round";
    ctx.stroke();
  }
  y += nameH + 1.5 * lu;

  if (g.state === "missing") {
    ctx.font = `400 ${11 * lu}px ${MONO_FONT}`;
    ctx.fillStyle = "rgba(169,155,155,0.82)";
    ctx.textAlign = "center";
    ctx.fillText("not installed", x, y + 9 * lu);
    return;
  }

  // row 2: big percent
  const pctSize = 37 * lu;
  const pctH = 44 * lu;
  const isStale = g.state === "stale";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";

  if (g.state === "error") {
    ctx.font = `700 ${pctSize}px ${ROUND_FONT}`;
    ctx.fillStyle = dim;
    ctx.fillText("—", x, y + pctH / 2);
  } else {
    const p = Math.round(g.percent_left ?? 0);
    const numCol = g.state === "low" || isStale ? BRAND.amber : g.state === "empty" ? BRAND.dim : BRAND.cream;
    const alpha = isStale ? 0.72 : 1;
    const numStr = String(p);
    ctx.font = `700 ${pctSize}px ${ROUND_FONT}`;
    const numW = ctx.measureText(numStr).width;
    ctx.font = `600 ${pctSize * 0.5}px ${ROUND_FONT}`;
    const pctW = ctx.measureText("%").width;
    const startX = x - (numW + pctW + 1) / 2;

    ctx.textAlign = "left";
    ctx.font = `700 ${pctSize}px ${ROUND_FONT}`;
    ctx.fillStyle = numCol.css(alpha);
    ctx.fillText(numStr, startX, y + pctH / 2);

    ctx.font = `600 ${pctSize * 0.5}px ${ROUND_FONT}`;
    ctx.fillStyle = numCol.css(0.7 * alpha);
    ctx.fillText("%", startX + numW + 1, y + pctH / 2 + pctSize * 0.08);
  }
  y += pctH + 1.5 * lu;

  // row 3: caption
  ctx.font = `400 ${10.5 * lu}px ${MONO_FONT}`;
  ctx.textAlign = "center";
  const lineH = 14.5 * lu;
  if (g.state === "error") {
    ctx.fillStyle = "rgba(255,194,75,0.92)";
    ctx.fillText("can't read", x, y + lineH / 2);
    y += lineH;
  } else if (g.state === "stale") {
    ctx.fillStyle = "rgba(255,194,75,0.9)";
    ctx.fillText(g.fetched_at ? `last read ${ago(g.fetched_at)}` : "stale", x, y + lineH / 2);
    y += lineH;
  } else if (g.resets_at) {
    ctx.fillStyle = g.state === "empty" ? "rgba(244,237,239,0.78)" : dim;
    ctx.fillText(`refills in ${countdown(g.resets_at)}`, x, y + lineH / 2);
    y += lineH;
  } else {
    ctx.fillStyle = dim;
    ctx.fillText("left", x, y + lineH / 2);
    y += lineH;
  }

  // optional account pill
  if (showAccounts && (g.account || g.plan)) {
    const parts = [g.account, g.plan].filter(Boolean).join(" · ");
    ctx.font = `400 ${9.5 * lu}px ${MONO_FONT}`;
    const maxW = Math.max(40, slotW - 18 * lu);
    let text = parts;
    if (ctx.measureText(text).width > maxW) {
      while (text.length > 3 && ctx.measureText(text + "…").width > maxW) text = text.slice(0, -1);
      text += "…";
    }
    const tw = ctx.measureText(text).width;
    const pw = tw + 15 * lu;
    const ph = 18 * lu;
    const px = x - pw / 2;
    const py = y + 3.5 * lu;
    ctx.beginPath();
    ctx.roundRect(px, py, pw, ph, ph / 2);
    ctx.fillStyle = "rgba(255,255,255,0.08)";
    ctx.fill();
    ctx.strokeStyle = "rgba(255,255,255,0.12)";
    ctx.lineWidth = 0.7;
    ctx.stroke();

    ctx.fillStyle = "rgba(244,237,239,0.82)";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(text, x, py + ph / 2 + 0.3);
  }
}

function makeFrame(g, x, baseY, u, time, anim, settings, selectedId, animated) {
  const colors = Array.isArray(g.colors) && g.colors.length ? g.colors : ["#FF6F91"];
  const c1 = JColor.hex(colors[0]);
  const c2 = colors[1] ? JColor.hex(colors[1]) : null;
  const hasHistoryLevel = g.state === "error" && g.windows && g.windows.length > 0 && g.percent_left != null;
  return {
    id: g.id,
    state: g.state,
    c1,
    c2,
    garnish: g.garnish || "none",
    emptyText: settings?.empty_text || "Juice is over",
    x,
    baseY,
    u,
    tilt: anim.tilt,
    lift: anim.lift,
    surf: anim.surf,
    slosh: anim.slosh,
    foam: anim.foam,
    level: anim.level,
    ripple: anim.ripple,
    hoverX: anim.hoverX,
    pour: anim.pour,
    pourC1: c1,
    pourC2: c2,
    rimGlow: anim.rimGlow,
    strawWiggle: anim.slosh * 0.008 * Math.sin(time * 7),
    tipped: g.state === "empty" ? 0.85 : 0,
    selected: g.id === selectedId,
    dim: g.state === "stale" ? 0.72 : 1,
    low: g.state === "low",
    hasHistoryLevel,
    time,
    animated,
  };
}

// Compute responsive shelf layout (1 row on desktop, wraps to 2 per row on narrow/phone widths).
function computeLayout(width, count, showAccounts) {
  const n = Math.max(1, count);
  const narrow = width < 600;
  let cols;
  if (narrow) {
    cols = Math.min(n, 2);
  } else {
    const minSlot = 166;
    cols = Math.max(1, Math.min(n, Math.floor((width - 24) / minSlot)));
  }
  const rows = Math.ceil(n / cols);
  const maxSlot = narrow ? 196 : 228;
  const slotW = Math.min((width - (narrow ? 12 : 36)) / cols, maxSlot);
  const u = clamp(slotW / 205, 0.52, narrow ? 0.78 : 0.98);
  const lu = clamp(narrow ? u * 1.12 : u, 0.68, 1.0);
  const labelH = (showAccounts ? 116 : 92) * lu;
  const topPad = (narrow ? 18 : 26) * u;
  const glassH = (GlassGeo.H + GlassGeo.headroom) * u;
  const rowGap = narrow ? 20 : 28;
  const rowHeight = topPad + glassH + 22 * u + labelH + rowGap;
  const totalHeight = Math.max(240, rows * rowHeight + 8);
  return { cols, rows, slotW, u, lu, labelH, topPad, glassH, rowHeight, totalHeight, narrow };
}

// Creates a self-contained ShelfStage DOM node + controller for one computer.
export function createShelfStage({ glasses, settings, selectedId, refreshing, onSelect }) {
  const wrap = document.createElement("div");
  wrap.className = "shelf-stage";

  const canvas = document.createElement("canvas");
  canvas.className = "shelf-canvas";
  wrap.append(canvas);

  // Offscreen canvas for masked reflections (so destination-in doesn't erase the bar backdrop).
  const reflCanvas = document.createElement("canvas");
  const reflCtx = reflCanvas.getContext("2d");

  // Invisible accessible hit buttons for keyboard navigation & screen readers.
  const hitLayer = document.createElement("div");
  hitLayer.className = "shelf-hits";
  wrap.append(hitLayer);

  let currentGlasses = glasses || [];
  let currentSettings = settings || {};
  let currentSelected = selectedId || null;
  let currentRefreshing = refreshing || false;
  let layout = null;
  let slots = [];
  let hoveredId = null;
  let rafId = null;
  let lastT = performance.now() / 1000;
  let destroyed = false;

  const hitButtons = new Map();

  function syncHitButtons() {
    const keep = new Set();
    for (const s of slots) {
      keep.add(s.g.id);
      let btn = hitButtons.get(s.g.id);
      if (!btn) {
        btn = document.createElement("button");
        btn.type = "button";
        btn.className = "glass-hit";
        btn.addEventListener("click", () => onSelect?.(s.g));
        btn.addEventListener("pointerenter", () => {
          hoveredId = s.g.id;
          const a = getAnim(s.g);
          a.targetLift = 1;
          a.ripple = Math.max(a.ripple, 0.7);
          ensureLoop();
        });
        btn.addEventListener("pointermove", (e) => {
          const r = btn.getBoundingClientRect();
          const a = getAnim(s.g);
          a.hoverX = ((e.clientX - r.left - r.width / 2) / Math.max(0.1, layout.u));
          a.ripple = Math.max(a.ripple, 0.5);
        });
        btn.addEventListener("pointerleave", () => {
          if (hoveredId === s.g.id) hoveredId = null;
          const a = getAnim(s.g);
          a.targetLift = 0;
          a.hoverX = null;
        });
        hitLayer.append(btn);
        hitButtons.set(s.g.id, btn);
      }
      const name = s.g.custom_name || s.g.name || s.g.provider_id;
      const desc =
        s.g.state === "missing"
          ? `${name}, not installed`
          : s.g.state === "error"
            ? `${name}, can't read`
            : `${name}, ${Math.round(s.g.percent_left ?? 0)}% left`;
      btn.setAttribute("aria-label", desc);
      btn.setAttribute("aria-pressed", s.g.id === currentSelected ? "true" : "false");
      btn.style.left = `${s.x - layout.slotW * 0.44}px`;
      btn.style.top = `${s.rowTop}px`;
      btn.style.width = `${layout.slotW * 0.88}px`;
      btn.style.height = `${layout.rowHeight - 10}px`;
      btn.dataset.glassId = s.g.id;
    }
    for (const [id, btn] of hitButtons.entries()) {
      if (!keep.has(id)) {
        btn.remove();
        hitButtons.delete(id);
      }
    }
  }

  function measureAndResize() {
    const width = Math.max(280, Math.floor(wrap.clientWidth || wrap.parentElement?.clientWidth || 720));
    layout = computeLayout(width, currentGlasses.length, !!currentSettings.show_accounts);
    const height = Math.ceil(layout.totalHeight);
    const dpr = Math.min(window.devicePixelRatio || 1, 2.5);

    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
    canvas.style.width = `${width}px`;
    canvas.style.height = `${height}px`;
    wrap.style.height = `${height}px`;

    // Build slot coordinates per row
    slots = [];
    for (let r = 0; r < layout.rows; r++) {
      const start = r * layout.cols;
      const rowItems = currentGlasses.slice(start, start + layout.cols);
      const rowW = rowItems.length * layout.slotW;
      const x0 = (width - rowW) / 2;
      const rowTop = r * layout.rowHeight + 4;
      const baseY = rowTop + layout.topPad + layout.glassH;
      const counterTop = baseY - 38 * layout.u;
      const labelTop = baseY + 22 * layout.u;
      rowItems.forEach((g, i) => {
        slots.push({
          g,
          row: r,
          rowTop,
          rowBottom: rowTop + layout.rowHeight,
          x: x0 + (i + 0.5) * layout.slotW,
          baseY,
          counterTop,
          labelTop,
        });
      });
    }

    syncHitButtons();
  }

  function stepAndDraw(nowMs) {
    rafId = null;
    if (destroyed || !layout) return;
    const now = nowMs / 1000;
    const dt = clamp(now - lastT, 0.001, 0.05);
    lastT = now;

    const animEnabled = !reducedMotion();
    const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
    const width = canvas.width / dpr;
    const height = canvas.height / dpr;
    const ctx = canvas.getContext("2d");

    let needsFast = false;
    const rowMeta = [];
    for (let r = 0; r < layout.rows; r++) {
      const s = slots.find((x) => x.row === r);
      if (s) rowMeta.push({ r, top: r * layout.rowHeight, bottom: (r + 1) * layout.rowHeight, baseY: s.baseY, counterTop: s.counterTop });
    }

    ctx.save();
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    // Draw each row's bar backdrop clipped to its band
    for (const rm of rowMeta) {
      ctx.save();
      ctx.beginPath();
      ctx.rect(0, rm.top, width, rm.r === rowMeta.length - 1 ? height - rm.top : rm.bottom - rm.top);
      ctx.clip();
      drawBackdrop(ctx, width, rm.r === rowMeta.length - 1 ? height : rm.bottom, rm.counterTop, rm.baseY, layout.u);
      ctx.restore();
    }

    // Step physics & build frames
    const frames = [];
    for (const s of slots) {
      const a = getAnim(s.g);
      if (animEnabled) {
        // Ease juice level smoothly
        const diff = a.target - a.level;
        if (Math.abs(diff) > 0.0005) {
          a.level += diff * Math.min(1, dt * 4.2);
          needsFast = true;
        } else {
          a.level = a.target;
        }
        // Damped slosh & surface tilt
        a.surfVel += (-a.surf * 26 - a.surfVel * 4.2) * dt;
        a.surf += a.surfVel * dt;
        a.slosh *= Math.pow(0.18, dt);
        if (a.slosh < 0.02) a.slosh = 0;
        else needsFast = true;
        // Hover lift
        a.lift += (a.targetLift - a.lift) * Math.min(1, dt * 10);
        if (Math.abs(a.targetLift - a.lift) > 0.01) needsFast = true;
        // Ripple & foam & rim glow
        a.ripple *= Math.pow(0.08, dt);
        a.foam *= Math.pow(0.28, dt);
        a.rimGlow *= Math.pow(0.16, dt);
        // Pour stream duration ~1.35 s
        if (a.pour != null) {
          const p = (now - a.pourStart) / 1.35;
          if (p >= 1) a.pour = null;
          else {
            a.pour = p;
            needsFast = true;
          }
        }
      } else {
        a.level = a.target;
        a.slosh = 0;
        a.surf = 0;
        a.lift = a.targetLift;
        a.pour = null;
        a.rimGlow = 0;
        a.foam = 0;
      }

      const f = makeFrame(s.g, s.x, s.baseY, layout.u, now, a, currentSettings, currentSelected, animEnabled);
      frames.push({ f, s });
    }

    // Draw reflections per row into the offscreen canvas so destination-in masks only reflections
    for (const rm of rowMeta) {
      const rh = Math.ceil(96 * layout.u + 14);
      const rw = Math.ceil(width);
      reflCanvas.width = Math.round(rw * dpr);
      reflCanvas.height = Math.round(rh * dpr);
      reflCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      reflCtx.clearRect(0, 0, rw, rh);

      const k = 0.5;
      for (const { f, s } of frames) {
        if (s.row !== rm.r) continue;
        reflCtx.save();
        reflCtx.globalAlpha = f.state === "missing" ? 0.4 : 1;
        reflCtx.translate(0, 2 + rm.baseY * k);
        reflCtx.scale(1, -k);
        drawGlass({ ...f, lift: 0, selected: false }, reflCtx, "reflection");
        reflCtx.restore();
      }
      reflCtx.save();
      reflCtx.globalCompositeOperation = "destination-in";
      const mask = reflCtx.createLinearGradient(0, 0, 0, rh);
      mask.addColorStop(0, "rgba(255,255,255,0.30)");
      mask.addColorStop(1, "rgba(255,255,255,0)");
      reflCtx.fillStyle = mask;
      reflCtx.fillRect(0, 0, rw, rh);
      reflCtx.restore();

      ctx.drawImage(reflCanvas, 0, 0, reflCanvas.width, reflCanvas.height, 0, rm.baseY - 2, rw, rh);
    }

    // Draw full glasses + labels
    for (const { f, s } of frames) {
      drawGlass(f, ctx, "full");
      drawLabel(ctx, s.g, s.x, s.labelTop, layout.lu, layout.slotW, !!currentSettings.show_accounts, f.c1, currentRefreshing, now);
    }

    ctx.restore();

    if (animEnabled && document.body.contains(wrap)) {
      if (needsFast || currentRefreshing) {
        rafId = requestAnimationFrame(stepAndDraw);
      } else {
        // Gentle calm idle cadence (~18 fps) for subtle waves and bubbles
        timerId = setTimeout(() => {
          if (!destroyed && document.body.contains(wrap)) rafId = requestAnimationFrame(stepAndDraw);
        }, 55);
      }
    }
  }

  let timerId = null;

  function ensureLoop() {
    if (destroyed) return;
    clearTimeout(timerId);
    timerId = null;
    if (rafId == null) rafId = requestAnimationFrame(stepAndDraw);
  }

  const ro = new ResizeObserver(() => {
    measureAndResize();
    ensureLoop();
  });

  // Initial mount
  requestAnimationFrame(() => {
    if (destroyed) return;
    measureAndResize();
    ro.observe(wrap);
    stepAndDraw(performance.now());
  });

  return {
    el: wrap,
    update({ glasses: nextG, settings: nextS, selectedId: nextSel, refreshing: nextRef }) {
      let relayout = false;
      if (nextG) {
        relayout =
          nextG.length !== currentGlasses.length ||
          nextG.some((g, i) => g.id !== currentGlasses[i]?.id);
        currentGlasses = nextG;
        for (const g of currentGlasses) getAnim(g);
      }
      if (nextS) {
        if (!!nextS.show_accounts !== !!currentSettings.show_accounts) relayout = true;
        currentSettings = nextS;
      }
      if (nextSel !== undefined) currentSelected = nextSel;
      if (nextRef !== undefined) currentRefreshing = nextRef;
      if (relayout || !layout) measureAndResize();
      else syncHitButtons();
      ensureLoop();
    },
    destroy() {
      destroyed = true;
      ro.disconnect();
      clearTimeout(timerId);
      if (rafId != null) cancelAnimationFrame(rafId);
    },
  };
}
