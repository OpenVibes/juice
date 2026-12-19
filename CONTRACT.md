# Juice server API contract (v1, frozen)

Every client (web app, Android app, Mac app, `reporter.py`, MCP) follows this file. Changes may only **add optional
fields**. Times are ISO-8601 UTC strings with `Z` (`2026-12-20T09:30:00Z`); percents are numbers 0–100 (floats ok).

- Base: `http://<server>:8980`. Health: `GET /api/v1/health` → `{"app":"juice","version":"0.1.0","ok":true}` (no auth).
- Landing page `/`, web app `/app/`, API docs `/api/docs`, MCP `/mcp`, reporter script `/reporter.py` (no auth).
- Env prefix `JUICE_` (`JUICE_DATA=/data`, `JUICE_PORT=8980`, `JUICE_HOST=0.0.0.0`, `JUICE_REGISTRATION=closed|open`,
  `JUICE_PUBLIC_URL` optional, `JUICE_TZ` optional).

## 1. Auth

- Email + password (scrypt), **minimum 10 characters** (the one number every client shows).
- `GET /api/v1/auth/state` → `{"has_owner":bool,"registration_open":bool,"signed_in":bool}`.
- `POST /api/v1/auth/register` `{email,password,name?}` → first account becomes `owner`; afterwards 403 unless
  `JUICE_REGISTRATION=open` (then role `member`). Returns `{"token":"jus_…","user":User}` and sets cookie `jus`.
- `POST /api/v1/auth/login` `{email,password}` → same shape. `POST /api/v1/auth/logout`. `POST /api/v1/auth/logout-all`
  (voids every session and key of this user).
- `GET /api/v1/me` → `User` = `{id,email,name,role,created_at}`. `PATCH /api/v1/me` `{name?, password?, current_password?}`.
- Sessions `jus_` (30 days, sliding), API keys `juk_`. Tokens are stored only as hashes.
- Send a token as `Authorization: Bearer <token>` or the `jus` cookie. **Cookie-authenticated writes must carry the
  header `X-Juice: 1`** (else 403). Bearer requests don't need it.
- Keys: `GET /api/v1/keys` → `[{id,name,scope,created_at,last_used_at,prefix}]`;
  `POST /api/v1/keys` `{name, scope:"full"|"read"|"reporter"}` → `{key:{…}, token:"juk_…"}` (token shown once);
  `DELETE /api/v1/keys/{id}`.
- Scopes: `full` = everything the user can do; `read` = every GET + MCP read tools; `reporter` = only
  `POST /api/v1/report`, `GET /api/v1/reporter/wait`, `GET /api/v1/health`.
- Data is per user: a user sees only the computers their own reporter keys created.

## 2. Model

**Computer**: one machine that reports (the PC's `reporter.py`, the Mac's Juice.app).
```json
{"id":3,"name":"Studio Mac","os":"macos|linux|windows","client":"Juice.app 0.2.0","last_seen":"…Z",
 "online":true, "key_name":"mac"}
```
`online` = a report or a `wait` poll in the last 15 minutes.

**Glass**: one provider on one computer. Id is server-made and stable: `"<computer_id>:<provider_id>"`.
```json
{"id":"3:claude","computer_id":3,"provider_id":"claude",
 "kind":"claude|codex|gemini|antigravity|opencode|custom",
 "name":"Claude Code","colors":["#D97757"],"garnish":"citrusWheel",
 "account":"you@example.com","plan":"Max",
 "windows":[Window],
 "cup":"tightest|short|week",
 "percent_left":42.0, "cup_window":"five_hour", "resets_at":"…Z",
 "state":"ok|low|empty|error|missing|stale",
 "error":null, "source":"Anthropic usage API", "from_last_session":false,
 "limit_reached":false, "installed":true,
 "fetched_at":"…Z", "hidden":false, "order":0, "custom_name":null}
```
`colors` = 1 or 2 hex colours (bottom, optional top layer); `garnish` = `citrusWheel|mint|berries|starFruit|lemonWedge|cherry|none`.

**Window**: `{"id":"five_hour","title":"5 hours","used_percent":58.0,"percent_left":42.0,"resets_at":"…Z"|null,
"window_minutes":300|null}`.

Rules the server applies (clients never recompute them, they only draw):
- A window whose `resets_at` is in the past counts as fresh: `percent_left` 100 (`used_percent` 0).
- `cup` picks the window the glass shows: `tightest` = least left (default); `short` = the window with
  `window_minutes ≤ 720`, else tightest; `week` = id `week`/`seven_day` or `window_minutes ≥ 5000`, else tightest.
  `limit_reached` with `tightest` forces `percent_left` 0.
- `state`: `missing` when `installed` is false; `error` when it never had windows and `error` is set; `stale` when
  `fetched_at` is older than 30 minutes or the latest report had an error but older windows are kept (then `error` holds
  the latest error); otherwise `empty` (`percent_left` ≤ 0.5), `low` (`percent_left` < settings `low_percent`, default
  20), `ok`.

