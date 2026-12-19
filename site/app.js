// Juice landing site — live interactive glass shelf reusing the web app's canvas painter.

import { BRAND, GlassGeo, JColor, clamp, h01, hashSeed } from "./js/glass/geo.js";
import { drawGlass } from "./js/glass/painter.js";

const ROUND_FONT = '"SF Pro Rounded", ui-rounded, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif';
const MONO_FONT = 'ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace';
const reducedMotion = () => window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

// ------------------------------------------------------------------ hero glasses demo data

const HERO_SEED = [
  {
    id: "claude",
    name: "Claude Code",
    colors: ["#D97757"],
    garnish: "citrusWheel",
    percent: 68,
    fullPercent: 100,
    caption: "refills in 2 h 13 m",
    account: "maya@example.com · Max",
    state: "ok",
  },
  {
    id: "codex",
    name: "Codex",
    colors: ["#10A37F"],
    garnish: "mint",
    percent: 18,
    fullPercent: 100,
    caption: "refills in 41 m",
    account: "maya@example.com · Pro",
    state: "low",
  },
  {
    id: "gemini",
    name: "Gemini CLI",
    colors: ["#7B5CF0", "#4F8DF7"],
    garnish: "berries",
    percent: 0,
    fullPercent: 100,
    caption: "refills in 52 m",
    account: "maya@example.com · Code Assist",
    state: "empty",
  },
  {
    id: "antigravity",
    name: "Antigravity",
    colors: ["#3D4FD1", "#3FA9F5"],
    garnish: "starFruit",
    percent: 63,
    fullPercent: 100,
    caption: "refills in 2 h 50 m",
    account: "maya@example.com",
    state: "ok",
  },
  {
    id: "local",
    name: "Local LLM",
    colors: ["#F2B84B"],
    garnish: "cherry",
    percent: 91,
    fullPercent: 100,
    caption: "refills in 6 h 00 m",
    account: "Self-hosted",
    state: "ok",
  },
  {
    id: "opencode",
    name: "OpenCode",
    colors: ["#9AA3AE"],
    garnish: "cherry",
    percent: 0,
    fullPercent: 0,
    caption: "not installed",
    account: "",
    state: "missing",
  },
];

