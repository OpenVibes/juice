// Glass detail drawer (side card on desktop, full screen sheet on phones).

import { get, patch } from "./api.js";
import { h, button, input, toast } from "./ui.js";
import { garnishCanvas } from "./glass/garnish.js";
import { historyChart } from "./chart.js";
import { CUPS, glassColor, glassName } from "./parts.js";
import { ago, countdown, resetClock } from "./time.js";

export function openGlassDetail({ glassId, initialGlass, computerName, settings, onClose, onChanged }) {
  let glass = initialGlass || null;
  let rangeHours = 24;
  let historyData = null;
  let alive = true;

  const backdrop = h("div.drawer-backdrop", {
    onclick: () => close(),
  });
  const panel = h("aside.drawer", {
    role: "dialog",
    "aria-modal": "true",
    "aria-label": "Glass details",
  });

  function close() {
    if (!alive) return;
    alive = false;
    document.removeEventListener("keydown", onKey);
    backdrop.remove();
    panel.remove();
    onClose?.();
  }

  function onKey(e) {
    if (e.key === "Escape") {
      e.preventDefault();
      close();
    }
  }
  document.addEventListener("keydown", onKey);

  function render() {
    if (!alive) return;
    if (!glass) {
      panel.replaceChildren(
        h("div.drawer-head", {}, h("h2", {}, "Loading…"), button("×", close, "icon quiet", { "aria-label": "Close" })),
        h("p.muted", {}, "Reading glass details…"),
      );
      return;
    }

    const c1 = glassColor(glass);
    const c2 = glass.colors?.[1] || null;
    const name = glassName(glass);
    const isMissing = glass.state === "missing";
    const isError = glass.state === "error";
    const isEmpty = glass.state === "empty";
    const isStale = glass.state === "stale";
    const compTitle = glass.computer?.name || computerName || "";

    const subtitle = isMissing
      ? "Not installed"
      : isError
        ? "Can't read"
        : isEmpty
          ? settings?.empty_text || "Juice is over"
          : `${Math.round(glass.percent_left ?? 0)}% left${glass.cup_window ? " · " + (glass.windows?.find((w) => w.id === glass.cup_window)?.title || glass.cup_window) : ""}`;

    const head = h(
      "div.drawer-head",
      {},
      h(
        "div.drawer-title",
        {},
        garnishCanvas(glass.garnish || "none", 44),
        h(
          "div",
          {},
          h("h2", {}, name),
          h("p.drawer-sub", { class: isError || isStale ? "warn" : isEmpty ? "muted" : "" }, subtitle),
          compTitle ? h("small.muted", {}, compTitle) : null,
        ),
      ),
      button("×", close, "icon quiet", { "aria-label": "Close" }),
    );

    const pills =
      glass.account || glass.plan
        ? h(
            "div.pill-row",
            {},
            glass.account ? h("span.pill", {}, glass.account) : null,
            glass.plan
              ? h("span.pill.tinted", { style: `--pill:${c1}` }, glass.plan)
              : null,
            glass.hidden ? h("span.pill.warn", {}, "Hidden") : null,
            glass.from_last_session ? h("span.pill", {}, "Last session") : null,
          )
        : glass.hidden
          ? h("div.pill-row", {}, h("span.pill.warn", {}, "Hidden"))
          : null;

    // Windows list with juice-coloured bars
    const windows = glass.windows || [];
    const windowSection = h(
      "div.drawer-section",
      {},
      h("div.section-kicker", {}, "Windows"),
      windows.length
        ? h(
            "div.win-list",
            {},
            windows.map((w) => {
              const p = Math.max(0, Math.min(100, Number(w.percent_left ?? 0)));
              const low = p < (settings?.low_percent ?? 20);
              const barStyle = `width:${p > 0 ? Math.max(3, p) : 0}%;background:linear-gradient(90deg, ${c1}, ${c2 || c1})`;
              return h(
                "div.win-row",
                { class: w.id === glass.cup_window ? "active" : "" },
                h(
                  "div.win-top",
                  {},
                  h("span.win-title", {}, w.title || w.id),
                  h("span.win-pct", { class: low ? "warn" : "" }, `${Math.round(p)}%`),
                ),
                h("div.win-track", {}, h("div.win-fill", { style: barStyle })),
                w.resets_at
                  ? h(
                      "div.win-meta",
                      {},
                      `refills at ${resetClock(w.resets_at)} · ${countdown(w.resets_at)}`,
                    )
                  : null,
              );
            }),
          )
        : h("p.muted.fine", {}, isMissing ? "CLI is not installed on this computer." : "No usage windows reported yet."),
    );

    const errBox = glass.error
      ? h("div.error-box", {}, h("strong", {}, isStale ? "Latest read failed · showing older data" : "Error"), h("p", {}, glass.error))
      : null;

    // Cup choice segmented control
    const cupSection = !isMissing
      ? h(
          "div.drawer-section",
          {},
          h("div.section-kicker", {}, "Cup shows"),
          h(
            "div.seg",
            { role: "group", "aria-label": "Cup window" },
            CUPS.map(([val, label]) =>
              button(
                label,
                async () => {
                  const updated = await patch(`/glasses/${encodeURIComponent(glass.id)}`, { cup: val });
                  glass = { ...glass, ...updated };
                  toast(`Cup set to ${label}.`);
                  render();
                  onChanged?.(glass);
                },
                (glass.cup || "tightest") === val ? "seg-btn on" : "seg-btn",
              ),
            ),
          ),
        )
      : null;

    // History chart (24 h / 7 d)
    const histSection = h(
      "div.drawer-section",
      {},
      h(
        "div.section-kicker-row",
        {},
        h("span.section-kicker", {}, "History"),
        h(
          "div.seg.mini",
          {},
          [24, 168].map((hrs) =>
            button(
              hrs === 24 ? "24 h" : "7 d",
              async () => {
                rangeHours = hrs;
                historyData = null;
                render();
                await loadHistory();
              },
              rangeHours === hrs ? "seg-btn on" : "seg-btn",
            ),
          ),
        ),
      ),
      historyData
        ? historyChart({
            windows: historyData.windows || [],
            colors: glass.colors || [],
            hours: rangeHours,
            height: 164,
            compact: true,
          })
        : h("div.chart-empty", {}, "Loading history…"),
    );

    // Rename & hide/unhide
    const nameInput = input(glass.custom_name || "", {
      placeholder: glass.name || glass.provider_id,
      maxlength: 60,
      "aria-label": "Custom glass name",
    });
    const prefsSection = h(
      "div.drawer-section",
      {},
      h("div.section-kicker", {}, "Customize"),
      h(
        "form.inline-form",
        {
          onsubmit: async (e) => {
            e.preventDefault();
            const val = nameInput.value.trim();
            try {
              const updated = await patch(`/glasses/${encodeURIComponent(glass.id)}`, {
                custom_name: val || null,
              });
              glass = { ...glass, ...updated };
              toast(val ? `Renamed to ${val}.` : "Name reset to default.");
              render();
              onChanged?.(glass);
            } catch (err) {
              toast(err.message);
            }
          },
        },
        nameInput,
        h("button.small", { type: "submit" }, "Rename"),
        glass.custom_name
          ? button(
              "Reset",
              async () => {
                const updated = await patch(`/glasses/${encodeURIComponent(glass.id)}`, { custom_name: null });
                glass = { ...glass, ...updated };
                toast("Name reset.");
                render();
                onChanged?.(glass);
              },
              "quiet small",
            )
          : null,
      ),
      h(
        "div.actions",
        { style: "margin-top:10px" },
        button(
          glass.hidden ? "Unhide glass" : "Hide glass",
          async () => {
            const nextHidden = !glass.hidden;
            const updated = await patch(`/glasses/${encodeURIComponent(glass.id)}`, { hidden: nextHidden });
            glass = { ...glass, ...updated };
            toast(nextHidden ? "Glass hidden from shelf." : "Glass back on shelf.");
            render();
            onChanged?.(glass);
          },
          glass.hidden ? "primary small" : "quiet small",
        ),
      ),
    );

    const sourceParts = [];
    if (glass.source) sourceParts.push(`from ${glass.source}`);
    if (glass.fetched_at) sourceParts.push(`read ${ago(glass.fetched_at)}`);
    const footer = sourceParts.length
      ? h("p.drawer-foot.mono", {}, sourceParts.join(" · "))
      : null;

    panel.replaceChildren(
      ...[head, pills, errBox, windowSection, cupSection, histSection, prefsSection, footer].filter(Boolean),
    );
  }

  async function loadGlass() {
    try {
      const full = await get(`/glasses/${encodeURIComponent(glassId)}`);
      if (!alive) return;
      glass = full;
      render();
    } catch (err) {
      if (alive && !glass) toast(err.message);
    }
  }

  async function loadHistory() {
    try {
      const hData = await get(`/glasses/${encodeURIComponent(glassId)}/history?hours=${rangeHours}`);
      if (!alive) return;
      historyData = hData;
      render();
    } catch {
      if (!alive) return;
      historyData = { windows: [] };
      render();
    }
  }

  document.body.append(backdrop, panel);
  render();
  loadGlass();
  loadHistory();

  return {
    close,
    updateGlass(next) {
      if (!alive || !next) return;
      glass = { ...glass, ...next };
      render();
    },
    get id() {
      return glassId;
    },
  };
}