**Event** (the feed; phone notifications and the web's activity strip read it):
```json
{"id":91,"at":"…Z","type":"empty|refilled|low|error|recovered|computer_offline|computer_online",
 "glass_id":"3:claude","computer_id":3,"title":"Claude Code on Studio Mac is out of juice",
 "body":"5 hours window · refills at 15:59","percent_left":0.0,"resets_at":"…Z"}
```
- `empty`: glass state turns `empty`. `refilled`: from `empty` back to ≥ `low_percent` (usually a reset).
  `low`: crosses below `low_percent` (once per fall; not again until it rises above it). `error` / `recovered`: a
  glass that had data starts/stops failing for > 30 minutes. `computer_offline` / `online`: 15 minutes of silence / back.
- Titles and bodies are plain, short, written by the server (clients show them as they are). Times in bodies use
  `JUICE_TZ` (default UTC) as `HH:MM`, or "in 2 days" past 24 h.

## 3. Reporting (reporter scope or full)

`POST /api/v1/report`
```json
{"computer":{"name":"Studio Mac","os":"macos","client":"Juice.app 0.2.0"},
 "readings":[{"provider":{"id":"claude","kind":"claude","name":"Claude Code",
                          "colors":["#D97757"],"garnish":"citrusWheel"},
              "reading":{"windows":[{"id":"five_hour","title":"5 hours","used_percent":58.0,
                                     "resets_at":"…Z","window_minutes":300}],
                         "account":"you@example.com","plan":"Max","source":"Anthropic usage API",
                         "fetched_at":"…Z","error":null,"installed":true,"limit_reached":false,
                         "from_last_session":false}}]}
```
→ `{"ok":true,"computer_id":3,"read_now_pending":false}`.
- The computer is matched by (key, `computer.name`); a new name makes a new computer. A key may report one or more
  computers. Providers missing from a report keep their last glass (they're not deleted).
- A reading with `error` and no windows keeps the glass's previous windows (state `stale`).
- At most 4 MB per body and 40 readings; `fetched_at` in the future is clamped to now.
- History: the server stores one point per (glass, window) when `percent_left` changed by ≥ 1, or at least every
  15 minutes; kept for `JUICE_HISTORY_DAYS` (default 30).

`GET /api/v1/reporter/wait?computer=<name>&timeout=25` → long-poll ≤ 25 s → `{"read_now":true|false}`. Returns
`true` at once when a refresh was asked since this computer's last report.

## 4. Reading (read scope or more)

- `GET /api/v1/shelf` → `{"computers":[Computer & {"glasses":[Glass]}],"settings":Settings,"now":"…Z"}`.
  Computers ordered by name; glasses by `order` then name; hidden glasses included with `hidden:true`.
- `GET /api/v1/glasses/{id}` → `Glass & {"computer":Computer}`.
- `GET /api/v1/glasses/{id}/history?hours=24` (1–720) →
  `{"windows":[{"id":"five_hour","title":"5 hours","points":[{"at":"…Z","percent_left":42.0}]}]}`.
- `GET /api/v1/feed?since=<event id>&limit=50` → `{"events":[Event],"cursor":<last id>}`. With no `since`, the newest
  `limit` events (newest last). Phones store `cursor`.
- `GET /api/v1/events/stream` (SSE, session or key): `event: shelf` with data `{"computer_id":3}` after every report;
  `event: feed` with the Event; comment pings every 20 s.

## 5. Changing (full scope)

- `POST /api/v1/refresh` `{"computer_id":3}` (omit for all) → `{"asked":[3]}`: the next `wait` of those computers
  returns `read_now:true`.
- `PATCH /api/v1/glasses/{id}` `{hidden?, order?, cup?, custom_name?}` → Glass. `custom_name` null resets.
- `DELETE /api/v1/computers/{id}` → removes the computer, its glasses and history (activity + undo for 30 days).
- `PATCH /api/v1/computers/{id}` `{name}` (display name only; reports still match on the reported name).
- `GET /api/v1/settings` / `PATCH /api/v1/settings` → `Settings` =
  `{"low_percent":20,"empty_text":"Juice is over","default_cup":"tightest","show_accounts":true,
    "notify":{"empty":true,"refilled":true,"low":false,"error":false,"offline":false}}`.
  `notify` is read by the phone (which events become notifications); the feed always holds every event.
- `GET /api/v1/activity?limit=50` → `[{id,at,who,via:"web|android|mac|mcp|api",action,summary,undoable}]`;
  `POST /api/v1/activity/{id}/undo` (glass prefs, computer rename/delete, settings).

Clients send `X-Juice-Client: web|android|mac|reporter|mcp` so activity can say "via".

## 6. MCP (`/mcp`, streamable HTTP, `Authorization: Bearer juk_…`, read or full key)

- `juice_left()` → every visible glass, one line each: computer, name, account, percent left, cup window, refill time.
- `glass(name_or_id, computer?)` → one glass with every window and its reset time.
- `which_has_juice(kind?)` → glasses of that kind (or all) sorted by percent left, so an agent can pick where to run.
- `history(name_or_id, hours=24)` → the points as compact text.
- `refresh(computer?)` (full key) → asks the computers to read now, waits up to 20 s for their reports, returns
  `juice_left()`.
Errors as plain text starting with `NOT DONE:` (refused) or `FAILED:` (broken).

## 7. Errors

JSON `{"detail":"plain message"}` with 400/401/403/404/409/413/422/429. Login is rate-limited (10 per 5 minutes per
IP+email → 429).
