// Settings screen: account, keys (with one-time token & reporter command), computers,
// display & threshold prefs, phone notifications, activity with undo, and AI access (MCP).

import { get, post, patch, del } from "../api.js";
import { h, button, form, field, input, select, title, toast, dialog, snippet, empty, confirmDialog, kept } from "../ui.js";
import { CUPS, EMPTY_PRESETS, MIN_PASSWORD, osGlyph } from "../parts.js";
import { ago, when } from "../time.js";

const SCOPES = [
  ["reporter", "Reporter: report readings"],
  ["read", "Read: view & MCP read"],
  ["full", "Full: everything"],
];

const NOTIFY_KEYS = [
  ["empty", "Out of juice"],
  ["refilled", "Refilled"],
  ["low", "Running low"],
  ["error", "Read errors"],
  ["offline", "Computer offline"],
];

const serverOrigin = () => location.origin;

const reporterSetupCmd = (token) =>
  `curl -fsS ${serverOrigin()}/reporter.py -o ~/.local/bin/juice-reporter && python3 ~/.local/bin/juice-reporter setup --server ${serverOrigin()} --key ${token} && python3 ~/.local/bin/juice-reporter install-service`;

const mcpAddCmd = (token) =>
  `claude mcp add --transport http juice ${serverOrigin()}/mcp --header "Authorization: Bearer ${token}"`;

const panel = (name, ...body) => h("section.panel", {}, h("h2", {}, name), ...body);

function accountPanel(user) {
  const name = kept("acct-name", input(user.name || "", { autocomplete: "name", maxlength: 80 }));
  const current = input("", { type: "password", required: true, autocomplete: "current-password" });
  const fresh = input("", { type: "password", required: true, minlength: MIN_PASSWORD, autocomplete: "new-password" });
  return panel(
    "Account",
    h("p.muted.fine", {}, user.email, " · ", h("span.pill", {}, user.role || "owner")),
    form(
      [field("Name", name)],
      async () => {
        await patch("/me", { name: name.value.trim() });
        toast("Name saved.");
      },
      "Save name",
    ),
    h("h3", {}, "Password"),
    form(
      [
        field("Current password", current),
        field("New password", fresh, `At least ${MIN_PASSWORD} characters.`),
      ],
      async (f) => {
        await patch("/me", { current_password: current.value, password: fresh.value });
        f.reset();
        toast("Password updated.");
      },
      "Change password",
    ),
    h("h3", {}, "Sessions"),
    h("p.muted.fine", {}, "Signs out every browser and revokes every API key of this account, including this one."),
    h(
      "div.actions",
      {},
      button(
        "Sign out everywhere",
        () =>
          confirmDialog(
            "Sign out everywhere?",
            "Every session and API key of this account stops working. Reporters using your keys will stop until updated.",
            "Sign out everywhere",
            async () => {
              await post("/auth/logout-all");
              location.reload();
            },
          ),
        "danger quiet small",
      ),
    ),
  );
}

