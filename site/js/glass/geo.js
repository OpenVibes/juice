// Glass geometry, sRGB colour helpers, and deterministic 64-bit hashing.
// Ported faithfully from macos/Sources/Juice/Painting/GlassGeometry.swift and Model/Models.swift.

export const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

export function smoothstep(a, b, x) {
  const t = clamp((x - a) / (b - a), 0, 1);
  return t * t * (3 - 2 * t);
}

export function rotatePoint(px, py, cx, cy, a) {
  const dx = px - cx;
  const dy = py - cy;
  const c = Math.cos(a);
  const s = Math.sin(a);
  return [cx + dx * c - dy * s, cy + dx * s + dy * c];
}

export class JColor {
  constructor(r, g, b, a = 1) {
    this.r = r;
    this.g = g;
    this.b = b;
    this.a = a;
  }

  static hex(input) {
    let s = String(input || "#FF6F91").trim();
    if (s.startsWith("#")) s = s.slice(1);
    if (s.length === 3) s = s.split("").map((c) => c + c).join("");
    const v = parseInt(s, 16) || 0;
    if (s.length === 8) {
      return new JColor(
        ((v >>> 24) & 0xff) / 255,
        ((v >>> 16) & 0xff) / 255,
        ((v >>> 8) & 0xff) / 255,
        (v & 0xff) / 255,
      );
    }
    return new JColor(
      ((v >>> 16) & 0xff) / 255,
      ((v >>> 8) & 0xff) / 255,
      (v & 0xff) / 255,
      1,
    );
  }

  mix(other, t) {
    const k = clamp(t, 0, 1);
    return new JColor(
      this.r + (other.r - this.r) * k,
      this.g + (other.g - this.g) * k,
      this.b + (other.b - this.b) * k,
      this.a + (other.a - this.a) * k,
    );
  }

  lighter(t) {
    return this.mix(WHITE, t);
  }

  darker(t) {
    return this.mix(DARK_MIX, t);
  }

  opacity(x) {
    return new JColor(this.r, this.g, this.b, this.a * x);
  }

  css(alphaMul = 1) {
    const r = Math.round(clamp(this.r, 0, 1) * 255);
    const g = Math.round(clamp(this.g, 0, 1) * 255);
    const b = Math.round(clamp(this.b, 0, 1) * 255);
    const a = clamp(this.a * alphaMul, 0, 1);
    return `rgba(${r},${g},${b},${a.toFixed(4)})`;
  }

  hexString() {
    const h = (x) => Math.round(clamp(x, 0, 1) * 255).toString(16).padStart(2, "0").toUpperCase();
    return `#${h(this.r)}${h(this.g)}${h(this.b)}`;
  }
}

const WHITE = new JColor(1, 1, 1, 1);
const DARK_MIX = new JColor(0.05, 0.02, 0.03, 1);

export const BRAND = {
  ink: JColor.hex("#120E10"),
  grapefruit: JColor.hex("#FF6F91"),
  mint: JColor.hex("#7FE0C4"),
  amber: JColor.hex("#FFC24B"),
  red: JColor.hex("#FF6B6B"),
  cream: JColor.hex("#F4EDEF"),
  dim: JColor.hex("#A99B9B"),
  stickerInk: JColor.hex("#2B1B20"),
  stickerTop: JColor.hex("#FBF1E4"),
  stickerBot: JColor.hex("#EBDAC5"),
  stickerTape: JColor.hex("#FFD9A0"),
  strawBase: JColor.hex("#F7F0EC"),
};

// Nominal tumbler units. Origin = centre of the bottom; y grows downward (glass sits at negative y).
export const GlassGeo = {
  H: 232,
  wt: 67,
  wb: 49,
  baseT: 17,
  wall: 4.4,
  rimRy: 9,
  corner: 16,
  headroom: 64,
  get paintedHeight() {
    return this.H + this.headroom + this.rimRy;
  },
  outerHW(y) {
    return this.wb + (this.wt - this.wb) * clamp(-y / this.H, 0, 1);
  },
  innerHW(y) {
    return this.outerHW(y) - this.wall;
  },
};