function drawBarBackdrop(ctx, width, height, counterTop, baseY, u) {
  ctx.fillStyle = "#120E10";
  ctx.fillRect(0, 0, width, height);

  // Subtle warm espresso overhead wash (no neon glow)
  const wallPool = ctx.createRadialGradient(
    width * 0.5,
    Math.max(36, counterTop * 0.55),
    0,
    width * 0.5,
    Math.max(36, counterTop * 0.55),
    Math.max(width, height) * 0.62,
  );
  wallPool.addColorStop(0, "rgba(56, 30, 40, 0.44)");
  wallPool.addColorStop(0.6, "rgba(32, 20, 24, 0.16)");
  wallPool.addColorStop(1, "rgba(18, 14, 16, 0)");
  ctx.fillStyle = wallPool;
  ctx.fillRect(0, 0, width, counterTop + 4);

  // Very quiet out-of-focus background dots
  const bokehCols = [
    JColor.hex("#FF6F91"),
    JColor.hex("#FFC24B"),
    JColor.hex("#7FE0C4"),
    JColor.hex("#D97757"),
  ];
  const bSeed = hashSeed("hero-bokeh");
  const top = Math.max(40, counterTop - 14);
  for (let k = 0; k < 8; k++) {
    const bx = h01(bSeed, k * 3) * width;
    const by = (0.16 + 0.58 * h01(bSeed, k * 3 + 1)) * top;
    const r = (14 + 34 * h01(bSeed, k * 3 + 2)) * Math.max(0.62, u);
    const c = bokehCols[k % bokehCols.length];
    const bg = ctx.createRadialGradient(bx, by, r * 0.2, bx, by, r);
    bg.addColorStop(0, c.css(0.055));
    bg.addColorStop(1, c.css(0));
    ctx.fillStyle = bg;
    ctx.beginPath();
    ctx.arc(bx, by, r, 0, Math.PI * 2);
    ctx.fill();
  }

  // Bar counter surface
  const cGrad = ctx.createLinearGradient(0, counterTop, 0, height);
  cGrad.addColorStop(0, "#241A1E");
  cGrad.addColorStop(0.42, "#1A1215");
  cGrad.addColorStop(1, "#130E10");
  ctx.fillStyle = cGrad;
  ctx.fillRect(0, counterTop, width, height - counterTop);

  // Faint horizontal wood grain
  const gSeed = hashSeed("hero-counter");
  ctx.lineWidth = 1;
  for (let k = 0; k < 20; k++) {
    const y = counterTop + 3 + h01(gSeed, k) * Math.max(18, height - counterTop);
    const x0 = h01(gSeed, k + 50) * width * 0.52;
    const len = width * (0.28 + 0.56 * h01(gSeed, k + 90));
    ctx.beginPath();
    ctx.moveTo(x0, y);
    ctx.lineTo(Math.min(width, x0 + len), y + h01(gSeed, k + 120) * 1.2 - 0.6);
    ctx.strokeStyle = `rgba(255,255,255,${(0.012 + 0.01 * h01(gSeed, k + 150)).toFixed(4)})`;
    ctx.stroke();
  }

  // Bevel edge
  const sh = ctx.createLinearGradient(0, counterTop - 12, 0, counterTop);
  sh.addColorStop(0, "rgba(0,0,0,0)");
  sh.addColorStop(1, "rgba(0,0,0,0.34)");
  ctx.fillStyle = sh;
  ctx.fillRect(0, counterTop - 12, width, 12);

  ctx.fillStyle = "rgba(92,66,74,0.72)";
  ctx.fillRect(0, counterTop, width, 1.2);

  const bev = ctx.createLinearGradient(0, counterTop + 1.2, 0, counterTop + 10);
  bev.addColorStop(0, "rgba(255,255,255,0.06)");
  bev.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = bev;
  ctx.fillRect(0, counterTop + 1.2, width, 9);
}

