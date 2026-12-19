# Juice server: product (v0.2.0)

Juice shows how much usage is left on each AI coding CLI (Claude Code, Codex, Gemini CLI, Antigravity, custom
CLIs) as a glass of juice: the level is the percent of the limit **left**, an empty glass wears the sticker
"Juice is over". Until now Juice was only a Mac app reading the Mac's own CLIs. **Juice server** gathers every
computer's glasses in one place, so the web app and the phone show the Mac's and the server's glasses together,
and the phone says when a glass runs dry or refills.

Slogan: **"Every limit, by the glass."** Palette: pink grapefruit `#FF6F91` (brand) on warm near-black `#120E10`,
mint `#7FE0C4` for full/refilled, amber `#FFC24B` for low/stale, soft red `#FF6B6B` for errors, greys from
`#F4EDEF` (text) down to `#6E6266`. Icon: `brand/juice-icon-1024.png` (a tumbler of pink juice with a striped
straw). Fonts: the system UI font for text; numbers large and bold. No gradients-with-glow, no aqua/violet "AI" look.

The reference for every glass is the Mac app: `macos/Sources/Juice/Painting/GlassPainter.swift`,
`GarnishArt.swift`, `GlassGeometry.swift`, and the screenshots in `docs/shots/` (start with `shelf.png`,
`detail-card.png`, `empty-glass.png`, `detail-card-error.png`, `shelf-accounts.png`). Web and Android redraw the
same glass (tapered tumbler, wavy juice top with a lighter meniscus, a few bubbles, the striped straw in the
glass's colour, the garnish on the rim, a soft reflection on the bar, layered juice when there are 2 colours,
frosted glass with a "?" badge for `error`, dashed ghost outline for `missing`, the paper sticker with the
`empty_text` and a few drips for `empty`). Under each glass: dot + name, the big percent, "refills in 2 h 13 m"
(or "can't read" in amber, or "not installed").

## Pieces

| Piece | Where | What |
|---|---|---|
| Server | `juice_server/` (Python package), `server/` (Docker) | FastAPI + SQLite, port **8980**, everything in `CONTRACT.md` |
| Web app | `juice_server/web/app/` | vanilla ES modules, no build step, served at `/app/` |
| Reporter | `juice_server/reporter.py`, served at `/reporter.py` | one stdlib Python file (3.9+) that reads this computer's CLIs and reports |
| Android | `android/` | Kotlin + Jetpack Compose, `com.openvibes.juice` |
| Mac app | `macos/` | the existing SwiftUI app; gains "Send to a Juice server" |

## Server

- Package `juice_server`, CLI `juice` (`serve`, `demo --port N`, `create-key --email … --name … --scope
  full|read|reporter`, `reset-password --email …`), version `0.2.0` (health says `0.2.0`).
- SQLite in `$JUICE_DATA/juice.sqlite` (WAL, schema version + migrations). Activity log with undo; deleted computers
  kept 30 days for undo, then purged by an hourly thread that also trims history (`JUICE_HISTORY_DAYS`, 30).