export function traceTrapezoid(ctx, topY, topHW, bottomY, bottomHW, radius, newSubpath = true) {
  const dlx = -bottomHW - -topHW;
  const dly = bottomY - topY;
  const ll = Math.max(0.001, Math.hypot(dlx, dly));
  const uxL = dlx / ll;
  const uyL = dly / ll;

  const drx = bottomHW - topHW;
  const dry = bottomY - topY;
  const lr = Math.max(0.001, Math.hypot(drx, dry));
  const uxR = drx / lr;
  const uyR = dry / lr;

  if (newSubpath) ctx.beginPath();
  ctx.moveTo(-topHW, topY);
  ctx.lineTo(-bottomHW - uxL * radius, bottomY - uyL * radius);
  ctx.quadraticCurveTo(-bottomHW, bottomY, -bottomHW + radius, bottomY);
  ctx.lineTo(bottomHW - radius, bottomY);
  ctx.quadraticCurveTo(bottomHW, bottomY, bottomHW - uxR * radius, bottomY - uyR * radius);
  ctx.lineTo(topHW, topY);
  ctx.closePath();
}

export function traceOuter(ctx, newSubpath = true) {
  traceTrapezoid(ctx, -GlassGeo.H, GlassGeo.wt, 0, GlassGeo.wb, GlassGeo.corner, newSubpath);
}

export function traceInner(ctx, newSubpath = true) {
  traceTrapezoid(
    ctx,
    -GlassGeo.H,
    GlassGeo.innerHW(-GlassGeo.H),
    -GlassGeo.baseT,
    GlassGeo.innerHW(-GlassGeo.baseT),
    11,
    newSubpath,
  );
}

export function traceRoundedRect(ctx, x, y, w, h, r, newSubpath = true) {
  const rr = Math.min(r, w / 2, h / 2);
  if (newSubpath) ctx.beginPath();
  ctx.moveTo(x + rr, y);
  ctx.lineTo(x + w - rr, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + rr);
  ctx.lineTo(x + w, y + h - rr);
  ctx.quadraticCurveTo(x + w, y + h, x + w - rr, y + h);
  ctx.lineTo(x + rr, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - rr);
  ctx.lineTo(x, y + rr);
  ctx.quadraticCurveTo(x, y, x + rr, y);
  ctx.closePath();
}

export function traceArcPoly(ctx, cx, cy, rx, ry, a0, a1, steps = 36) {
  ctx.beginPath();
  for (let i = 0; i <= steps; i++) {
    const t = a0 + ((a1 - a0) * i) / steps;
    const x = cx + rx * Math.cos(t);
    const y = cy + ry * Math.sin(t);
    if (i === 0) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  }
}

// Deterministic 64-bit FNV-1a + SplitMix64 (matches Swift Hash enum bit-for-bit).
const MASK64 = 0xffffffffffffffffn;
const C1 = 0x9e3779b97f4a7c15n;
const C2 = 0xbf58476d1ce4e5b9n;
const C3 = 0x94d049bb133111ebn;
const FNV_OFFSET = 1469598103934665603n;
const FNV_PRIME = 1099511628211n;
const INV_53 = 1 / 9007199254740992;
const enc = new TextEncoder();

export function hashSeed(str) {
  let h = FNV_OFFSET;
  const bytes = enc.encode(String(str));
  for (let i = 0; i < bytes.length; i++) {
    h = ((h ^ BigInt(bytes[i])) * FNV_PRIME) & MASK64;
  }
  return h;
}

export function h01(seed, k) {
  let z = (seed + BigInt.asUintN(64, BigInt(k)) * C1) & MASK64;
  z = ((z ^ (z >> 30n)) * C2) & MASK64;
  z = ((z ^ (z >> 27n)) * C3) & MASK64;
  z = (z ^ (z >> 31n)) & MASK64;
  return Number(z >> 11n) * INV_53;
}
