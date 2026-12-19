// Juice web app entrypoint: hash router, auth gate, calm top bar, SSE stream, ⌘K palette.

import { get, post, live } from "./api.js";
import { h, button, form, field, input, go, main, toast, link } from "./ui.js";
import { MIN_PASSWORD } from "./parts.js";
import { jump } from "./jump.js";
import { shelf } from "./pages/shelf.js";
import { history } from "./pages/history.js";
import { feed } from "./pages/feed.js";
import { settings } from "./pages/settings.js";

const SECTIONS = {
  shelf: "Shelf",
  history: "History",
  feed: "Feed",
  settings: "Settings",
};

const ROUTES = { shelf, history, feed, settings };
const bar = document.querySelector("#bar");

let user = null;
let version = 0;
let scope = [];
let cleanups = [];

function brand() {
  return h(
    "a.brand",
    { href: "#/shelf", "aria-label": "Juice, Shelf" },
    h("img", { src: "/app/icon.svg", alt: "" }),
    h("span", {}, "Juice"),
  );
}

function header(section) {
  const initial = (user.name || user.email || "?").trim().slice(0, 1).toUpperCase();
  const menu = h(
    "details.account",
    {},
    h("summary", { "aria-label": "Account menu" }, initial),
    h(
      "div.dropdown",
      {},
      h(
        "div.who",
        {},
        h("strong", {}, user.name || (user.email || "").split("@")[0] || "Account"),
        h("small", {}, user.email || ""),
      ),
      link("Settings & keys", "settings", "menu-link"),
      button(
        "Sign out",
        async () => {
          await post("/auth/logout");
          location.hash = "#/shelf";
          location.reload();
        },
        "menu-link",
      ),
    ),
  );

  bar.replaceChildren(
    brand(),
    h(
      "nav",
      { "aria-label": "Sections" },
      Object.entries(SECTIONS).map(([k, label]) => link(label, k, section === k ? "active" : "")),
    ),
    h(
      "div.top-actions",
      {},
      button(
        [h("span", {}, "Jump"), h("kbd", {}, "⌘K")],
        jump,
        "shortcut",
        { title: "Jump anywhere (Ctrl+K / ⌘K)", "aria-label": "Jump anywhere" },
      ),
      menu,
    ),
  );
}

async function signin() {
  let state = { has_owner: true, registration_open: false };
  try {
    state = await get("/auth/state");
  } catch {}
  bar.replaceChildren(brand());
  document.title = "Sign in · Juice";

  const needsOwner = !state.has_owner;

  function draw(register) {
    const email = input("", {
      required: true,
      type: "email",
      autocomplete: "email",
      placeholder: "you@example.com",
    });
    const password = input("", {
      required: true,
      type: "password",
      autocomplete: register ? "new-password" : "current-password",
      minlength: register ? MIN_PASSWORD : 1,
    });
    const name = input("", {
      autocomplete: "name",
      placeholder: "Your name",
    });

    main.replaceChildren(
      h(
        "div.login",
        {},
        h(
          "div.login-brand",
          {},
          h("img.login-icon", { src: "/app/icon.svg", alt: "" }),
          h(
            "div",
            {},
            h("h1", {}, register ? (needsOwner ? "Set up Juice" : "Create account") : "Sign in"),
            h("p.tagline", {}, needsOwner && register ? "The first account owns this server." : "Every limit, by the glass."),
          ),
        ),
        form(
          [
            register ? field("Name", name) : null,
            field("Email", email),
            field("Password", password, register ? `At least ${MIN_PASSWORD} characters.` : null),
          ],
          async () => {
            const j = await post("/auth/" + (register ? "register" : "login"), {
              email: email.value.trim(),
              password: password.value,
              ...(register ? { name: name.value.trim() } : {}),
            });
            user = j.user || j;
            await start();
          },
          register ? "Create account" : "Sign in",
        ),
        state.registration_open && !needsOwner
          ? button(register ? "I already have an account" : "Create an account", () => draw(!register), "quiet small")
          : null,
      ),
    );
    (register ? name : email).focus();
  }

  draw(needsOwner);
}

function parseHash() {
  const [path, query = ""] = location.hash.replace(/^#\/?/, "").split("?");
  const parts = path.split("/").filter(Boolean).map(decodeURIComponent);
  const page = parts[0] || "shelf";
  const arg = parts[1] || null;
  return { page, arg, query: new URLSearchParams(query) };
}

async function render() {
  const token = ++version;
  scope.forEach((off) => off());
  scope = [];
  cleanups.forEach((fn) => {
    try {
      fn();
    } catch {}
  });
  cleanups = [];

  if (!user) return signin();

  const { page, arg, query } = parseHash();
  const routeName = ROUTES[page] ? page : "shelf";
  header(routeName);

  const ctx = {
    user,
    query,
    on(type, fn) {
      if (token === version) scope.push(live.on(type, fn));
    },
    every(ms, fn) {
      const id = setInterval(fn, ms);
      if (token === version) scope.push(() => clearInterval(id));
      else clearInterval(id);
    },
    onCleanup(fn) {
      if (token === version) cleanups.push(fn);
    },
    setTitle(t) {
      document.title = t + " · Juice";
    },
  };

  try {
    const node = await ROUTES[routeName](arg, ctx);
    if (token !== version) return;
    main.replaceChildren(...[node].flat(Infinity).filter((x) => x != null));
  } catch (err) {
    if (token !== version || err.status === 401) return;
    main.replaceChildren(
      h("div.empty-hero", {}, h("h2", {}, "Could not load " + (SECTIONS[routeName] || "page")), h("p.error", {}, err.message), button("Try again", render, "primary small")),
    );
  }
}

async function start() {
  live.start();
  if (!location.hash || location.hash === "#/login") location.hash = "#/shelf";
  render();
}

window.addEventListener("hashchange", () => {
  document.querySelectorAll("dialog").forEach((d) => d.close());
  document.querySelector(".account")?.removeAttribute("open");
  render().then(() => window.scrollTo(0, 0));
});
window.addEventListener("reloadpage", render);
window.addEventListener("signedout", () => {
  if (!user) return;
  user = null;
  live.stop();
  render();
});

document.addEventListener("click", (e) => {
  const m = document.querySelector(".account");
  if (m && !m.contains(e.target)) m.open = false;
});

document.addEventListener("keydown", (e) => {
  if (!user) return;
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
    e.preventDefault();
    if (!document.querySelector("dialog[open]")) jump();
  }
});

// Boot: check auth state first so signed-out loads produce zero 401 console errors.
try {
  const st = await get("/auth/state");
  if (st?.signed_in) {
    const me = await get("/me");
    user = me?.user || me;
  }
} catch (err) {
  if (err.status !== 401) toast(err.message);
}
if (user) await start();
else await render();