function drawGlassLabel(ctx, g, x, labelTop, lu, slotW, showAccounts, c1) {
  let y = labelTop;

  // dot + name
  const nameSize = 14.5 * lu;
  const nameH = 19 * lu;
  ctx.font = `620 ${nameSize}px ${ROUND_FONT}`;
  const maxNameW = Math.max(40, slotW - 22 * lu);
  let label = g.name;
  if (ctx.measureText(label).width > maxNameW) {
    while (label.length > 2 && ctx.measureText(label + "…").width > maxNameW) label = label.slice(0, -1);
    label += "…";
  }
  const nw = ctx.measureText(label).width;
  const dot = 6.5 * lu;
  const gap = 5 * lu;
  const total = dot + gap + nw;
  let cx = x - total / 2;
  const cy = y + nameH / 2;

  ctx.beginPath();
  ctx.arc(cx + dot / 2, cy, dot / 2, 0, Math.PI * 2);
  ctx.fillStyle = c1.css(g.state === "missing" ? 0.35 : 1);
  ctx.fill();
  cx += dot + gap;

  ctx.fillStyle = g.state === "missing" ? BRAND.dim.css() : BRAND.cream.css();
  ctx.textAlign = "left";
  ctx.textBaseline = "middle";
  ctx.fillText(label, cx, cy);
  y += nameH + 1.5 * lu;

  if (g.state === "missing") {
    ctx.font = `400 ${10.5 * lu}px ${MONO_FONT}`;
    ctx.fillStyle = "rgba(169,155,155,0.8)";
    ctx.textAlign = "center";
    ctx.fillText("not installed", x, y + 9 * lu);
    return;
  }

  // big percent
  const pctSize = 35 * lu;
  const pctH = 42 * lu;
  const pct = Math.round(g.percent);
  const numCol = g.state === "low" ? BRAND.amber : g.state === "empty" ? BRAND.dim : BRAND.cream;
  const numStr = String(pct);
  ctx.font = `750 ${pctSize}px ${ROUND_FONT}`;
  const numW = ctx.measureText(numStr).width;
  ctx.font = `600 ${pctSize * 0.5}px ${ROUND_FONT}`;
  const pctW = ctx.measureText("%").width;
  const startX = x - (numW + pctW + 1) / 2;

  ctx.textAlign = "left";
  ctx.font = `750 ${pctSize}px ${ROUND_FONT}`;
  ctx.fillStyle = numCol.css();
  ctx.fillText(numStr, startX, y + pctH / 2);

  ctx.font = `600 ${pctSize * 0.5}px ${ROUND_FONT}`;
  ctx.fillStyle = numCol.css(0.7);
  ctx.fillText("%", startX + numW + 1, y + pctH / 2 + pctSize * 0.08);
  y += pctH + 1.5 * lu;

  // caption
  ctx.font = `400 ${10 * lu}px ${MONO_FONT}`;
  ctx.textAlign = "center";
  const lineH = 14 * lu;
  ctx.fillStyle = g.refilling
    ? BRAND.mint.css(0.95)
    : g.state === "empty"
      ? "rgba(244,237,239,0.8)"
      : BRAND.dim.css();
  const cap = g.refilling ? "refilling…" : g.state === "empty" ? "refills soon" : g.caption;
  ctx.fillText(cap, x, y + lineH / 2);
  y += lineH;

  if (showAccounts && g.account) {
    ctx.font = `400 ${9.2 * lu}px ${MONO_FONT}`;
    const maxW = Math.max(40, slotW - 16 * lu);
    let text = g.account;
    if (ctx.measureText(text).width > maxW) {
      while (text.length > 3 && ctx.measureText(text + "…").width > maxW) text = text.slice(0, -1);
      text += "…";
    }
    const tw = ctx.measureText(text).width;
    const pw = tw + 13 * lu;
    const ph = 17 * lu;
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

function initHeroShelf() {
  const stage = document.getElementById("hero-stage");
  const canvas = document.getElementById("hero-canvas");
  const hitLayer = document.getElementById("hero-hits");
  if (!stage || !canvas || !hitLayer) return;

  const reflCanvas = document.createElement("canvas");
  const reflCtx = reflCanvas.getContext("2d");

  const glasses = HERO_SEED.map((item) => ({
    ...item,
    level: item.percent / 100,
    target: item.percent / 100,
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
    tipped: item.state === "empty" ? 0.85 : 0,
    refilling: false,
    refillTimer: null,
  }));

  let showAccounts = false;
  let emptyText = "Juice is over";
  let layout = null;
  let slots = [];
  let inView = true;
  let rafId = null;
  let lastT = performance.now() / 1000;
  let lastPtrX = null;
  let lastPtrT = 0;

  const hitButtons = new Map();

  function syncStateFromPercent(g) {
    if (g.state === "missing") return;
    if (g.percent <= 0.5) {
      g.state = "empty";
    } else if (g.percent < 20) {
      g.state = "low";
    } else {
      g.state = "ok";
    }
  }

  function startRefill(g, delay = 0) {
    if (g.state === "missing") return;
    clearTimeout(g.refillTimer);
    g.refillTimer = setTimeout(() => {
      const nowT = performance.now() / 1000;
      g.percent = g.fullPercent;
      g.target = g.fullPercent / 100;
      g.state = "ok";
      g.refilling = true;
      g.pour = 0;
      g.pourStart = nowT;
      g.slosh = Math.max(g.slosh, 5.8);
      g.foam = 0.72;
      g.rimGlow = 1;
      g.surfVel += 0.25;
      updateHitLabel(g);
      ensureLoop();
    }, delay);
  }

  function drinkGlass(g) {
    if (g.state === "missing") return;
    clearTimeout(g.refillTimer);

    if (g.state === "empty") {
      startRefill(g, 0);
      return;
    }

    const next = g.percent <= 34 ? 0 : Math.round(g.percent - 34);
    g.percent = next;
    g.target = next / 100;
    g.refilling = false;
    g.pour = null;
    g.slosh = Math.max(g.slosh, next === 0 ? 7.5 : 5.2);
    g.surfVel += next === 0 ? -0.45 : (Math.random() > 0.5 ? 0.36 : -0.36);
    g.foam = Math.min(1, g.foam + (next === 0 ? 0.2 : 0.48));
    g.tilt = -0.04;
    syncStateFromPercent(g);
    updateHitLabel(g);

    if (g.state === "empty") {
      // Auto-refill after showing the sticker for a beat
      g.refillTimer = setTimeout(() => startRefill(g, 0), 2300);
    }
    ensureLoop();
  }

  function updateHitLabel(g) {
    const btn = hitButtons.get(g.id);
    if (!btn) return;
    if (g.state === "missing") {
      btn.setAttribute("aria-label", `${g.name}, not installed`);
    } else if (g.state === "empty") {
      btn.setAttribute("aria-label", `${g.name}, 0% left, ${emptyText}. Click to refill.`);
    } else {
      btn.setAttribute("aria-label", `${g.name}, ${Math.round(g.percent)}% left. Click to drink.`);
    }
  }

  function syncHits() {
    for (const s of slots) {
      let btn = hitButtons.get(s.g.id);
      if (!btn) {
        btn = document.createElement("button");
        btn.type = "button";
        btn.className = "hero-hit";
        btn.addEventListener("click", () => drinkGlass(s.g));
        btn.addEventListener("pointerenter", () => {
          s.g.targetLift = 1;
          s.g.ripple = Math.max(s.g.ripple, 0.72);
          s.g.slosh = Math.max(s.g.slosh, 2.0);
          ensureLoop();
        });
        btn.addEventListener("pointerleave", () => {
          s.g.targetLift = 0;
          s.g.hoverX = null;
        });
        hitLayer.append(btn);
        hitButtons.set(s.g.id, btn);
      }
      updateHitLabel(s.g);
      btn.style.left = `${s.x - layout.slotW * 0.44}px`;
      btn.style.top = `${s.rowTop}px`;
      btn.style.width = `${layout.slotW * 0.88}px`;
      btn.style.height = `${layout.rowHeight - 10}px`;
    }
  }

  function computeLayout(width) {
    const n = glasses.length;
    const narrow = width < 620;
    const cols = narrow ? 2 : width < 900 ? 3 : n;
    const rows = Math.ceil(n / cols);
    const maxSlot = narrow ? 186 : 196;
    const slotW = Math.min((width - (narrow ? 12 : 36)) / cols, maxSlot);
    const u = clamp(slotW / 200, 0.56, narrow ? 0.72 : 0.84);
    const lu = clamp(narrow ? u * 1.12 : u * 1.06, 0.72, 0.94);
    const labelH = (showAccounts ? 112 : 88) * lu;
    const topPad = (narrow ? 18 : 22) * u;
    const glassH = (GlassGeo.H + GlassGeo.headroom) * u;
    const rowGap = narrow ? 16 : 20;
    const rowHeight = topPad + glassH + 20 * u + labelH + rowGap;
    const totalHeight = Math.max(300, rows * rowHeight + 4);
    return { cols, rows, slotW, u, lu, labelH, topPad, glassH, rowHeight, totalHeight, narrow };
  }

  function measure() {
    const width = Math.max(280, Math.floor(stage.clientWidth || 960));
    layout = computeLayout(width);
    const height = Math.ceil(layout.totalHeight);
    const dpr = Math.min(window.devicePixelRatio || 1, 2.5);

    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
    canvas.style.width = `${width}px`;
    canvas.style.height = `${height}px`;
    stage.style.height = `${height}px`;

    slots = [];
    for (let r = 0; r < layout.rows; r++) {
      const rowItems = glasses.slice(r * layout.cols, (r + 1) * layout.cols);
      const rowW = rowItems.length * layout.slotW;
      const x0 = (width - rowW) / 2;
      const rowTop = r * layout.rowHeight + 2;
      const baseY = rowTop + layout.topPad + layout.glassH;
      const counterTop = baseY - 34 * layout.u;
      const labelTop = baseY + 19 * layout.u;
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
    syncHits();
  }

  // Pointer-across-the-bar slosh physics
  stage.addEventListener("pointermove", (e) => {
    if (!layout) return;
    const rect = stage.getBoundingClientRect();
    const px = e.clientX - rect.left;
    const py = e.clientY - rect.top;
    const now = performance.now();
    const dt = Math.max(8, now - (lastPtrT || now - 16));
    const vx = lastPtrX == null ? 0 : (px - lastPtrX) / dt; // px / ms
    lastPtrX = px;
    lastPtrT = now;

    if (reducedMotion()) return;

    for (const s of slots) {
      const dx = Math.abs(px - s.x);
      const dy = Math.abs(py - (s.baseY - layout.glassH * 0.45));
      if (dx < layout.slotW * 1.15 && dy < layout.rowHeight * 0.75) {
        const proximity = Math.max(0, 1 - dx / (layout.slotW * 1.15));
        const impulse = clamp(vx * 0.45, -0.45, 0.45) * proximity;
        if (Math.abs(impulse) > 0.015) {
          s.g.surfVel += impulse;
          s.g.slosh = Math.min(8, Math.max(s.g.slosh, 1.4 + Math.abs(vx) * 2.6 * proximity));
        }
        if (dx < layout.slotW * 0.5) {
          s.g.hoverX = (px - s.x) / Math.max(0.1, layout.u);
          s.g.ripple = Math.max(s.g.ripple, 0.55);
        }
      }
    }
    ensureLoop();
  });

  stage.addEventListener("pointerleave", () => {
    lastPtrX = null;
    for (const g of glasses) {
      g.targetLift = 0;
      g.hoverX = null;
    }
  });

  function drawFrame(nowMs) {
    rafId = null;
    if (!layout) return;
    const now = nowMs / 1000;
    const dt = clamp(now - lastT, 0.001, 0.05);
    lastT = now;

    const animEnabled = !reducedMotion();
    const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
    const width = canvas.width / dpr;
    const height = canvas.height / dpr;
    const ctx = canvas.getContext("2d");

    const rowMeta = [];
    for (let r = 0; r < layout.rows; r++) {
      const s = slots.find((x) => x.row === r);
      if (s) {
        rowMeta.push({
          r,
          top: r * layout.rowHeight,
          bottom: (r + 1) * layout.rowHeight,
          baseY: s.baseY,
          counterTop: s.counterTop,
        });
      }
    }

    ctx.save();
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    for (const rm of rowMeta) {
      ctx.save();
      ctx.beginPath();
      ctx.rect(0, rm.top, width, rm.r === rowMeta.length - 1 ? height - rm.top : rm.bottom - rm.top);
      ctx.clip();
      drawBarBackdrop(ctx, width, rm.r === rowMeta.length - 1 ? height : rm.bottom, rm.counterTop, rm.baseY, layout.u);
      ctx.restore();
    }

    const frames = [];
    for (const s of slots) {
      const g = s.g;
      if (animEnabled) {
        const diff = g.target - g.level;
        if (Math.abs(diff) > 0.001) {
          g.level += diff * Math.min(1, dt * (g.refilling ? 3.2 : 5.4));
        } else {
          g.level = g.target;
        }
        g.surfVel += (-g.surf * 28 - g.surfVel * 4.4) * dt;
        g.surf += g.surfVel * dt;
        g.slosh *= Math.pow(0.18, dt);
        if (g.slosh < 0.02) g.slosh = 0;
        g.lift += (g.targetLift - g.lift) * Math.min(1, dt * 11);
        g.tilt += (0 - g.tilt) * Math.min(1, dt * 9);
        g.ripple *= Math.pow(0.1, dt);
        g.foam *= Math.pow(0.28, dt);
        g.rimGlow *= Math.pow(0.18, dt);
        const wantTip = g.state === "empty" ? 0.85 : 0;
        g.tipped += (wantTip - g.tipped) * Math.min(1, dt * 7);

        if (g.pour != null) {
          const p = (now - g.pourStart) / 1.3;
          if (p >= 1) {
            g.pour = null;
            g.refilling = false;
          } else {
            g.pour = p;
          }
        }
      } else {
        g.level = g.target;
        g.slosh = 0;
        g.surf = 0;
        g.lift = g.targetLift;
        g.tilt = 0;
        g.pour = null;
        g.refilling = false;
        g.foam = 0;
        g.rimGlow = 0;
        g.tipped = g.state === "empty" ? 0.85 : 0;
      }

      const c1 = JColor.hex(g.colors[0]);
      const c2 = g.colors[1] ? JColor.hex(g.colors[1]) : null;
      frames.push({
        s,
        f: {
          id: g.id,
          state: g.state,
          c1,
          c2,
          garnish: g.garnish,
          emptyText,
          x: s.x,
          baseY: s.baseY,
          u: layout.u,
          tilt: g.tilt,
          lift: g.lift,
          surf: g.surf,
          slosh: g.slosh,
          foam: g.foam,
          level: g.level,
          ripple: g.ripple,
          hoverX: g.hoverX,
          pour: g.pour,
          pourC1: c1,
          pourC2: c2,
          rimGlow: g.rimGlow,
          strawWiggle: g.slosh * 0.008 * Math.sin(now * 7),
          tipped: g.tipped,
          selected: false,
          dim: 1,
          low: g.state === "low",
          hasHistoryLevel: false,
          time: now,
          animated: animEnabled,
        },
      });
    }

    // Masked reflections per row
    for (const rm of rowMeta) {
      const rh = Math.ceil(90 * layout.u + 14);
      const rw = Math.ceil(width);
      reflCanvas.width = Math.round(rw * dpr);
      reflCanvas.height = Math.round(rh * dpr);
      reflCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      reflCtx.clearRect(0, 0, rw, rh);

      const k = 0.48;
      for (const { f, s } of frames) {
        if (s.row !== rm.r) continue;
        reflCtx.save();
        reflCtx.globalAlpha = f.state === "missing" ? 0.36 : 1;
        reflCtx.translate(0, 2 + rm.baseY * k);
        reflCtx.scale(1, -k);
        drawGlass({ ...f, lift: 0, selected: false }, reflCtx, "reflection");
        reflCtx.restore();
      }
      reflCtx.save();
      reflCtx.globalCompositeOperation = "destination-in";
      const mask = reflCtx.createLinearGradient(0, 0, 0, rh);
      mask.addColorStop(0, "rgba(255,255,255,0.28)");
      mask.addColorStop(1, "rgba(255,255,255,0)");
      reflCtx.fillStyle = mask;
      reflCtx.fillRect(0, 0, rw, rh);
      reflCtx.restore();

      ctx.drawImage(reflCanvas, 0, 0, reflCanvas.width, reflCanvas.height, 0, rm.baseY - 2, rw, rh);
    }

    // Glasses + labels
    for (const { f, s } of frames) {
      drawGlass(f, ctx, "full");
      drawGlassLabel(ctx, s.g, s.x, s.labelTop, layout.lu, layout.slotW, showAccounts, f.c1);
    }

    ctx.restore();

    if (animEnabled && inView && !document.hidden) {
      rafId = requestAnimationFrame(drawFrame);
    }
  }

  function ensureLoop() {
    if (reducedMotion()) {
      drawFrame(performance.now());
      return;
    }
    if (rafId == null && inView && !document.hidden) {
      lastT = performance.now() / 1000;
      rafId = requestAnimationFrame(drawFrame);
    }
  }

  // Controls
  const accountsBtn = document.getElementById("toggle-accounts");
  const stickerBtn = document.getElementById("toggle-sticker");
  const refillBtn = document.getElementById("refill-all");

  accountsBtn?.addEventListener("click", () => {
    showAccounts = !showAccounts;
    accountsBtn.setAttribute("aria-pressed", showAccounts ? "true" : "false");
    measure();
    ensureLoop();
  });

  stickerBtn?.addEventListener("click", () => {
    emptyText = emptyText === "Juice is over" ? "Juice khatam" : "Juice is over";
    stickerBtn.textContent = `Sticker: ${emptyText}`;
    for (const g of glasses) updateHitLabel(g);
    ensureLoop();
  });

  refillBtn?.addEventListener("click", () => {
    let delay = 0;
    for (const g of glasses) {
      if (g.state === "missing") continue;
      startRefill(g, delay);
      delay += 120;
    }
  });

  // Pause loop when off-screen or tab hidden
  const io = new IntersectionObserver((entries) => {
    inView = entries.some((en) => en.isIntersecting);
    if (inView) ensureLoop();
    else if (rafId != null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
  }, { threshold: 0.05 });
  io.observe(stage);

  document.addEventListener("visibilitychange", () => {
    if (!document.hidden && inView) ensureLoop();
    else if (document.hidden && rafId != null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
  });

  const ro = new ResizeObserver(() => {
    measure();
    ensureLoop();
  });
  ro.observe(stage);

  measure();
  drawFrame(performance.now());
  ensureLoop();
}

// ------------------------------------------------------------------ hero swapping CLI word

function initSwapWord() {
  const el = document.getElementById("swap-word");
  if (!el || reducedMotion()) return;
  const words = ["Claude Code", "Codex", "Gemini CLI", "Antigravity", "any custom CLI"];
  let idx = 0;
  setInterval(() => {
    if (document.hidden) return;
    el.classList.add("is-swapping");
    setTimeout(() => {
      idx = (idx + 1) % words.length;
      el.textContent = words[idx];
      el.classList.remove("is-swapping");
    }, 220);
  }, 2400);
}

// ------------------------------------------------------------------ reveals & fact counters

function initReveals() {
  const els = document.querySelectorAll(".reveal");
  if (reducedMotion() || !("IntersectionObserver" in window)) {
    els.forEach((el) => el.classList.add("is-in"));
    return;
  }
  const io = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add("is-in");
          io.unobserve(entry.target);
        }
      }
    },
    { threshold: 0.1, rootMargin: "0px 0px -30px 0px" },
  );
  els.forEach((el) => io.observe(el));
}

function initCounters() {
  if (reducedMotion()) return;
  const nums = document.querySelectorAll(".fact-num[data-count]");
  const io = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        const el = entry.target;
        io.unobserve(el);
        const target = Number(el.dataset.count || 0);
        const suffix = el.dataset.suffix || "";
        const start = performance.now();
        const dur = 520;
        const tick = (now) => {
          const t = Math.min(1, (now - start) / dur);
          const eased = 1 - Math.pow(1 - t, 3);
          el.textContent = `${Math.round(target * eased)}${suffix}`;
          if (t < 1) requestAnimationFrame(tick);
        };
        requestAnimationFrame(tick);
      }
    },
    { threshold: 0.5 },
  );
  nums.forEach((n) => io.observe(n));
}

