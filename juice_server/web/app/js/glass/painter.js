// Canvas glass painter matching the Mac app's GlassPainter.swift in geometry, shading, bubbles,
// striped straw, garnish, layered liquid, frosted error glass, dashed ghost glass, and sticker.

import {
  BRAND,
  GlassGeo,
  JColor,
  clamp,
  h01,
  hashSeed,
  rotatePoint,
  smoothstep,
  traceArcPoly,
  traceInner,
  traceOuter,
  traceRoundedRect,
  traceTrapezoid,
} from "./geo.js";
import { drawGarnish } from "./garnish.js";

const ROUND_FONT = '"SF Pro Rounded", ui-rounded, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif';

function buildSurface(f) {
  const floorY = -GlassGeo.baseT;
  const lvl = clamp(f.level, 0, 1);
  const yL = floorY - lvl * (GlassGeo.H - GlassGeo.baseT - 15);
  const hw = GlassGeo.innerHW(yL);
  const ry = Math.max(1.6, hw * 0.118);
  const phiLocal = clamp((f.surf || 0) - (f.tilt || 0), -0.62, 0.62);
  const n = 46;
  const ext = hw + 8;
  const ampScale = f.animated ? Math.min(1, lvl * 7) : 0;
  const idle = f.animated ? 1.15 : 0;
  const t = f.time || 0;

  function wave(x) {
    let w = idle * ampScale * (Math.sin(x * 0.085 + t * 1.9) + 0.65 * Math.sin(x * 0.147 - t * 2.7 + 1.3));
    w += (f.slosh || 0) * ampScale * 0.85 * Math.sin(x * 0.062 + t * 5.4) * (0.55 + 0.45 * Math.cos(x * 0.03));
    if (f.hoverX != null && (f.ripple || 0) > 0.01) {
      const d = x - f.hoverX;
      w += f.ripple * 2.1 * Math.exp(-(d * d) / (2 * 24 * 24)) * Math.sin(Math.abs(d) * 0.33 - t * 9.5);
    }
    return w;
  }

  const front = [];
  const back = [];
  for (let i = 0; i <= n; i++) {
    const x = -ext + (2 * ext * i) / n;
    const uu = Math.min(1, Math.abs(x) / Math.max(1, hw));
    const e = Math.sqrt(Math.max(0, 1 - uu * uu));
    const w = wave(x);
    front.push(rotatePoint(x, yL + ry * e + w, 0, yL, phiLocal));
    back.push(rotatePoint(x, yL - ry * e + w * 0.8, 0, yL, phiLocal));
  }

  return {
    yL,
    hw,
    ry,
    phiLocal,
    front,
    back,
    traceBody(ctx) {
      ctx.beginPath();
      ctx.moveTo(front[0][0], front[0][1]);
      for (let i = 1; i < front.length; i++) ctx.lineTo(front[i][0], front[i][1]);
      ctx.lineTo(front[front.length - 1][0] + 30, 60);
      ctx.lineTo(front[0][0] - 30, 60);
      ctx.closePath();
    },
    traceFace(ctx) {
      ctx.beginPath();
      ctx.moveTo(back[0][0], back[0][1]);
      for (let i = 1; i < back.length; i++) ctx.lineTo(back[i][0], back[i][1]);
      for (let i = front.length - 1; i >= 0; i--) ctx.lineTo(front[i][0], front[i][1]);
      ctx.closePath();
    },
    traceFront(ctx) {
      ctx.beginPath();
      ctx.moveTo(front[0][0], front[0][1]);
      for (let i = 1; i < front.length; i++) ctx.lineTo(front[i][0], front[i][1]);
    },
    traceBack(ctx) {
      ctx.beginPath();
      ctx.moveTo(back[0][0], back[0][1]);
      for (let i = 1; i < back.length; i++) ctx.lineTo(back[i][0], back[i][1]);
    },
    traceBand(ctx) {
      ctx.beginPath();
      ctx.moveTo(front[0][0], front[0][1]);
      for (let i = 1; i < front.length; i++) ctx.lineTo(front[i][0], front[i][1]);
      for (let i = front.length - 1; i >= 0; i--) ctx.lineTo(front[i][0], front[i][1] + 7);
      ctx.closePath();
    },
  };
}

function liquidColors(f) {
  const dimAmount = f.low ? 0.2 : 0;
  const top = (f.c2 || f.c1.lighter(0.06)).darker(dimAmount);
  const bottom = (f.c2 ? f.c1 : f.c1.darker(0.14)).darker(dimAmount);
  return { top, bottom };
}