- A watcher thread every 60 s turns time into events: windows whose reset passed (→ `refilled` without a new report
  when the glass was `empty` and its cup window's reset time has passed), computers going offline/online,
  long errors. Events are also made on every report. Never two identical events in a row for one glass.
- SSE bus for the web app. MCP with `mcp<2`, streamable HTTP, key auth, activity `via:"mcp"`.
- Landing page `/`: small, on-brand (one glass filling, the slogan, "Open the web app", a link to the repo
  `https://github.com/OpenVibes/juice`).
- `juice demo --port 8981`: temp data folder, account `demo@example.com` / `demo-password-1`, two computers
  "Studio Mac" (macos: Claude 58%, Codex 27%, Gemini 0% empty, Antigravity error "agy usage: not signed in",
  a custom "Local LLM" 91% with cherry garnish) and "Home Server" (linux: Claude 74%, Codex 12% low,
  Antigravity layered 63%, OpenCode not installed), made-up accounts like `maya@example.com`, plans, 3 days of
  history with realistic saw-tooth refills, a dozen past events. A demo ticker (off with `JUICE_DEMO_TICK=0`)
  drains a glass a little every 20 s and refills one when it hits 0, so live updates and the feed can be seen.
- Docker: `server/Dockerfile` (python:3.13-slim), `server/docker-compose.yml` (project `juice`, service `api`,
  `network_mode: host`, volume `juice_data` → `/data`, `restart: unless-stopped`, optional `.env`),
  `server/.env.example`, `server/deploy.sh <host>` (rsync to `~/Desktop/juice`, excluding `server/.env`, `android/`,
  `macos/`, `site/`, `.venv*`, `.shots`; build; run the tests in the image with `--network none`; restart only if they
  pass; test log `/tmp/juice-tests.log`; then curl the health URL).

## Reporter (`reporter.py`)

One file, standard library only, Python 3.9+, Linux and macOS. It ports the Mac app's readers
(`macos/Sources/Juice/Readers/*.swift`, read them all) and sends the result with `POST /api/v1/report`.

- `reporter.py setup --server URL --key juk_… [--name NAME]` writes `~/.config/juice/reporter.json` (mode 600):
  server, key, computer name (default: a friendly name the user can change; never send the hostname unless no name
  was given), interval (300 s), providers (`claude`, `codex`, `gemini`, `antigravity` on by default; `custom` list
  of `{id,name,command,means:"left|used",colors,garnish}`), binary overrides.
- `reporter.py run` (loop: read all → report → long-poll `/api/v1/reporter/wait` until the interval is over or
  `read_now`), `once` (read + report, print a one-line summary per provider), `status`, `print` (read and print the
  JSON without sending), `install-service` (systemd user unit `juice-reporter` on Linux, LaunchAgent
  `com.openvibes.juice.reporter` on macOS; keeps the current PATH plus `~/.local/bin`, `~/.gemini/bin`,
  `~/.npm-global/bin`, `~/.bun/bin`, `~/.opencode/bin`).
- Never prints, logs or sends a token, password or key. Sends emails only as the `account` field.
- Readers (each with a timeout; a failing reader sends `error`, never a made-up number):
  - **Claude Code**: credentials from `~/.claude/.credentials.json` (Linux; `claudeAiOauth.accessToken`, `expiresAt`
    ms, `subscriptionType`) or on macOS `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w`.
    `GET https://api.anthropic.com/api/oauth/usage` with `Authorization: Bearer`, `anthropic-beta: oauth-2025-04-20`,
    `User-Agent: Juice/0.2.0`. Keys `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`
    (`utilization` = percent used, `resets_at`). Never refresh the token, never write the credentials. Expired →
    error "Open Claude Code once to refresh its login". Account `~/.claude.json` → `oauthAccount.emailAddress`;
    plan from `subscriptionType`.
  - **Codex**: `codex app-server` over stdio JSON-RPC exactly like `CodexReader` in `Readers.swift` (initialize,
    `account/rateLimits/read`, `account/read`), fallback: the newest `~/.codex/sessions/**/rollout-*.jsonl` line with
    `rate_limits` (`from_last_session: true`).
  - **Antigravity**: `agy usage --json` (look in `~/.gemini/bin/agy` and PATH) → `command.data.groups[].buckets[]`
    like `AntigravityReader`; skip `disabled` buckets; account = the email in the newest
    `~/.gemini/antigravity-cli/log/*.log` line `applyAuthResult: email=…` (read after running `agy usage`).
  - **Gemini CLI**: `~/.gemini/oauth_creds.json` + cloudcode-pa `loadCodeAssist` / `retrieveUserQuota` like
    `GeminiReader`. Detected only when `gemini` or the creds file exists; otherwise `installed:false`.
  - **Custom**: the command's output parsed like `CustomParser` (a number with %, `left`/`used`, or JSON
    `{"windows":[…],"account":…}`).
  - Provider colours/garnish: Claude `#D97757` citrusWheel, Codex `#10A37F` mint, Gemini `#7B5CF0`+`#4F8DF7` berries,
    Antigravity `#3D4FD1`+`#3FA9F5` starFruit, OpenCode `#9AA3AE` cherry, custom default `#F2B84B` lemonWedge.