function keysPanel(initialKeys) {
  const list = h("div.rows");

  const draw = (items) => {
    list.replaceChildren(
      ...(items.length
        ? items.map((k) =>
            h(
              "div.row",
              {},
              h("span.pill", { class: k.scope === "reporter" ? "accent" : "" }, k.scope),
              h(
                "div.row-main",
                {},
                h("strong", {}, k.name || "Key"),
                h("small.mono", {}, (k.prefix || "") + "…"),
              ),
              h("span.row-meta", {}, k.last_used_at ? "used " + ago(k.last_used_at) : "never used"),
              button(
                "Revoke",
                () =>
                  confirmDialog(
                    `Revoke “${k.name || k.prefix}”?`,
                    "Anything using this key stops working immediately.",
                    "Revoke",
                    async () => {
                      await del(`/keys/${k.id}`);
                      const next = await get("/keys");
                      draw(Array.isArray(next) ? next : next.keys || []);
                      toast("Key revoked.");
                    },
                  ),
                "quiet small",
              ),
            ),
          )
        : [empty("No keys yet. Create a reporter key below to connect a computer.")]),
    );
  };
  draw(initialKeys);

  const name = input("", { placeholder: "Home Server", maxlength: 80, required: true });
  const scope = select(SCOPES, "reporter");

  return panel(
    "Keys",
    h("p.muted.fine", {}, "For computer reporters, scripts, and AI tools. Each key is shown once when created."),
    list,
    form(
      [h("div.two", {}, field("Name", name), field("Scope", scope))],
      async (f) => {
        const res = await post("/keys", { name: name.value.trim(), scope: scope.value });
        f.reset();
        scope.value = "reporter";
        const next = await get("/keys");
        draw(Array.isArray(next) ? next : next.keys || []);
        const keyScope = res.key?.scope || scope.value;
        dialog(
          "Copy the key now",
          h("p.muted.fine", {}, "This token won't be shown again."),
          snippet(res.token),
          keyScope === "reporter"
            ? [
                h("h3", {}, "Set up the reporter on a computer"),
                h("p.muted.fine", {}, "Run this on Linux or macOS:"),
                snippet(reporterSetupCmd(res.token)),
              ]
            : [
                h("h3", {}, "Add to Claude Code"),
                snippet(mcpAddCmd(res.token)),
              ],
        );
      },
      "Make key",
    ),
  );
}

function aiAccessPanel() {
  return panel(
    "AI access",
    h("p.muted.fine", {}, "Connect Claude Code to see your juice levels via MCP. Use a read key to only look, or a full key to also refresh."),
    snippet(mcpAddCmd("juk_YOUR_KEY")),
    h("h3", {}, "Reporter setup"),
    h("p.muted.fine", {}, "With a reporter key, on the computer you want to track:"),
    snippet(reporterSetupCmd("juk_YOUR_REPORTER_KEY")),
  );
}

function prefsPanel(settings, onSaved) {
  const lowInput = input(String(settings.low_percent ?? 20), { type: "number", min: 1, max: 90, required: true });
  const emptyInput = input(settings.empty_text || "Juice is over", { maxlength: 32, required: true });
  const cupSel = select(CUPS, settings.default_cup || "tightest");
  const showAcc = h("input", { type: "checkbox", checked: !!settings.show_accounts });

  const presets = h(
    "div.preset-row",
    {},
    EMPTY_PRESETS.map((p) =>
      button(
        p,
        () => {
          emptyInput.value = p;
        },
        "quiet small",
      ),
    ),
  );

  return panel(
    "Display & thresholds",
    form(
      [
        h(
          "div.two",
          {},
          field("Low threshold (%)", lowInput, "Below this turns amber."),
          field("Default cup", cupSel),
        ),
        field("Empty sticker text", emptyInput),
        presets,
        h("label.check", {}, showAcc, h("span", {}, "Show accounts and plans under glasses")),
      ],
      async () => {
        const updated = await patch("/settings", {
          low_percent: Number(lowInput.value),
          empty_text: emptyInput.value.trim() || "Juice is over",
          default_cup: cupSel.value,
          show_accounts: showAcc.checked,
        });
        toast("Preferences saved.");
        onSaved?.(updated);
      },
      "Save preferences",
    ),
  );
}

function notifyPanel(settings) {
  const cur = settings.notify || {};
  const boxes = NOTIFY_KEYS.map(([key, label]) => {
    const cb = h("input", { type: "checkbox", checked: !!cur[key] });
    cb.onchange = async () => {
      try {
        const nextNotify = { ...cur };
        NOTIFY_KEYS.forEach(([k], idx) => {
          nextNotify[k] = boxes[idx].cb.checked;
        });
        await patch("/settings", { notify: nextNotify });
        toast("Notification settings saved.");
      } catch (err) {
        cb.checked = !cb.checked;
        toast(err.message);
      }
    };
    return { key, cb, node: h("label.check", {}, cb, h("span", {}, label)) };
  });

  return panel(
    "Phone notifications",
    h("p.muted.fine", {}, "Which events trigger notifications on the Android app. The Feed always records every event."),
    h("div.notify-list", {}, boxes.map((b) => b.node)),
  );
}