// ------------------------------------------------------------------ subtle card spotlight & tilt

function initCardInteractions() {
  if (reducedMotion()) return;
  const cards = document.querySelectorAll("[data-tilt]");
  for (const card of cards) {
    card.addEventListener("pointermove", (e) => {
      const r = card.getBoundingClientRect();
      const x = e.clientX - r.left;
      const y = e.clientY - r.top;
      card.style.setProperty("--mx", `${x}px`);
      card.style.setProperty("--my", `${y}px`);
      const rx = ((y / r.height) - 0.5) * -3.5;
      const ry = ((x / r.width) - 0.5) * 3.5;
      card.style.transform = `perspective(700px) rotateX(${rx.toFixed(2)}deg) rotateY(${ry.toFixed(2)}deg) translateY(-2px)`;
    });
    card.addEventListener("pointerleave", () => {
      card.style.transform = "";
    });
  }
}

// ------------------------------------------------------------------ screens tabs & sub-tabs

function initTabs() {
  const tabs = document.querySelectorAll(".tab-btn");
  const panels = document.querySelectorAll(".tab-panel");
  for (const btn of tabs) {
    btn.addEventListener("click", () => {
      const id = btn.dataset.tab;
      tabs.forEach((t) => {
        const active = t === btn;
        t.classList.toggle("is-active", active);
        t.setAttribute("aria-selected", active ? "true" : "false");
      });
      panels.forEach((p) => {
        const active = p.id === `panel-${id}`;
        p.classList.toggle("is-active", active);
        p.hidden = !active;
      });
    });
  }

  const subtabs = document.querySelectorAll(".subtab-btn");
  for (const btn of subtabs) {
    btn.addEventListener("click", () => {
      const target = btn.dataset.shotTarget;
      const group = btn.closest(".shot-subtabs");
      if (group) {
        group.querySelectorAll(".subtab-btn").forEach((b) => {
          const active = b === btn;
          b.classList.toggle("is-active", active);
          b.setAttribute("aria-selected", active ? "true" : "false");
        });
      }
      const img = document.getElementById(`img-${target}`);
      const cap = document.getElementById(`cap-${target}`);
      if (img) {
        img.src = btn.dataset.src;
        img.width = Number(btn.dataset.w);
        img.height = Number(btn.dataset.h);
        img.alt = btn.dataset.alt || "";
      }
      if (cap) {
        cap.textContent = `${btn.dataset.cap || ""} Demo data.`;
      }
    });
  }
}

