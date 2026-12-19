// DOM helpers. All server text goes in as text nodes, never as HTML.

export function h(tag, attrs = {}, ...children) {
  const [name, ...classes] = tag.split(".");
  const el = document.createElement(name || "div");
  if (classes.length) el.className = classes.join(" ");
  for (const [key, value] of Object.entries(attrs || {})) {
    if (value === undefined || value === null || value === false) continue;
    if (key.startsWith("on") && typeof value === "function") {
      el.addEventListener(key.slice(2), value);
    } else if (key === "class") {
      el.className = (el.className + " " + value).trim();
    } else if (key === "value") {
      el.value = value;
    } else if (key === "checked") {
      el.checked = !!value;
    } else if (key === "disabled") {
      el.disabled = !!value;
    } else {
      el.setAttribute(key, value === true ? "" : String(value));
    }
  }
  el.append(...children.flat(Infinity).filter((x) => x !== undefined && x !== false && x !== null));
  return el;
}

export const main = document.querySelector("#main");
export const go = (path) => {
  location.hash = "#/" + path;
};
export const refresh = () => window.dispatchEvent(new Event("reloadpage"));
export const link = (label, path, cls = "") => h("a", { href: "#/" + path, class: cls }, label);

export function toast(msg, action) {
  const t = document.querySelector("#toast");
  const parts = [h("span", {}, msg)];
  if (action) {
    parts.push(
      h(
        "button.text-btn",
        {
          type: "button",
          onclick: async () => {
            t.classList.remove("show");
            try {
              await action.run();
            } catch (err) {
              toast(err.message);
            }
          },
        },
        action.label,
      ),
    );
  }
  t.replaceChildren(...parts);
  t.classList.add("show");
  clearTimeout(t.timer);
  t.timer = setTimeout(() => t.classList.remove("show"), action ? 7000 : 3800);
}

export function button(label, fn, cls = "", attrs = {}) {
  return h(
    "button",
    {
      type: "button",
      class: cls,
      ...attrs,
      onclick: async (e) => {
        e.stopPropagation();
        const b = e.currentTarget;
        b.disabled = true;
        try {
          await fn(e);
        } catch (err) {
          toast(err.message || "Something went wrong.");
        } finally {
          b.disabled = false;
        }
      },
    },
    label,
  );
}

export const title = (name, ...actions) =>
  h("div.page-head", {}, h("h1", {}, name), h("div.actions", {}, actions));

export const input = (value = "", attrs = {}) => h("input", { value, ...attrs });
export const field = (name, control, hint) =>
  h("label.field", {}, h("span.label", {}, name), control, hint ? h("small.hint", {}, hint) : null);

export function select(values, current, attrs = {}) {
  const el = h("select", attrs);
  for (const item of values) {
    const [v, label] = Array.isArray(item) ? item : [item, item];
    el.append(h("option", { value: v }, label));
  }
  if (current !== undefined && current !== null) el.value = current;
  return el;
}

export function dialog(heading, ...body) {
  const d = h(
    "dialog",
    {},
    h(
      "div.dialog-head",
      {},
      h("h2", {}, heading),
      button("×", () => d.close(), "icon quiet", { "aria-label": "Close" }),
    ),
    ...body,
  );
  document.body.append(d);
  d.addEventListener("close", () => d.remove());
  d.showModal();
  return d;
}

export function confirmDialog(heading, text, label, fn) {
  const d = dialog(
    heading,
    text ? h("p.muted", {}, text) : null,
    h(
      "div.actions.end",
      {},
      button("Cancel", () => d.close(), "quiet"),
      button(
        label,
        async () => {
          await fn();
          d.close();
        },
        "danger",
      ),
    ),
  );
  return d;
}

export function form(fields, onSave, label = "Save", extra = []) {
  const submit = h("button.primary", { type: "submit" }, label);
  const err = h("p.error", { role: "alert" });
  return h(
    "form.form",
    {
      onsubmit: async (e) => {
        e.preventDefault();
        submit.disabled = true;
        err.textContent = "";
        try {
          await onSave(e.currentTarget);
        } catch (ex) {
          err.textContent = ex.message || "Something went wrong.";
        } finally {
          submit.disabled = false;
        }
      },
    },
    fields,
    err,
    h("div.actions", {}, submit, extra),
  );
}

export function copyText(s) {
  if (navigator.clipboard && window.isSecureContext) {
    return navigator.clipboard.writeText(s).then(() => toast("Copied"));
  }
  const box = h("textarea.offscreen", {}, s);
  (document.querySelector("dialog[open]") || document.body).append(box);
  box.select();
  const ok = document.execCommand("copy");
  box.remove();
  toast(ok ? "Copied" : "Select the text to copy it.");
}

export const snippet = (text) =>
  h("div.snippet", {}, h("pre", {}, text), button("Copy", () => copyText(text), "quiet small"));

const drafts = new Map();
export function kept(key, el) {
  el.dataset.keep = key;
  if (drafts.has(key)) el.value = drafts.get(key);
  el.addEventListener("input", () => drafts.set(key, el.value));
  return el;
}
export const forget = (key) => drafts.delete(key);

export const empty = (msg) => h("p.empty", {}, msg);