function computersPanel(computers, onReload) {
  const list = h("div.rows");

  const draw = (items) => {
    list.replaceChildren(
      ...(items.length
        ? items.map((c) => {
            const nameIn = input(c.name, { maxlength: 60, "aria-label": `Rename ${c.name}` });
            return h(
              "div.row",
              {},
              osGlyph(c.os),
              h(
                "div.row-main",
                {},
                h("strong", {}, c.name),
                h("small.mono", {}, [c.os, c.client, c.online ? "online" : c.last_seen ? "seen " + ago(c.last_seen) : "offline"].filter(Boolean).join(" · ")),
              ),
              button(
                "Rename",
                () => {
                  const d = dialog(
                    `Rename ${c.name}`,
                    form(
                      [field("Display name", nameIn)],
                      async () => {
                        await patch(`/computers/${c.id}`, { name: nameIn.value.trim() });
                        d.close();
                        toast("Computer renamed.");
                        await onReload();
                      },
                      "Save name",
                    ),
                  );
                },
                "quiet small",
              ),
              button(
                "Remove",
                () =>
                  confirmDialog(
                    `Remove “${c.name}”?`,
                    "Removes this computer, its glasses, and history. You can undo this in Activity for 30 days.",
                    "Remove",
                    async () => {
                      await del(`/computers/${c.id}`);
                      toast("Computer removed.");
                      await onReload();
                    },
                  ),
                "danger quiet small",
              ),
            );
          })
        : [empty("No computers have reported yet.")]),
    );
  };
  draw(computers);
  return { el: panel("Computers", list), draw };
}

function activityPanel(ctx, onUndone) {
  const list = h("div.rows");
  const load = async () => {
    const raw = await get("/activity?limit=50");
    const items = Array.isArray(raw) ? raw : raw.activity || [];
    list.replaceChildren(
      ...(items.length
        ? items.map((a) =>
            h(
              "div.row",
              {},
              h("span.via", {}, a.via || "web"),
              h(
                "div.row-main",
                {},
                h("strong", {}, a.summary || a.action),
                h("small.mono", {}, `${a.who || "you"} · ${when(a.at)}`),
              ),
              a.undoable
                ? button(
                    "Undo",
                    async () => {
                      await post(`/activity/${a.id}/undo`);
                      toast("Undone.");
                      await load();
                      await onUndone?.();
                    },
                    "quiet small",
                  )
                : null,
            ),
          )
        : [empty("Changes you make to glasses, computers, and settings appear here.")]),
    );
  };
  ctx.on("connected", () => load().catch(() => {}));
  return { el: h("section.panel.wide", {}, h("h2", {}, "Activity"), list), load };
}

export async function settings(_, ctx) {
  ctx.setTitle("Settings");
  const [userRaw, prefs, keysRaw, shelfData] = await Promise.all([
    get("/me"),
    get("/settings"),
    get("/keys"),
    get("/shelf"),
  ]);

  const user = userRaw.user || userRaw;
  const keys = Array.isArray(keysRaw) ? keysRaw : keysRaw.keys || [];
  let computers = shelfData.computers || [];

  const reloadAll = async () => {
    const fresh = await get("/shelf");
    computers = fresh.computers || [];
    compPanel.draw(computers);
    await activity.load();
  };

  const activity = activityPanel(ctx, reloadAll);
  const compPanel = computersPanel(computers, reloadAll);
  await activity.load();

  return h(
    "div.settings-page",
    {},
    title("Settings"),
    h(
      "div.settings-grid",
      {},
      h("div.col", {}, accountPanel(user), keysPanel(keys), aiAccessPanel()),
      h("div.col", {}, prefsPanel(prefs, () => activity.load()), notifyPanel(prefs), compPanel.el),
    ),
    activity.el,
  );
}