// ------------------------------------------------------------------ copy buttons (plain-HTTP safe)

function fallbackCopy(text) {
  const ta = document.createElement("textarea");
  ta.value = text;
  ta.setAttribute("readonly", "");
  ta.style.position = "fixed";
  ta.style.top = "-9999px";
  document.body.append(ta);
  ta.select();
  const ok = document.execCommand("copy");
  ta.remove();
  return ok;
}

function initCopyButtons() {
  for (const btn of document.querySelectorAll(".copy-btn")) {
    btn.addEventListener("click", async () => {
      const code = btn.closest(".code-box")?.querySelector("code");
      if (!code) return;
      const text = code.textContent || "";
      let ok = false;
      try {
        if (navigator.clipboard && window.isSecureContext) {
          await navigator.clipboard.writeText(text);
          ok = true;
        } else {
          ok = fallbackCopy(text);
        }
      } catch {
        ok = fallbackCopy(text);
      }
      if (ok) {
        const prev = btn.textContent;
        btn.textContent = "Copied";
        btn.classList.add("is-copied");
        setTimeout(() => {
          btn.textContent = prev;
          btn.classList.remove("is-copied");
        }, 1600);
      }
    });
  }
}

// ------------------------------------------------------------------ mobile nav

function initMobileNav() {
  const toggle = document.getElementById("nav-toggle");
  const links = document.getElementById("nav-links");
  if (!toggle || !links) return;
  toggle.addEventListener("click", () => {
    const open = links.classList.toggle("is-open");
    toggle.setAttribute("aria-expanded", open ? "true" : "false");
  });
  links.querySelectorAll("a").forEach((a) => {
    a.addEventListener("click", () => {
      links.classList.remove("is-open");
      toggle.setAttribute("aria-expanded", "false");
    });
  });
}

// Boot
initHeroShelf();
initSwapWord();
initReveals();
initCounters();
initCardInteractions();
initTabs();
initCopyButtons();
initMobileNav();
