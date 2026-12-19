// Rim garnishes drawn on canvas. Origin = where the garnish touches the rim; grows upward (negative y).
// Ported faithfully from macos/Sources/Juice/Painting/GarnishArt.swift.

import { JColor, traceArcPoly } from "./geo.js";

function col(hex, a = 1) {
  return JColor.hex(hex).opacity(a).css();
}

function wedge(ctx, r, a0, a1) {
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.arc(0, 0, r, a0, a1, false);
  ctx.closePath();
}

function ellipse(ctx, cx, cy, rx, ry) {
  ctx.beginPath();
  ctx.ellipse(cx, cy, rx, ry, 0, 0, Math.PI * 2);
}

function citrusWheel(ctx) {
  ctx.save();
  const R = 19;
  ctx.translate(0, -R + 5);
  ctx.rotate(-0.2);

  // shadow
  ellipse(ctx, 1.5, 4, R, R);
  ctx.fillStyle = col("#000000", 0.18);
  ctx.fill();

  // orange rind & pith
  ellipse(ctx, 0, 0, R, R);
  ctx.fillStyle = col("#F08A24");
  ctx.fill();

  ellipse(ctx, 0, 0, R - 1.6, R - 1.6);
  ctx.fillStyle = col("#FFE8C0");
  ctx.fill();

  const fr = R - 4;
  ellipse(ctx, 0, 0, fr, fr);
  ctx.fillStyle = col("#FBB447");
  ctx.fill();

  const n = 9;
  const segGrad = ctx.createRadialGradient(0, 0, 0, 0, 0, fr);
  segGrad.addColorStop(0, col("#FFD27A"));
  segGrad.addColorStop(1, col("#F7A233"));

  for (let i = 0; i < n; i++) {
    const a0 = (i / n) * Math.PI * 2 + 0.085;
    const a1 = ((i + 1) / n) * Math.PI * 2 - 0.085;
    wedge(ctx, fr - 0.9, a0, a1);
    ctx.fillStyle = segGrad;
    ctx.fill();

    const am = (a0 + a1) / 2;
    ctx.beginPath();
    ctx.moveTo(Math.cos(am) * 4, Math.sin(am) * 4);
    ctx.lineTo(Math.cos(am) * (fr - 4), Math.sin(am) * (fr - 4));
    ctx.strokeStyle = col("#FFFFFF", 0.22);
    ctx.lineWidth = 0.8;
    ctx.stroke();
  }

  ellipse(ctx, 0, 0, 1.6, 1.6);
  ctx.fillStyle = col("#FFE8C0");
  ctx.fill();

  // slit sitting on the rim
  ctx.beginPath();
  ctx.moveTo(0, 1);
  ctx.lineTo(0, R + 1);
  ctx.strokeStyle = col("#7A3A08", 0.55);
  ctx.lineWidth = 1.5;
  ctx.stroke();

  // rind highlight
  traceArcPoly(ctx, 0, 0, R - 0.8, R - 0.8, Math.PI * 1.05, Math.PI * 1.55, 14);
  ctx.strokeStyle = col("#FFFFFF", 0.5);
  ctx.lineWidth = 1.4;
  ctx.lineCap = "round";
  ctx.stroke();

  ctx.restore();
}

function mintLeaf(ctx, len, wid, angle, tint) {
  ctx.save();
  ctx.rotate(angle);
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.bezierCurveTo(wid * 1.5, -len * 0.25, wid * 0.9, -len * 0.85, 0, -len);
  ctx.bezierCurveTo(-wid * 0.9, -len * 0.85, -wid * 1.5, -len * 0.25, 0, 0);
  ctx.closePath();

  const dark = JColor.hex("#1F8A5E").lighter(tint * 0.2);
  const light = JColor.hex("#62DDA6").lighter(tint * 0.1);
  const grad = ctx.createLinearGradient(-wid, -len, wid, 0);
  grad.addColorStop(0, light.css());
  grad.addColorStop(1, dark.css());
  ctx.fillStyle = grad;
  ctx.fill();
  ctx.strokeStyle = col("#14583D", 0.45);
  ctx.lineWidth = 0.8;
  ctx.stroke();

  // main vein
  ctx.beginPath();
  ctx.moveTo(0, -2);
  ctx.lineTo(0, -len + 4);
  ctx.strokeStyle = col("#14583D", 0.55);
  ctx.lineWidth = 1;
  ctx.stroke();

  // side veins
  ctx.beginPath();
  for (let i = 1; i <= 3; i++) {
    const y = (-len * i) / 4.4;
    ctx.moveTo(0, y);
    ctx.lineTo(wid * 0.62, y - len * 0.13);
    ctx.moveTo(0, y);
    ctx.lineTo(-wid * 0.62, y - len * 0.13);
  }
  ctx.strokeStyle = col("#14583D", 0.3);
  ctx.lineWidth = 0.7;
  ctx.stroke();

  ctx.restore();
}

