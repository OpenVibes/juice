// Feed screen: events newest first with type icons and filters.

import { get } from "../api.js";
import { h, button, title, empty, go } from "../ui.js";
import { EVENT_META, eventIcon } from "../parts.js";
import { ago, when } from "../time.js";

const FILTERS = [
  ["all", "All"],
  ["empty", "Empty"],
  ["refilled", "Refilled"],
  ["low", "Low"],
  ["error", "Errors"],
  ["computer", "Computers"],
];

export async function feed(_, ctx) {
  ctx.setTitle("Feed");
  let filter = "all";
  let events = [];
  let alive = true;

  ctx.onCleanup(() => (alive = false));

  const bar = h("div.filter-bar");
  const list = h("div.feed-list");

  function drawFilters() {
    bar.replaceChildren(
      ...FILTERS.map(([val, label]) =>
        button(
          label,
          () => {
            filter = val;
            drawFilters();
            drawList();
          },
          filter === val ? "pill accent" : "pill",
        ),
      ),
    );
  }

  function matches(ev) {
    if (filter === "all") return true;
    if (filter === "computer") return ev.type === "computer_offline" || ev.type === "computer_online";
    if (filter === "error") return ev.type === "error" || ev.type === "recovered";
    return ev.type === filter;
  }

  function drawList() {
    const shown = [...events].reverse().filter(matches);
    if (!shown.length) {
      list.replaceChildren(empty("No events match yet."));
      return;
    }
    list.replaceChildren(
      ...shown.map((ev) => {
        const meta = EVENT_META[ev.type] || { cls: "" };
        return h(
          "button.feed-row",
          {
            type: "button",
            onclick: () => {
              if (ev.glass_id) go(`shelf?glass=${encodeURIComponent(ev.glass_id)}`);
            },
          },
          h("span.feed-ico", { class: meta.cls }, eventIcon(ev.type)),
          h(
            "div.feed-body",
            {},
            h("strong", {}, ev.title || ev.type),
            ev.body ? h("small", {}, ev.body) : null,
          ),
          h("span.feed-time", { title: when(ev.at) }, `${ago(ev.at)} · ${when(ev.at)}`),
        );
      }),
    );
  }

  async function load() {
    const data = await get("/feed?limit=100");
    if (!alive) return;
    events = data.events || [];
    drawList();
  }

  drawFilters();
  await load();

  ctx.on("feed", () => load().catch(() => {}));
  ctx.on("connected", () => load().catch(() => {}));

  return h("div.feed-page", {}, title("Feed"), bar, list);
}