function drawContactShadow(f, ctx) {
  ctx.save();
  ctx.translate(f.x, f.baseY + 3 * f.u);
  const spread = 1 + (f.lift || 0) * 0.16;
  ctx.scale(spread, 0.17 * spread);
  const r = (GlassGeo.wb + 20) * f.u;
  const a = 0.62 - (f.lift || 0) * 0.16;
  const grad = ctx.createRadialGradient(0, 0, r * 0.15, 0, 0, r);
  grad.addColorStop(0, `rgba(0,0,0,${a.toFixed(3)})`);
  grad.addColorStop(0.5, `rgba(0,0,0,${(a * 0.5).toFixed(3)})`);
  grad.addColorStop(1, "rgba(0,0,0,0)");
  ctx.fillStyle = grad;
  ctx.beginPath();
  ctx.arc(0, 0, r, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();

  if (f.selected) {
    ctx.save();
    ctx.translate(f.x, f.baseY + 5 * f.u);
    ctx.scale(1, 0.17);
    const rr = (GlassGeo.wb + 26) * f.u;
    ctx.beginPath();
    ctx.arc(0, 0, rr, 0, Math.PI * 2);
    ctx.strokeStyle = f.c1.lighter(0.25).opacity(0.85).css();
    ctx.lineWidth = 7 * Math.max(0.65, f.u);
    ctx.stroke();
    ctx.restore();
  }
}

function drawStripedSegment(ctx, ax, ay, bx, by, w, c, alpha = 1) {
  const dx = bx - ax;
  const dy = by - ay;
  const len = Math.hypot(dx, dy);
  const ang = Math.atan2(dy, dx);

  ctx.save();
  ctx.globalAlpha *= alpha;
  ctx.translate(ax, ay);
  ctx.rotate(ang);

  // subtle drop shadow under straw
  traceRoundedRect(ctx, -w / 2, -w / 2 + 1.2, len + w, w, w / 2);
  ctx.fillStyle = "rgba(0,0,0,0.18)";
  ctx.fill();

  traceRoundedRect(ctx, -w / 2, -w / 2, len + w, w, w / 2);
  ctx.save();
  ctx.clip();

  ctx.fillStyle = BRAND.strawBase.css();
  ctx.fillRect(-w, -w, len + w * 2, w * 2);

  const period = 13;
  ctx.fillStyle = c.css();
  for (let x = -w - period; x < len + w; x += period) {
    ctx.beginPath();
    ctx.moveTo(x, -w / 2);
    ctx.lineTo(x + period / 2, -w / 2);
    ctx.lineTo(x + period / 2 + w * 0.7, w / 2);
    ctx.lineTo(x + w * 0.7, w / 2);
    ctx.closePath();
    ctx.fill();
  }

  // cylinder shading
  const shade = ctx.createLinearGradient(0, -w / 2, 0, w / 2);
  shade.addColorStop(0, "rgba(255,255,255,0.38)");
  shade.addColorStop(0.5, "rgba(255,255,255,0)");
  shade.addColorStop(1, "rgba(0,0,0,0.22)");
  ctx.fillStyle = shade;
  ctx.fillRect(-w / 2, -w / 2, len + w, w);

  ctx.restore();
  ctx.restore();
}

function strawGeo(f) {
  const a = 0.34 + (f.strawWiggle || 0);
  const p0x = -29;
  const p0y = -GlassGeo.baseT - 3;
  const len1 = (GlassGeo.H + 16 - GlassGeo.baseT - 3) / Math.cos(a);
  const p1x = p0x + len1 * Math.sin(a);
  const p1y = p0y - len1 * Math.cos(a);
  const bend = 0.56 + (1.78 - 0.56) * (f.tipped || 0);
  const b = a + bend;
  const len2 = 31;
  const p2x = p1x + len2 * Math.sin(b);
  const p2y = p1y - len2 * Math.cos(b);
  return { p0x, p0y, p1x, p1y, p2x, p2y };
}

function drawStraw(f, ctx, surface, phase) {
  const sg = strawGeo(f);
  const baseC = f.c1.lighter(0.08);
  const strawC = f.state === "error" ? baseC.mix(JColor.hex("#9A8F92"), 0.5) : baseC;
  const dim = f.dim ?? 1;

  if (phase === 0) {
    drawStripedSegment(ctx, sg.p0x, sg.p0y, sg.p1x, sg.p1y, 7.6, strawC, dim);
    drawStripedSegment(ctx, sg.p1x, sg.p1y, sg.p2x, sg.p2y, 7.6, strawC, dim);
    ctx.save();
    ctx.globalAlpha *= dim;
    ctx.beginPath();
    ctx.arc(sg.p1x, sg.p1y, 4.2, 0, Math.PI * 2);
    ctx.fillStyle = strawC.darker(0.08).css();
    ctx.fill();
    ctx.restore();
  } else if (surface) {
    ctx.save();
    traceInner(ctx);
    ctx.clip();
    surface.traceBody(ctx);
    ctx.clip();
    ctx.translate(-2.2, 0);
    drawStripedSegment(ctx, sg.p0x, sg.p0y, sg.p1x, sg.p1y, 7.6, strawC, 0.34 * dim);
    ctx.restore();
  }
}

function drawLiquid(f, s, ctx, mode, frosted) {
  const { top, bottom } = liquidColors(f);
  const alpha = (f.dim ?? 1) * (frosted ? 0.55 : 1);

  ctx.save();
  traceInner(ctx);
  ctx.clip();

  const paintBody = (targetCtx) => {
    targetCtx.save();
    targetCtx.globalAlpha *= alpha;

    // main juice gradient (layered when 2 colors)
    const grad = targetCtx.createLinearGradient(0, s.yL - 6, 0, -GlassGeo.baseT);
    if (f.c2) {
      grad.addColorStop(0, top.css());
      grad.addColorStop(0.3, top.css());
      grad.addColorStop(0.5, top.mix(bottom, 0.5).css());
      grad.addColorStop(0.72, bottom.css());
      grad.addColorStop(1, bottom.darker(0.12).css());
    } else {
      grad.addColorStop(0, top.css());
      grad.addColorStop(0.35, f.c1.darker(f.low ? 0.2 : 0.02).css());
      grad.addColorStop(1, bottom.css());
    }
    s.traceBody(targetCtx);
    targetCtx.fillStyle = grad;
    targetCtx.fill();

    // cylindrical shading
    const cyl = targetCtx.createLinearGradient(-GlassGeo.wt, 0, GlassGeo.wt, 0);
    cyl.addColorStop(0, "rgba(0,0,0,0.34)");
    cyl.addColorStop(0.28, "rgba(0,0,0,0)");
    cyl.addColorStop(0.42, "rgba(255,255,255,0.06)");
    cyl.addColorStop(0.62, "rgba(0,0,0,0)");
    cyl.addColorStop(1, "rgba(0,0,0,0.30)");
    targetCtx.fillStyle = cyl;
    targetCtx.fill();

    // soft light band just beneath the surface
    const bandGrad = targetCtx.createLinearGradient(0, s.yL, 0, s.yL + s.ry + 8);
    bandGrad.addColorStop(0, "rgba(255,255,255,0.17)");
    bandGrad.addColorStop(1, "rgba(255,255,255,0)");
    s.traceBand(targetCtx);
    targetCtx.fillStyle = bandGrad;
    targetCtx.fill();

    // top elliptical surface
    const faceBase = (f.c2 || f.c1).lighter(f.low ? 0.14 : 0.2).darker(f.low ? 0.12 : 0);
    const faceGrad = targetCtx.createLinearGradient(0, s.yL - s.ry, 0, s.yL + s.ry);
    faceGrad.addColorStop(0, faceBase.lighter(0.08).css());
    faceGrad.addColorStop(1, faceBase.darker(0.1).css());
    s.traceFace(targetCtx);
    targetCtx.fillStyle = faceGrad;
    targetCtx.fill();

    // glint on top face
    targetCtx.save();
    targetCtx.translate(-s.hw * 0.28, s.yL - s.ry * 0.25);
    targetCtx.rotate(s.phiLocal);
    targetCtx.beginPath();
    targetCtx.ellipse(0, 0, s.hw * 0.34, s.ry * 0.25, 0, 0, Math.PI * 2);
    targetCtx.fillStyle = "rgba(255,255,255,0.17)";
    targetCtx.fill();
    targetCtx.restore();

    // meniscus back & front lines
    s.traceBack(targetCtx);
    targetCtx.strokeStyle = "rgba(255,255,255,0.14)";
    targetCtx.lineWidth = 1;
    targetCtx.stroke();

    s.traceFront(targetCtx);
    targetCtx.strokeStyle = "rgba(255,255,255,0.55)";
    targetCtx.lineWidth = 1.3;
    targetCtx.stroke();

    targetCtx.restore();
  };

  if (frosted) {
    ctx.save();
    ctx.filter = "blur(4.5px)";
    paintBody(ctx);
    ctx.restore();
  } else {
    paintBody(ctx);
  }

  if (mode === "full" && !frosted) {
    ctx.save();
    s.traceBody(ctx);
    ctx.clip();

    const floorY = -GlassGeo.baseT;
    const seed = hashSeed(f.id);
    const t = f.animated ? f.time : 3.3;
    const travel = Math.max(8, floorY - s.yL - 2);
    const lvl = clamp(f.level, 0, 1);

    // rising bubbles
    const nb = Math.floor(4 + lvl * 15);
    for (let k = 0; k < nb; k++) {
      const sp = 15 + 22 * h01(seed, k * 4 + 1);
      const ph = h01(seed, k * 4 + 2);
      const r = 1.1 + 2.3 * h01(seed, k * 4 + 3);
      const xf = h01(seed, k * 4 + 4) * 2 - 1;
      const d = (t * sp + ph * travel) % travel;
      const y = floorY - 3 - d;
      const wob = Math.sin(t * 1.7 + k) * 1.6;
      const hwAt = GlassGeo.innerHW(y) - r - 3;
      const x = xf * hwAt * 0.92 + wob;
      const fade = Math.min(1, (y - s.yL) / 7) * Math.min(1, (floorY - y) / 5 + 0.2);
      if (fade <= 0.02) continue;

      ctx.beginPath();
      ctx.arc(x, y, r, 0, Math.PI * 2);
      ctx.fillStyle = `rgba(255,255,255,${(0.1 * fade).toFixed(3)})`;
      ctx.fill();
      ctx.strokeStyle = `rgba(255,255,255,${(0.55 * fade).toFixed(3)})`;
      ctx.lineWidth = 0.7;
      ctx.stroke();

      ctx.beginPath();
      ctx.arc(x - r * 0.3, y - r * 0.35, r * 0.25, 0, Math.PI * 2);
      ctx.fillStyle = `rgba(255,255,255,${(0.7 * fade).toFixed(3)})`;
      ctx.fill();
    }

    // pulp flecks
    const lightC = f.c1.lighter(0.4);
    for (let k = 0; k < 7; k++) {
      const sp = 0.012 + 0.02 * h01(seed, 900 + k);
      const ph = h01(seed, 910 + k);
      const fr = (t * sp + ph) % 1;
      const y = floorY - 6 - fr * Math.max(4, travel - 8);
      const xx = Math.sin(t * 0.21 * (0.6 + h01(seed, 920 + k)) + k * 1.7) * Math.max(4, GlassGeo.innerHW(y) - 12);
      const a = Math.sin(fr * Math.PI) * 0.32;
      ctx.beginPath();
      ctx.ellipse(xx, y, 2.4, 1.1, 0, 0, Math.PI * 2);
      ctx.fillStyle = lightC.css(a);
      ctx.fill();
    }

    // foam on pour/slosh
    const foam = f.foam || 0;
    if (foam > 0.02) {
      const nf = Math.floor(10 + 26 * foam);
      ctx.fillStyle = `rgba(255,255,255,${(0.55 * foam).toFixed(3)})`;
      for (let k = 0; k < nf; k++) {
        const u0 = h01(seed, 500 + k) * 2 - 1;
        const x = u0 * (s.hw - 4);
        const y = s.yL + h01(seed, 600 + k) * 6 * foam - 1;
        const r = (1 + 2.8 * h01(seed, 700 + k)) * (0.5 + 0.5 * foam);
        ctx.beginPath();
        ctx.arc(x, y, r, 0, Math.PI * 2);
        ctx.fill();
      }
    }

    ctx.restore();
  }

  ctx.restore();
}

function drawPour(f, p, surface, ctx) {
  const env = smoothstep(0, 0.16, p) * (1 - smoothstep(0.7, 1, p));
  if (env < 0.01) return;
  const t = f.time || 0;
  const cTop = f.pourC2 || f.pourC1 || f.c2 || f.c1;
  const cLow = f.pourC1 || f.c1;
  const xs = 4;
  const yTop = -GlassGeo.H - 180;
  const yEnd = (surface ? surface.yL : -GlassGeo.baseT) + 1;
  const fall = smoothstep(0, 0.16, p);
  const yFront = yTop + (yEnd - yTop) * fall;
  const steps = 36;
  const left = [];
  const right = [];
  for (let i = 0; i <= steps; i++) {
    const y = yTop + ((yFront - yTop) * i) / steps;
    const wob = Math.sin(y * 0.07 - t * 13) * 2.0 * env;
    const w = (4.2 + 2.6 * Math.sin(y * 0.17 + t * 17) * 0.35) * env + 1.2 * env;
    left.push([xs + wob - w, y]);
    right.push([xs + wob + w, y]);
  }
  ctx.save();
  ctx.beginPath();
  ctx.moveTo(left[0][0], left[0][1]);
  for (let i = 1; i < left.length; i++) ctx.lineTo(left[i][0], left[i][1]);
  for (let i = right.length - 1; i >= 0; i--) ctx.lineTo(right[i][0], right[i][1]);
  ctx.closePath();
  const grad = ctx.createLinearGradient(0, yTop, 0, yEnd);
  grad.addColorStop(0, cLow.lighter(0.18).css());
  grad.addColorStop(1, cTop.lighter(0.18).css());
  ctx.fillStyle = grad;
  ctx.fill();

  ctx.beginPath();
  ctx.moveTo(left[0][0] + 2, left[0][1]);
  for (let i = 1; i < left.length; i++) ctx.lineTo(left[i][0] + 1.8, left[i][1]);
  ctx.strokeStyle = "rgba(255,255,255,0.38)";
  ctx.lineWidth = 1.4;
  ctx.stroke();

  if (fall > 0.95) {
    const rr = 5 + 22 * smoothstep(0.1, 0.9, p);
    ctx.beginPath();
    ctx.ellipse(xs, yEnd, rr, rr * 0.22, 0, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(255,255,255,${(0.45 * env).toFixed(3)})`;
    ctx.lineWidth = 1.2;
    ctx.stroke();
  }
  ctx.restore();
}

function drawGlassFront(f, ctx, frosted, liquid) {
  const { H, baseT, wall, wt, wb, rimRy, corner } = GlassGeo;

  // walls + heavy base ring (evenodd)
  ctx.save();
  traceOuter(ctx, true);
  traceInner(ctx, false);
  const ringGrad = ctx.createLinearGradient(0, -H, 0, 0);
  ringGrad.addColorStop(0, "rgba(255,255,255,0.30)");
  ringGrad.addColorStop(0.5, "rgba(255,255,255,0.14)");
  ringGrad.addColorStop(1, "rgba(255,255,255,0.20)");
  ctx.fillStyle = ringGrad;
  ctx.fill("evenodd");
  ctx.restore();

  // heavy glass base catches the juice colour
  if (liquid) {
    ctx.save();
    traceTrapezoid(ctx, -baseT, GlassGeo.innerHW(-baseT), 0, wb - 1, corner - 2);
    ctx.clip();
    const { top, bottom } = liquidColors(f);
    const bGrad = ctx.createLinearGradient(0, -baseT, 0, 0);
    bGrad.addColorStop(0, top.opacity(0.46).css());
    bGrad.addColorStop(1, bottom.opacity(0.16).css());
    ctx.fillStyle = bGrad;
    ctx.fillRect(-wb - 2, -baseT - 1, (wb + 2) * 2, baseT + 2);

    ctx.beginPath();
    ctx.ellipse(0, -baseT * 0.53, wb * 0.55, baseT * 0.25, 0, 0, Math.PI * 2);
    ctx.fillStyle = top.lighter(0.3).opacity(0.38).css();
    ctx.fill();
    ctx.restore();
  }

  // inner floor line + bottom edge line
  ctx.beginPath();
  ctx.moveTo(-GlassGeo.innerHW(-baseT) + 8, -baseT);
  ctx.lineTo(GlassGeo.innerHW(-baseT) - 8, -baseT);
  ctx.strokeStyle = "rgba(255,255,255,0.42)";
  ctx.lineWidth = 1.3;
  ctx.lineCap = "round";
  ctx.stroke();

  ctx.beginPath();
  ctx.moveTo(-wb + 14, -2.2);
  ctx.lineTo(wb - 14, -2.2);
  ctx.strokeStyle = "rgba(255,255,255,0.22)";
  ctx.lineWidth = 1.2;
  ctx.stroke();

  // outlines
  traceOuter(ctx);
  const outGrad = ctx.createLinearGradient(-wt, 0, wt, 0);
  outGrad.addColorStop(0, "rgba(255,255,255,0.62)");
  outGrad.addColorStop(0.5, "rgba(255,255,255,0.30)");
  outGrad.addColorStop(1, "rgba(255,255,255,0.50)");
  ctx.strokeStyle = outGrad;
  ctx.lineWidth = 1.5;
  ctx.stroke();

  traceInner(ctx);
  ctx.strokeStyle = "rgba(255,255,255,0.13)";
  ctx.lineWidth = 1;
  ctx.stroke();

  // shine streaks
  function streak(offset, width, y0, y1, alpha, side) {
    const xa0 = side * (GlassGeo.outerHW(y0) - wall - offset);
    const xa1 = side * (GlassGeo.outerHW(y1) - wall - offset);
    ctx.beginPath();
    ctx.moveTo(xa0, y0);
    ctx.lineTo(xa0 - side * width * 0.7, y0);
    ctx.lineTo(xa1 - side * width, y1);
    ctx.lineTo(xa1, y1);
    ctx.closePath();
    const g = ctx.createLinearGradient(0, y0, 0, y1);
    g.addColorStop(0, `rgba(255,255,255,${alpha})`);
    g.addColorStop(0.5, `rgba(255,255,255,${(alpha * 0.25).toFixed(3)})`);
    g.addColorStop(1, "rgba(255,255,255,0)");
    ctx.fillStyle = g;
    ctx.fill();
  }
  streak(5, 9, -H + 26, -baseT - 16, 0.34, -1);
  streak(17, 3.4, -H + 34, -baseT - 60, 0.2, -1);
  streak(6, 4.2, -H + 40, -baseT - 26, 0.15, 1);

  // rim lip evenodd
  ctx.save();
  ctx.beginPath();
  ctx.ellipse(0, -H, wt, rimRy, 0, 0, Math.PI * 2);
  ctx.ellipse(0, -H, wt - wall, rimRy - 2.0, 0, 0, Math.PI * 2);
  ctx.fillStyle = "rgba(255,255,255,0.20)";
  ctx.fill("evenodd");
  ctx.restore();

  traceArcPoly(ctx, 0, -H, wt - wall, rimRy - 2.0, 0, Math.PI, 36);
  ctx.strokeStyle = "rgba(255,255,255,0.28)";
  ctx.lineWidth = 1;
  ctx.stroke();

  traceArcPoly(ctx, 0, -H, wt, rimRy, 0, Math.PI, 36);
  ctx.strokeStyle = "rgba(255,255,255,0.86)";
  ctx.lineWidth = 2.2;
  ctx.lineCap = "round";
  ctx.stroke();

  // rim sparkle
  ctx.beginPath();
  ctx.ellipse(-wt * 0.62 + 1.5, -H + rimRy * 0.74 + 0.2, 4.5, 1.2, 0, 0, Math.PI * 2);
  ctx.fillStyle = "rgba(255,255,255,0.55)";
  ctx.fill();

  // refill highlight on rim
  if ((f.rimGlow || 0) > 0.01) {
    const a = f.rimGlow;
    ctx.beginPath();
    ctx.ellipse(0, -H, wt, rimRy, 0, 0, Math.PI * 2);
    ctx.strokeStyle = BRAND.mint.css(0.28 * a);
    ctx.lineWidth = 8;
    ctx.stroke();
    ctx.strokeStyle = BRAND.mint.css(0.95 * a);
    ctx.lineWidth = 3;
    ctx.stroke();
  }

  // frosted error overlay + specks
  if (frosted) {
    ctx.save();
    traceInner(ctx);
    ctx.clip();
    const fg = ctx.createLinearGradient(-wt, -H, wt, 0);
    fg.addColorStop(0, "rgba(255,255,255,0.22)");
    fg.addColorStop(0.5, "rgba(255,255,255,0.12)");
    fg.addColorStop(1, "rgba(255,255,255,0.20)");
    ctx.fillStyle = fg;
    ctx.fillRect(-wt - 2, -H - 2, wt * 2 + 4, H + 4);

    const seed = hashSeed(f.id + "frost");
    ctx.fillStyle = "rgba(255,255,255,0.16)";
    for (let k = 0; k < 46; k++) {
      const x = (h01(seed, k * 2) * 2 - 1) * 60;
      const y = -baseT - h01(seed, k * 2 + 1) * (H - baseT - 6);
      const r = 0.6 + 1.3 * h01(seed, 99 + k);
      ctx.beginPath();
      ctx.arc(x, y, r, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.restore();
  }
}

function drawResidue(f, ctx) {
  ctx.save();
  traceInner(ctx);
  ctx.clip();
  const c = f.c1.opacity(0.55);
  const seed = hashSeed(f.id);
  const filmY = -GlassGeo.baseT - 58;

  // thin coat of juice below film line
  const coat = ctx.createLinearGradient(0, filmY, 0, -GlassGeo.baseT);
  coat.addColorStop(0, c.css(0.13));
  coat.addColorStop(1, c.css(0.03));
  ctx.fillStyle = coat;
  ctx.fillRect(-80, filmY, 160, 80);

  // wavy film line
  const hw = GlassGeo.innerHW(filmY);
  ctx.beginPath();
  ctx.moveTo(-hw, filmY + 2);
  for (let i = 0; i <= 24; i++) {
    const x = -hw + (2 * hw * i) / 24;
    ctx.lineTo(x, filmY + 1.6 * Math.sin(x * 0.075 + 0.6) + 0.7 * Math.sin(x * 0.17 + 2));
  }
  ctx.strokeStyle = f.c1.lighter(0.2).css(0.5);
  ctx.lineWidth = 1.8;
  ctx.stroke();

  // vertical drips
  ctx.lineCap = "round";
  for (let k = 0; k < 4; k++) {
    const x = (h01(seed, 300 + k) * 2 - 1) * (hw - 14);
    const len = 10 + 24 * h01(seed, 310 + k);
    ctx.beginPath();
    ctx.moveTo(x, filmY + 2);
    ctx.lineTo(x, filmY + 2 + len);
    ctx.strokeStyle = f.c1.lighter(0.12).css(0.55);
    ctx.lineWidth = 2.2;
    ctx.stroke();

    ctx.beginPath();
    ctx.ellipse(x, filmY + len + 1.7, 2.2, 2.7, 0, 0, Math.PI * 2);
    ctx.fillStyle = f.c1.lighter(0.15).css(0.7);
    ctx.fill();
  }

  // pooled drops at the bottom
  for (let k = 0; k < 6; k++) {
    const x = (h01(seed, 400 + k) * 2 - 1) * 34;
    const w = 5 + 10 * h01(seed, 410 + k);
    const h = w * 0.42;
    const y = -GlassGeo.baseT - h;
    const dg = ctx.createLinearGradient(0, y, 0, y + h);
    dg.addColorStop(0, f.c1.lighter(0.18).css());
    dg.addColorStop(1, f.c1.darker(0.1).css());
    ctx.beginPath();
    ctx.ellipse(x, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2);
    ctx.fillStyle = dg;
    ctx.fill();

    ctx.beginPath();
    ctx.ellipse(x - w * 0.1, y + h * 0.275, w * 0.15, h * 0.125, 0, 0, Math.PI * 2);
    ctx.fillStyle = "rgba(255,255,255,0.65)";
    ctx.fill();
  }
  ctx.restore();
}

function drawSticker(f, ctx) {
  ctx.save();
  ctx.translate(0, -GlassGeo.H * 0.43);
  ctx.rotate(-0.115);

  const text = String(f.emptyText || "Juice is over").trim() || "Juice is over";
  const words = text.split(/\s+/);
  let lines = [text];
  if (text.length > 9 && words.length > 1) {
    let best = 1;
    let bestDiff = Infinity;
    for (let i = 1; i < words.length; i++) {
      const a = words.slice(0, i).join(" ").length;
      const b = words.slice(i).join(" ").length;
      if (Math.abs(a - b) < bestDiff) {
        bestDiff = Math.abs(a - b);
        best = i;
      }
    }
    lines = [words.slice(0, best).join(" "), words.slice(best).join(" ")];
  }

  const fontSize = lines.length === 1 ? 21 : 20;
  ctx.font = `800 ${fontSize}px ${ROUND_FONT}`;
  const tw = Math.max(...lines.map((l) => ctx.measureText(l).width), 42);
  const lh = fontSize * 1.08;
  const th = lh * lines.length;
  const maxW = 80;
  const sc = Math.min(1, maxW / Math.max(1, tw));
  const w = tw * sc + 22;
  const h = th * sc + 17;

  // drop shadow
  traceRoundedRect(ctx, -w / 2 + 0.5, -h / 2 + 2.4, w, h, 7);
  ctx.fillStyle = "rgba(0,0,0,0.28)";
  ctx.fill();

  // cream paper card
  traceRoundedRect(ctx, -w / 2, -h / 2, w, h, 7);
  const grad = ctx.createLinearGradient(0, -h / 2, 0, h / 2);
  grad.addColorStop(0, BRAND.stickerTop.css());
  grad.addColorStop(1, BRAND.stickerBot.css());
  ctx.fillStyle = grad;
  ctx.fill();

  // dashed grapefruit border
  traceRoundedRect(ctx, -w / 2 + 3, -h / 2 + 3, w - 6, h - 6, 5);
  ctx.save();
  ctx.setLineDash([3.2, 2.2]);
  ctx.strokeStyle = BRAND.grapefruit.css(0.75);
  ctx.lineWidth = 1.1;
  ctx.stroke();
  ctx.restore();

  // amber masking tape strips
  for (const sx of [-1, 1]) {
    ctx.save();
    ctx.translate(sx * (w / 2 - 10), -h / 2 + 1);
    ctx.rotate(sx * 0.5);
    ctx.fillStyle = BRAND.stickerTape.css(0.55);
    ctx.fillRect(-9, -3.5, 18, 7);
    ctx.restore();
  }

  // text
  ctx.save();
  ctx.scale(sc, sc);
  ctx.fillStyle = BRAND.stickerInk.css();
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  lines.forEach((line, i) => {
    const y = (i - (lines.length - 1) / 2) * lh + 0.5;
    ctx.fillText(line, 0, y);
  });
  ctx.restore();

  ctx.restore();
}

function drawQuestion(ctx) {
  ctx.save();
  ctx.translate(4, -GlassGeo.H * 0.47);
  ctx.rotate(0.13);
  const r = 21;

  ctx.beginPath();
  ctx.arc(0, 2.4, r, 0, Math.PI * 2);
  ctx.fillStyle = "rgba(0,0,0,0.26)";
  ctx.fill();

  ctx.beginPath();
  ctx.arc(0, 0, r, 0, Math.PI * 2);
  const grad = ctx.createLinearGradient(0, -r, 0, r);
  grad.addColorStop(0, "#FBF1E4");
  grad.addColorStop(1, "#E8D6C0");
  ctx.fillStyle = grad;
  ctx.fill();

  ctx.save();
  ctx.beginPath();
  ctx.arc(0, 0, r - 3, 0, Math.PI * 2);
  ctx.setLineDash([3, 2.4]);
  ctx.strokeStyle = BRAND.grapefruit.css(0.7);
  ctx.lineWidth = 1.1;
  ctx.stroke();
  ctx.restore();

  ctx.font = `800 25px ${ROUND_FONT}`;
  ctx.fillStyle = BRAND.stickerInk.css();
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText("?", 0, 1);
  ctx.restore();
}

function drawGhost(f, ctx, mode) {
  if (mode !== "reflection") {
    ctx.save();
    ctx.translate(f.x, f.baseY + 3 * f.u);
    ctx.scale(1, 0.17);
    const r = (GlassGeo.wb + 18) * f.u;
    const sh = ctx.createRadialGradient(0, 0, 0, 0, 0, r);
    sh.addColorStop(0, "rgba(0,0,0,0.28)");
    sh.addColorStop(1, "rgba(0,0,0,0)");
    ctx.fillStyle = sh;
    ctx.beginPath();
    ctx.arc(0, 0, r, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  ctx.save();
  ctx.translate(f.x, f.baseY - (f.lift || 0) * 3 * f.u);
  ctx.scale(f.u, f.u);
  ctx.rotate(f.tilt || 0);

  const a = 0.3 + 0.2 * (f.lift || 0);
  ctx.save();
  ctx.setLineDash([5, 5]);
  ctx.lineCap = "round";
  ctx.lineWidth = 1.6;
  ctx.strokeStyle = `rgba(255,255,255,${a.toFixed(3)})`;
  traceOuter(ctx);
  ctx.stroke();

  traceArcPoly(ctx, 0, -GlassGeo.H, GlassGeo.wt, GlassGeo.rimRy, 0, Math.PI * 2, 48);
  ctx.stroke();

  ctx.strokeStyle = `rgba(255,255,255,${(a * 0.7).toFixed(3)})`;
  ctx.beginPath();
  ctx.moveTo(-GlassGeo.innerHW(-GlassGeo.baseT) + 6, -GlassGeo.baseT);
  ctx.lineTo(GlassGeo.innerHW(-GlassGeo.baseT) - 6, -GlassGeo.baseT);
  ctx.stroke();
  ctx.restore();

  if (mode === "full") {
    ctx.font = `200 54px ${ROUND_FONT}`;
    ctx.fillStyle = `rgba(255,255,255,${a.toFixed(3)})`;
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText("+", 0, -GlassGeo.H * 0.45);
  }
  ctx.restore();
}

export function drawGlass(f, ctx, mode = "full") {
  if (f.state === "missing") {
    drawGhost(f, ctx, mode);
    return;
  }

  if (mode !== "reflection") drawContactShadow(f, ctx);

  ctx.save();
  ctx.translate(f.x, f.baseY - (f.lift || 0) * 4.5 * f.u);
  ctx.scale(f.u, f.u);
  ctx.rotate(f.tilt || 0);

  const { H, wt, rimRy } = GlassGeo;
  const frosted = f.state === "error";
  const empty = f.state === "empty";
  const hasLiquid = !empty && (f.level || 0) > 0.004 && f.state !== "loading" && (!frosted || f.hasHistoryLevel);

  // 0. faint body of the glass
  traceOuter(ctx);
  const bodyGrad = ctx.createLinearGradient(-wt, 0, wt, 0);
  bodyGrad.addColorStop(0, "rgba(255,255,255,0.075)");
  bodyGrad.addColorStop(0.5, "rgba(255,255,255,0.018)");
  bodyGrad.addColorStop(1, "rgba(255,255,255,0.06)");
  ctx.fillStyle = bodyGrad;
  ctx.fill();

  // 1. back rim
  traceArcPoly(ctx, 0, -H, wt, rimRy, Math.PI, Math.PI * 2, 36);
  ctx.strokeStyle = "rgba(255,255,255,0.34)";
  ctx.lineWidth = 1.6;
  ctx.stroke();

  const surface = hasLiquid ? buildSurface(f) : null;

  // 2. straw behind liquid
  drawStraw(f, ctx, surface, 0);

  // 3. liquid + refracted straw
  if (surface) {
    drawLiquid(f, surface, ctx, mode, frosted);
    drawStraw(f, ctx, surface, 1);
  }

  // 4. empty-glass residue
  if (empty) drawResidue(f, ctx);

  // 5. pour stream
  if (f.pour != null && mode !== "reflection") drawPour(f, f.pour, surface, ctx);

  // 6. glass front & frost
  drawGlassFront(f, ctx, frosted, hasLiquid && !frosted);

  // 7. sticker or "?" badge
  if (mode === "full") {
    if (empty) drawSticker(f, ctx);
    else if (frosted) drawQuestion(ctx);
  }

  // 8. garnish
  if (f.garnish && f.garnish !== "none") {
    ctx.save();
    ctx.translate(-wt + 16, -H + 2);
    ctx.rotate(-0.1);
    drawGarnish(f.garnish, ctx, f.animated ? f.time : 0);
    ctx.restore();
  }

  ctx.restore();
}