function mint(ctx, time) {
  const sway = Math.sin(time * 1.1) * 0.03;
  mintLeaf(ctx, 29, 10, -0.78 + sway, 0.2);
  mintLeaf(ctx, 27, 9.5, 0.74 - sway, 0.0);
  mintLeaf(ctx, 37, 13, -0.08 + sway * 0.5, 0.1);
  mintLeaf(ctx, 17, 6.5, 0.34, 0.35);
}

function drawBerry(ctx, cx, cy, r) {
  ellipse(ctx, cx + 1, cy + 2.5, r, r);
  ctx.fillStyle = col("#000000", 0.2);
  ctx.fill();

  const grad = ctx.createRadialGradient(cx - r * 0.35, cy - r * 0.4, 0, cx - r * 0.35, cy - r * 0.4, r * 1.5);
  grad.addColorStop(0, col("#7C86F7"));
  grad.addColorStop(0.55, col("#4254D6"));
  grad.addColorStop(1, col("#2A2F94"));
  ellipse(ctx, cx, cy, r, r);
  ctx.fillStyle = grad;
  ctx.fill();

  // bloom
  ellipse(ctx, cx, cy, r * 0.9, r * 0.9);
  ctx.fillStyle = col("#C9CCFF", 0.1);
  ctx.fill();

  // crown
  ctx.beginPath();
  for (let i = 0; i < 5; i++) {
    const a = (i / 5) * Math.PI * 2 - Math.PI / 2;
    const px = cx + Math.cos(a) * r * 0.36;
    const py = cy - r * 0.12 + Math.sin(a) * r * 0.36;
    if (i === 0) ctx.moveTo(px, py);
    else ctx.lineTo(px, py);
  }
  ctx.closePath();
  ctx.fillStyle = col("#1D2068", 0.9);
  ctx.fill();

  // highlight
  ellipse(ctx, cx - r * 0.41, cy - r * 0.55, r * 0.21, r * 0.15);
  ctx.fillStyle = col("#FFFFFF", 0.5);
  ctx.fill();
}

function berries(ctx) {
  ctx.save();
  ctx.beginPath();
  ctx.moveTo(-22, -40);
  ctx.lineTo(30, 14);
  ctx.strokeStyle = col("#000000", 0.25);
  ctx.lineWidth = 3;
  ctx.lineCap = "round";
  ctx.stroke();

  ctx.strokeStyle = col("#EBD8AE");
  ctx.lineWidth = 2.2;
  ctx.stroke();

  // bead on top
  ellipse(ctx, -22, -41, 4, 4);
  ctx.fillStyle = col("#FF6F91");
  ctx.fill();

  drawBerry(ctx, -13, -27, 11);
  drawBerry(ctx, 1.5, -12, 10);
  ctx.restore();
}

