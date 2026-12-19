// Shared constants and tiny SVG glyphs.

export const MIN_PASSWORD = 10;

export const CUPS = [
  ["tightest", "Tightest"],
  ["short", "Short window"],
  ["week", "Week"],
];

export const EMPTY_PRESETS = ["Juice is over", "Juice khatam"];

export const EVENT_META = {
  empty: { label: "Empty", cls: "bad", icon: "empty" },
  refilled: { label: "Refilled", cls: "ok", icon: "refill" },
  low: { label: "Low", cls: "warn", icon: "low" },
  error: { label: "Error", cls: "bad", icon: "error" },
  recovered: { label: "Recovered", cls: "ok", icon: "ok" },
  computer_offline: { label: "Offline", cls: "warn", icon: "offline" },
  computer_online: { label: "Online", cls: "ok", icon: "online" },
};

const SVG_NS = "http://www.w3.org/2000/svg";

function svgIcon(paths, size = 15, cls = "") {
  const s = document.createElementNS(SVG_NS, "svg");
  s.setAttribute("viewBox", "0 0 20 20");
  s.setAttribute("width", String(size));
  s.setAttribute("height", String(size));
  s.setAttribute("fill", "none");
  s.setAttribute("stroke", "currentColor");
  s.setAttribute("stroke-width", "1.75");
  s.setAttribute("stroke-linecap", "round");
  s.setAttribute("stroke-linejoin", "round");
  s.setAttribute("aria-hidden", "true");
  if (cls) s.setAttribute("class", cls);
  for (const p of paths) {
    const el = document.createElementNS(SVG_NS, p.tag || "path");
    for (const [k, v] of Object.entries(p)) {
      if (k !== "tag") el.setAttribute(k, String(v));
    }
    s.append(el);
  }
  return s;
}

export function osGlyph(os) {
  const k = String(os || "").toLowerCase();
  if (k === "macos" || k === "darwin") {
    // Minimal laptop silhouette
    return svgIcon(
      [
        { d: "M4 5.5h12v7.5H4z" },
        { d: "M2.5 14.5h15" },
      ],
      15,
      "os-glyph",
    );
  }
  if (k === "linux") {
    // Terminal prompt silhouette
    return svgIcon(
      [
        { d: "M3 5h14v10H3z" },
        { d: "M6.5 8.5l2.5 2-2.5 2" },
        { d: "M10.5 12.5h3" },
      ],
      15,
      "os-glyph",
    );
  }
  if (k === "windows") {
    return svgIcon(
      [
        { d: "M3.5 4.5h5.5v5.5H3.5z" },
        { d: "M11 4.5h5.5v5.5H11z" },
        { d: "M3.5 12h5.5v3.5H3.5z" },
        { d: "M11 12h5.5v3.5H11z" },
      ],
      15,
      "os-glyph",
    );
  }
  return svgIcon([{ d: "M4 5h12v10H4z" }, { d: "M8 17h4" }], 15, "os-glyph");
}

export function eventIcon(type) {
  switch (type) {
    case "empty":
      return svgIcon(
        [
          { d: "M6 4h8l-1 12H7L6 4z" },
          { d: "M5 4h10" },
        ],
        15,
      );
    case "refilled":
      return svgIcon(
        [
          { d: "M6 4h8l-1 12H7L6 4z" },
          { d: "M6.6 10h6.8" },
          { d: "M10 1.5v3" },
        ],
        15,
      );
    case "low":
      return svgIcon(
        [
          { d: "M6 4h8l-1 12H7L6 4z" },
          { d: "M6.8 13h6.4" },
        ],
        15,
      );
    case "error":
      return svgIcon(
        [
          { tag: "circle", cx: "10", cy: "10", r: "7" },
          { d: "M10 6.5v4" },
          { d: "M10 13.5h.01" },
        ],
        15,
      );
    case "recovered":
    case "computer_online":
      return svgIcon(
        [
          { tag: "circle", cx: "10", cy: "10", r: "7" },
          { d: "M7 10.2l2 2 4-4.2" },
        ],
        15,
      );
    case "computer_offline":
      return svgIcon(
        [
          { d: "M3 3l14 14" },
          { d: "M6 12.5a6 6 0 016.8-1" },
          { d: "M10 15.5h.01" },
        ],
        15,
      );
    default:
      return svgIcon([{ tag: "circle", cx: "10", cy: "10", r: "3" }], 15);
  }
}

export function refreshIcon(size = 14) {
  return svgIcon(
    [
      { d: "M15.5 10a5.5 5.5 0 11-1.6-3.9" },
      { d: "M15.5 4.2v2.9h-2.9" },
    ],
    size,
  );
}

export function glassColor(g) {
  return (Array.isArray(g?.colors) && g.colors[0]) || "#FF6F91";
}

export function glassName(g) {
  return g?.custom_name || g?.name || g?.provider_id || "Glass";
}
