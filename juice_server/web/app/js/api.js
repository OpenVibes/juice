// REST client and SSE live stream matching CONTRACT.md.
// Sends X-Juice: 1 (CSRF guard for cookie writes) and X-Juice-Client: web (activity via label).

export class ApiError extends Error {
  constructor(status, detail) {
    super(detail);
    this.status = status;
  }
}

export async function api(path, { method = "GET", body } = {}) {
  const headers = {
    "X-Juice": "1",
    "X-Juice-Client": "web",
  };
  let payload;
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
    payload = JSON.stringify(body);
  }
  const r = await fetch("/api/v1" + path, {
    method,
    headers,
    body: payload,
    credentials: "same-origin",
  });
  if (r.status === 401 && !path.startsWith("/auth/") && path !== "/me") {
    window.dispatchEvent(new Event("signedout"));
    throw new ApiError(401, "Sign in first.");
  }
  if (!r.ok) {
    let detail = r.statusText || "Something went wrong.";
    try {
      const j = await r.json();
      if (typeof j.detail === "string") detail = j.detail;
      else if (Array.isArray(j.detail) && j.detail[0]?.msg) detail = j.detail[0].msg;
    } catch {}
    throw new ApiError(r.status, detail);
  }
  if (r.status === 204) return null;
  const ct = r.headers.get("content-type") || "";
  return ct.includes("json") ? r.json() : r.text();
}

export const get = (p) => api(p);
export const post = (p, body = {}) => api(p, { method: "POST", body });
export const patch = (p, body) => api(p, { method: "PATCH", body });
export const del = (p) => api(p, { method: "DELETE" });

// One EventSource for the whole app: /api/v1/events/stream emits named events `shelf` and `feed`.
const handlers = new Map();
let es = null;
let alive = false;

function fire(type, data) {
  for (const k of [type, "*"]) {
    for (const fn of handlers.get(k) || []) {
      try {
        fn(data, type);
      } catch (err) {
        console.error(err);
      }
    }
  }
}

export const live = {
  on(type, fn) {
    if (!handlers.has(type)) handlers.set(type, new Set());
    handlers.get(type).add(fn);
    return () => handlers.get(type)?.delete(fn);
  },
  get connected() {
    return alive;
  },
  start() {
    if (es) return;
    es = new EventSource("/api/v1/events/stream", { withCredentials: true });
    es.onopen = () => {
      if (!alive) {
        alive = true;
        fire("connected", {});
      }
    };
    es.onerror = () => {
      if (alive) {
        alive = false;
        fire("disconnected", {});
      }
    };
    es.addEventListener("shelf", (m) => {
      try {
        fire("shelf", JSON.parse(m.data));
      } catch {
        fire("shelf", {});
      }
    });
    es.addEventListener("feed", (m) => {
      try {
        fire("feed", JSON.parse(m.data));
      } catch {
        fire("feed", {});
      }
    });
    es.onmessage = (m) => {
      try {
        const d = JSON.parse(m.data);
        fire(d.type || "message", d);
      } catch {}
    };
  },
  stop() {
    es?.close();
    es = null;
    alive = false;
  },
};