function starFruit(ctx) {
  ctx.save();
  ctx.translate(0, -15);
  ctx.rotate(-0.22);

  function traceStar(ro, ri, ox = 0, oy = 0) {
    ctx.beginPath();
    for (let i = 0; i < 10; i++) {
      const a = (i / 10) * Math.PI * 2 - Math.PI / 2;
      const r = i % 2 === 0 ? ro : ri;
      const x = Math.cos(a) * r + ox;
      const y = Math.sin(a) * r + oy;
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.closePath();
  }

  // shadow
  traceStar(19, 11, 1.2, 3);
  ctx.fillStyle = col("#000000", 0.2);
  ctx.fill();

  // outer rind
  traceStar(19, 11);
  ctx.fillStyle = col("#D9C23A");
  ctx.fill();
  ctx.strokeStyle = col("#D9C23A");
  ctx.lineWidth = 4;
  ctx.lineJoin = "round";
  ctx.stroke();

  // inner flesh
  const grad = ctx.createRadialGradient(0, 0, 0, 0, 0, 16);
  grad.addColorStop(0, col("#FFF3A0"));
  grad.addColorStop(1, col("#F4DE55"));
  traceStar(15.5, 8.5);
  ctx.fillStyle = grad;
  ctx.fill();
  ctx.strokeStyle = col("#F4DE55");
  ctx.lineWidth = 3;
  ctx.stroke();

  // ribs
  ctx.beginPath();
  for (let i = 0; i < 5; i++) {
    const a = (i / 5) * Math.PI * 2 - Math.PI / 2;
    ctx.moveTo(0, 0);
    ctx.lineTo(Math.cos(a) * 13, Math.sin(a) * 13);
  }
  ctx.strokeStyle = col("#B79E1F", 0.3);
  ctx.lineWidth = 0.8;
  ctx.stroke();

  ellipse(ctx, 0, 0, 2, 2);
  ctx.fillStyle = col("#FFF8C8", 0.9);
  ctx.fill();

  // slit
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(0, 20);
  ctx.strokeStyle = col("#6B5A10", 0.5);
  ctx.lineWidth = 1.4;
  ctx.stroke();

  ctx.restore();
}

function lemonWedge(ctx) {
  ctx.save();
  const R = 22;
  ctx.translate(0, -2);
  ctx.rotate(-0.14);

  // shadow
  ctx.beginPath();
  ctx.moveTo(-R + 1, 2.5);
  ctx.arc(1, 2.5, R, Math.PI, Math.PI * 2, false);
  ctx.closePath();
  ctx.fillStyle = col("#000000", 0.2);
  ctx.fill();

  // rind
  ctx.beginPath();
  ctx.moveTo(-R, 0);
  ctx.arc(0, 0, R, Math.PI, Math.PI * 2, false);
  ctx.closePath();
  ctx.fillStyle = col("#EDCB2B");
  ctx.fill();

  // pith
  ctx.beginPath();
  ctx.moveTo(-R + 2, 0);
  ctx.arc(0, 0, R - 2, Math.PI, Math.PI * 2, false);
  ctx.closePath();
  ctx.fillStyle = col("#FFF3B8");
  ctx.fill();

  const fr = R - 4;
  const n = 6;
  const grad = ctx.createRadialGradient(0, 0, 0, 0, 0, fr);
  grad.addColorStop(0, col("#FFF08A"));
  grad.addColorStop(1, col("#F7DA3C"));
  for (let i = 0; i < n; i++) {
    const a0 = Math.PI + (i / n) * Math.PI + 0.07;
    const a1 = Math.PI + ((i + 1) / n) * Math.PI - 0.07;
    wedge(ctx, fr, a0, a1);
    ctx.fillStyle = grad;
    ctx.fill();
  }

  traceArcPoly(ctx, 0, 0, R - 1, R - 1, Math.PI * 1.1, Math.PI * 1.5, 12);
  ctx.strokeStyle = col("#FFFFFF", 0.55);
  ctx.lineWidth = 1.4;
  ctx.lineCap = "round";
  ctx.stroke();

  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(0, -R * 0.72);
  ctx.strokeStyle = col("#8A7410", 0.5);
  ctx.lineWidth = 1.4;
  ctx.stroke();

  ctx.restore();
}

function cherries(ctx) {
  ctx.save();
  const topX = 2;
  const topY = -44;

  function drawOne(cx, cy, r) {
    ctx.beginPath();
    ctx.moveTo(cx, cy - r + 1);
    ctx.quadraticCurveTo((cx + topX) / 2 + 4, cy - r - 12, topX, topY);
    ctx.strokeStyle = col("#4E7A2E");
    ctx.lineWidth = 1.8;
    ctx.lineCap = "round";
    ctx.stroke();

    ellipse(ctx, cx + 1, cy + 2.5, r, r);
    ctx.fillStyle = col("#000000", 0.2);
    ctx.fill();

    const grad = ctx.createRadialGradient(cx - r * 0.3, cy - r * 0.4, 0, cx - r * 0.3, cy - r * 0.4, r * 1.5);
    grad.addColorStop(0, col("#FF5A6B"));
    grad.addColorStop(0.55, col("#C21E3A"));
    grad.addColorStop(1, col("#7E0F26"));
    ellipse(ctx, cx, cy, r, r);
    ctx.fillStyle = grad;
    ctx.fill();

    ellipse(ctx, cx - r * 0.375, cy - r * 0.55, r * 0.225, r * 0.15);
    ctx.fillStyle = col("#FFFFFF", 0.6);
    ctx.fill();
  }

  drawOne(-11, -13, 11);
  drawOne(11, -10, 10.5);

  ellipse(ctx, topX, topY + 1.5, 5, 3);
  ctx.fillStyle = col("#5F9238");
  ctx.fill();
  ctx.restore();
}

export function drawGarnish(kind, ctx, time = 0) {
  switch (kind) {
    case "citrusWheel":
      citrusWheel(ctx);
      break;
    case "mint":
      mint(ctx, time);
      break;
    case "berries":
      berries(ctx);
      break;
    case "starFruit":
      starFruit(ctx);
      break;
    case "lemonWedge":
      lemonWedge(ctx);
      break;
    case "cherry":
      cherries(ctx);
      break;
    default:
      break;
  }
}

// Standalone canvas badge for the detail card / history rows.
export function garnishCanvas(kind, size = 44) {
  const c = document.createElement("canvas");
  const dpr = Math.min(window.devicePixelRatio || 1, 3);
  c.width = Math.round(size * dpr);
  c.height = Math.round(size * dpr);
  c.style.width = size + "px";
  c.style.height = size + "px";
  c.className = "garnish-icon";
  const ctx = c.getContext("2d");
  ctx.scale(dpr, dpr);
  ctx.translate(size / 2, size * 0.88);
  const s = size / 54;
  ctx.scale(s, s);
  drawGarnish(kind, ctx, 0);
  return c;
}