- On the PC it runs as a user service outside any agent sandbox (it needs the real home folder).

## Web app (`/app/`)

Calm dark UI on `#120E10` with a top bar (Shelf, History, Feed, Settings, account menu); the shelf itself is the
product: big glasses drawn on `<canvas>` (or SVG) as described above, with a gentle slosh when the level changes
and juice pouring up/down on refresh. No sidebar, no glows, no gradients beyond the juice itself.

- **Shelf**: one section per computer (name, OS glyph, "updated 2 min ago", online dot, Refresh button that calls
  `/refresh` and shows the glasses refilling when the reports land); glasses in a row that wraps (2 per row on a phone
  width). "Show accounts" puts the account and plan in a small pill under the name. A strip at the top shows the
  newest 3 feed events. Live through SSE.
- **Glass** (click a glass → a side card on desktop, full screen on a phone): every window with its own small bar,
  percent left, "refills at 15:59 · in 2 h 13 m", the cup choice (Tightest / Short window / Week), hide, rename,
  source line ("from Anthropic usage API · read 2 min ago"), the error text when there is one, and a 24 h / 7 d chart
  of percent left per window (inline SVG, juice-coloured line, refill jumps visible).
- **History**: all glasses' charts, 24 h / 7 d / 30 d.
- **Feed**: events, newest first, with icons per type.
- **Settings**: account (name, password: minimum 10 characters), sign out everywhere, keys (full / read / reporter;
  a reporter key shows the one-line setup
  `curl -fsS <server>/reporter.py -o ~/.local/bin/juice-reporter && python3 ~/.local/bin/juice-reporter setup --server <server> --key <token> && python3 ~/.local/bin/juice-reporter install-service`),
  computers (rename, remove), low threshold, empty sticker text (presets "Juice is over", "Juice khatam"), default
  cup, show accounts, phone notification choices, activity with Undo, "AI access" (MCP:
  `claude mcp add --transport http juice <server>/mcp --header "Authorization: Bearer <key>"`).
- Sign in / first-run owner registration. ⌘K / Ctrl+K jumps to any glass or screen. Works at 390 px wide.

## Android (`com.openvibes.juice`)

Kotlin + Jetpack Compose, minSdk 29, versionCode 1 = 0.2.0 (matching the server). Dark only, same palette.

- First launch: server address (typed, never built in) + email/password sign in (session token kept encrypted with
  the Android Keystore). Sends `X-Juice-Client: android`.
- **Shelf** tab: computers as sections, glasses drawn with Compose Canvas like the web (2 per row, 3 on tablets),
  pull to refresh calls `/refresh` and re-reads after the reports land; tap → glass screen (windows, refill times,
  chart, cup choice, hide/rename). **Feed** tab. **Settings** tab (server, account, notification choices mirrored to
  the server's `notify` settings, low threshold, sticker text, show accounts, sign out).
- Notifications like the owner's other apps, **no push service**: WorkManager every 15 minutes reads
  `/api/v1/feed?since=<cursor>` and notifies for the event types switched on (`empty`, `refilled` on by default);
  an optional "Live" foreground service (specialUse, low-importance ongoing notification "Watching your juice")
  polls every 30 s while switched on. First run only sets the cursor. Channels: "Out of juice", "Refilled", "Other".
  Tapping a notification opens that glass.
- A home-screen widget is not needed in 0.2.0.
- `./build.sh test|debug|release` writes `dist/Juice-0.2.0.apk`; release key `android/keystore/juice-release.jks` +
  `keystore.properties` (never committed). Debug hooks (debug builds only): `--es test_server URL --es test_email …
  --es test_password … --es test_open shelf|feed|settings|glass:<id>|glass:first --es test_feed 1`.

## Mac app

Settings → General gains "Juice server": address, key (a reporter or full key, kept in the Keychain), computer name
(default "This Mac"), on/off. When on, after every read Juice posts its readings to `/api/v1/report` and long-polls
`/reporter/wait` so a refresh from the phone reads the Mac too. Failing sends never disturb the shelf; a small
status line says "sent 1 min ago" or the error.
