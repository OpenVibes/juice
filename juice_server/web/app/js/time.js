// Time & countdown formatting matching the Mac app's style.

export function countdown(ts, nowMs = Date.now()) {
  if (!ts) return "";
  const s = Math.floor((new Date(ts).getTime() - nowMs) / 1000);
  if (s <= 0) return "now";
  const m = Math.ceil(s / 60);
  if (m < 1) return "<1 m";
  if (m < 60) return `${m} m`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h} h ${String(m % 60).padStart(2, "0")} m`;
  const d = Math.floor(h / 24);
  return `${d} d ${h % 24} h`;
}

export function ago(ts, nowMs = Date.now()) {
  if (!ts) return "";
  const s = Math.floor((nowMs - new Date(ts).getTime()) / 1000);
  if (s < 45) return "just now";
  const m = Math.floor(s / 60);
  if (m < 60) return `${Math.max(1, m)} min ago`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h} h ago`;
  return `${Math.floor(h / 24)} d ago`;
}

function sameLocalDay(a, b) {
  return (
    a.getFullYear() === b.getFullYear() &&
    a.getMonth() === b.getMonth() &&
    a.getDate() === b.getDate()
  );
}

export function clock(ts) {
  if (!ts) return "";
  return new Date(ts).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
}

export function resetClock(ts) {
  if (!ts) return "";
  const d = new Date(ts);
  const now = new Date();
  if (sameLocalDay(d, now)) return clock(d);
  const day = d.toLocaleDateString([], { weekday: "short" });
  return `${day} ${clock(d)}`;
}

export function when(ts) {
  if (!ts) return "";
  const d = new Date(ts);
  const now = new Date();
  if (sameLocalDay(d, now)) return clock(d);
  const y = new Date(now.getTime() - 86400e3);
  if (sameLocalDay(d, y)) return `Yesterday ${clock(d)}`;
  return `${d.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short" })} ${clock(d)}`;
}

export function chartAxisLabel(ts, hours) {
  const d = new Date(ts);
  if (hours <= 24) {
    return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  }
  return d.toLocaleDateString([], { weekday: "short", day: "numeric" });
}
