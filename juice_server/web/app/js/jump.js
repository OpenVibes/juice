// ⌘K / Ctrl+K command palette to jump to any screen, computer, or glass.

import { get } from "./api.js";
import { h, dialog, go } from "./ui.js";
import { glassColor, glassName } from "./parts.js";

const SCREENS = [
  { label: "Shelf", kind: "Screen", path: "shelf" },
  { label: "History", kind: "Screen", path: "history" },
  { label: "Feed", kind: "Screen", path: "feed" },
  { label: "Settings", kind: "Screen", path: "settings" },
];

export async function jump() {
  const q = h("input.jump-input", {
    type: "search",
    placeholder: "Jump to a glass or screen…",
    "aria-label": "Jump to",
    autocomplete: "off",
  });
  const list = h("div.jump-list", { role: "listbox" });
  let items = [...SCREENS];
  let active = 0;

  const d = dialog("Jump to", q, list);
  d.classList.add("jump");

  function draw() {
    const words = q.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
    const hits = items
      .filter((it) => words.every((w) => `${it.label} ${it.kind} ${it.sub || ""}`.toLowerCase().includes(w)))
      .slice(0, 32);
    active = Math.min(active, Math.max(0, hits.length - 1));
    list.replaceChildren(
      ...hits.map((it, i) =>
        h(
          "a.jump-item",
          {
            href: "#/" + it.path,
            role: "option",
            "aria-selected": i === active ? "true" : "false",
            class: i === active ? "on" : "",
            onclick: () => d.close(),
          },
          h(
            "span.jump-left",
            {},
            it.color ? h("span.dot", { style: `background:${it.color}` }) : null,
            h("span", {}, it.label),
          ),
          h("small", {}, it.kind),
        ),
      ),
    );
    if (!hits.length) list.append(h("p.empty", {}, "Nothing matches."));
    list.querySelector(".on")?.scrollIntoView({ block: "nearest" });
  }

  q.addEventListener("input", () => {
    active = 0;
    draw();
  });
  q.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      e.preventDefault();
      d.close();
      return;
    }
    const nodes = list.querySelectorAll(".jump-item");
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      active = (active + (e.key === "ArrowDown" ? 1 : Math.max(0, nodes.length - 1))) % Math.max(1, nodes.length);
      draw();
    } else if (e.key === "Enter") {
      e.preventDefault();
      const el = nodes[active];
      if (el) {
        d.close();
        go(el.getAttribute("href").slice(2));
      }
    }
  });

  draw();
  q.focus();

  try {
    const shelf = await get("/shelf");
    const extra = [];
    for (const c of shelf.computers || []) {
      for (const g of c.glasses || []) {
        const pct = g.state === "missing" ? "not installed" : g.state === "error" ? "can't read" : `${Math.round(g.percent_left ?? 0)}%`;
        extra.push({
          label: glassName(g),
          sub: c.name,
          kind: `${c.name} · ${pct}`,
          color: glassColor(g),
          path: `shelf?glass=${encodeURIComponent(g.id)}`,
        });
      }
    }
    items = [...SCREENS, ...extra];
    if (d.open) draw();
  } catch {}
}
