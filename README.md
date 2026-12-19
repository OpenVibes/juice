<p align="center">
  <img src="brand/juice-icon-1024.png" width="96" height="96" alt="Juice app icon: a tumbler of pink grapefruit juice with a striped straw">
</p>

<h1 align="center">Juice</h1>

<p align="center"><strong>Every limit, by the glass.</strong></p>

<p align="center">
  Shows how much usage is left on every AI coding CLI you use — across every computer you code on.<br>
  macOS · Linux · Web · Android · MCP. Self-hosted, no cloud account, no telemetry.
</p>

<p align="center">
  <a href="https://openvibes.github.io/juice/"><strong>Website</strong></a> ·
  <a href="https://github.com/OpenVibes/juice/releases/latest">Download</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#how-each-cli-is-read">How readers work</a> ·
  <a href="#mcp-for-agents">MCP</a> ·
  <a href="#security-and-privacy">Privacy</a>
</p>

<p align="center">
  <img src="docs/shots/web/clean-desktop-shelf.png" alt="Juice web shelf showing Home Server and Studio Mac glasses side by side, including layered Antigravity, Claude Code, low amber Codex, empty Gemini CLI with the Juice is over sticker, frosted Antigravity with a question mark, Local LLM, and ghost OpenCode" width="100%">
</p>

Every AI coding CLI keeps its own usage limits (5-hour windows, weekly limits, per-model quotas), usually hidden behind a different command or API. Juice puts one tapered glass of juice on a dark shelf for each CLI — the level is the percent **left**, an empty glass wears a **"Juice is over"** sticker, and a reading that fails frosts over with a `?` instead of guessing. Run the Mac app on its own, or self-host the Juice server to gather every computer's glasses in one web app, phone app, and MCP endpoint.

## What you get

**Glasses & shelf**
- **A glass per CLI.** Built-in readers for Claude Code, Codex, Gemini CLI, and Antigravity, plus custom commands for local LLMs or any CLI. Uninstalled CLIs appear as a dashed ghost glass.
- **Readable states at a glance.** Wavy meniscus, rising bubbles, striped straw, and garnish per provider (citrus wheel, mint, berries, star fruit, cherries, lemon wedge); layered colours for two-tone providers; amber below your low threshold (default 20%); frosted glass with `?` for read errors; paper sticker for empty glasses (`Juice is over`, `Juice khatam`, or custom text).
- **Cup selector.** Pick whether each glass displays its *Tightest* window (default), *Short window* (≤ 12 h), or *Week*.
- **Playful Mac physics.** Hover to ripple, click to open the detail card, double-click to refresh, drag to reorder, fling to clink neighbors, shake for foam, scroll to tip, or drag a straw onto another glass to swap colours. Respects Reduce Motion.

**Server & multi-computer**
- **One shelf, every computer.** `juice_server` (FastAPI + SQLite, port `8980`) collects reports from any number of Macs and Linux boxes, serves the vanilla ES-module web app at `/app/`, streams live updates over SSE, and triggers on-demand reads through `/api/v1/reporter/wait`.
- **Single-file reporter.** `juice_server/reporter.py` uses Python 3.9+ stdlib only. Installs as a systemd user unit on Linux or a LaunchAgent on macOS.
- **History & feed.** SQLite keeps 30 days of percent-left history (recorded when a window moves by ≥ 1% or every 15 minutes) for 24 h / 7 d / 30 d saw-tooth charts, plus a filterable event feed (`empty`, `refilled`, `low`, `error`, `recovered`, `computer_offline`, `computer_online`).
- **Scoped access & Undo.** scrypt passwords (minimum 10 characters), hashed `jus_` sessions and `juk_` API keys (`reporter`, `read`, `full`), CSRF header checks on cookie writes, login rate limiting (10 per 5 min), and an activity log with Undo for glass preferences, computer renames/deletes (30-day soft delete), and settings.

**Agents & phone**
- **MCP server at `/mcp`.** Streamable HTTP with Bearer `juk_` keys (`read` or `full`) so coding agents can check which CLI still has juice before starting a task.
- **Android notifications without a push service.** WorkManager checks `/api/v1/feed` every 15 minutes (or optional Live foreground polling every 30 s) and notifies for the event types you enable.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/shots/shelf.png" alt="Juice Mac app shelf"><br><sub>Mac app shelf with six SwiftUI Canvas glasses</sub></td>
    <td width="50%"><img src="docs/shots/detail-card.png" alt="Juice Mac app detail card"><br><sub>Mac detail card with per-window bars and reset times</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/shots/web/clean-desktop-history.png" alt="Juice web app history charts"><br><sub>Web History view with saw-tooth refill charts</sub></td>
    <td width="50%"><img src="docs/shots/web/clean-desktop-feed.png" alt="Juice web app event feed"><br><sub>Web Feed of empty, low, refilled, error, and offline events</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/shots/phone/shelf.png" width="280" alt="Juice Android app shelf"><br><sub>Android shelf, two glasses per row</sub></td>
    <td width="50%" align="center"><img src="docs/shots/phone/glass.png" width="280" alt="Juice Android glass screen"><br><sub>Android glass: windows, refill times, history</sub></td>
  </tr>
</table>

<sub>Screenshots show the built-in demo servers with made-up data and placeholder accounts.</sub>

## Quick start

You need Docker with Compose v2 (or Python 3.11+ to run directly).

1. Clone the repo and enter `server/`:

```sh
git clone https://github.com/OpenVibes/juice.git
```

```sh
cd juice/server
```

2. Copy the optional environment file and start the container:

```sh
cp .env.example .env
```

```sh
docker compose up -d --build
```

3. Verify the server is healthy (replace `100.64.0.1` with your server's Tailscale or WireGuard address):

```sh
curl -fsS http://100.64.0.1:8980/api/v1/health
```

4. Open `http://100.64.0.1:8980/app/` and register the first account (password minimum: 10 characters). The first account becomes the owner and registration closes automatically.

5. In **Settings → Keys**, create a `reporter` key, then run the setup one-liner on any Linux or macOS machine you want to track:

```sh
curl -fsS http://100.64.0.1:8980/reporter.py -o ~/.local/bin/juice-reporter && python3 ~/.local/bin/juice-reporter setup --server http://100.64.0.1:8980 --key juk_YOUR_REPORTER_KEY && python3 ~/.local/bin/juice-reporter install-service
```

Config is saved to `~/.config/juice/reporter.json` (mode `600`). Check it any time with `python3 ~/.local/bin/juice-reporter status` or inspect the JSON without sending via `python3 ~/.local/bin/juice-reporter print`.

### Try the throwaway demo

```sh
uv venv .venv-site && uv pip install --python .venv-site/bin/python -e .
```

```sh
.venv-site/bin/juice demo --port 8981
```

Open `http://127.0.0.1:8981/app/` and sign in with `demo@example.com` / `demo-password-1`. Set `JUICE_DEMO_TICK=0` to keep levels fixed.

## Apps per platform

| Platform | Asset / Path | Notes |
|---|---|---|
| Server | `server/` (Docker Compose) | FastAPI + SQLite on port `8980`; serves `/`, `/app/`, `/api/v1/`, `/api/docs`, `/mcp`, `/reporter.py`. |
| Reporter | `juice_server/reporter.py` | Single stdlib Python 3.9+ file for Linux and macOS (systemd user unit or LaunchAgent). |
| Web app | `/app/` | Vanilla ES modules, no build step, responsive down to 390 px, `⌘K` / `Ctrl+K` quick jump. |
| Mac app | `Juice-mac.dmg` (`macos/`) | Native SwiftUI (macOS 14+), shelf + menu bar + Keychain server key. **Ad-hoc signed:** first launch requires right-click → **Open** → **Open**. |
| Android | `Juice-android.apk` | Kotlin + Jetpack Compose (`com.openvibes.juice`); server address typed on first launch, WorkManager notifications without push services. |

To send readings from the Mac app to your server: **Settings → General → Juice server**, toggle on, enter `http://100.64.0.1:8980` and a `reporter` (or `full`) key. The key is stored in the login Keychain.

## Settings

| Variable | Default | What it does |
|---|---|---|
| `JUICE_DATA` | `/data` | Folder holding `juice.sqlite` (WAL mode). |
| `JUICE_HOST` | `0.0.0.0` | Listen address. Keep port `8980` firewalled to a private network. |
| `JUICE_PORT` | `8980` | HTTP listen port. |
| `JUICE_TZ` | `UTC` | Time zone used when formatting reset times inside feed event bodies. |
| `JUICE_REGISTRATION` | `closed` | `closed` closes sign-up after the first owner account; `open` allows member sign-ups. |
| `JUICE_PUBLIC_URL` | *(empty)* | Optional base URL advertised for your server. |
| `JUICE_HISTORY_DAYS` | `30` | Days of percent-left history retained by the hourly cleanup task. |

CLI commands (`juice --help`): `serve`, `demo`, `create-key --email … --name … --scope full|read|reporter`, `reset-password --email …`.

## How it works

```mermaid
flowchart LR
  M["Mac app (macos/)"] -- "POST /api/v1/report" --> S["Juice server (FastAPI + SQLite :8980)"]
  R["reporter.py (Linux / macOS)"] -- "POST /api/v1/report" --> S
  S -- "GET /reporter/wait (read_now)" --> M
  S -- "GET /reporter/wait (read_now)" --> R
  S -- "SSE + REST /api/v1" --> W["Web app (/app/)"]
  S -- "Feed polling (WorkManager)" --> A["Android app"]
  S -- "Streamable HTTP (/mcp)" --> C["Coding agents (MCP)"]
```

1. Each computer reads its own locally installed CLIs on an interval (default 5 minutes) and long-polls `/api/v1/reporter/wait` so a refresh from the browser or phone triggers a new read immediately.
2. The server normalizes windows (expired reset times show as 100% left), selects the active cup window, computes glass state, stores history, and emits feed events through a 60-second watcher thread.
3. Clients never recompute rules — they only draw what the API returns. See [CONTRACT.md](CONTRACT.md) for the frozen v1 API contract.

## How each CLI is read

| Provider | How it reads | Fallback |
|---|---|---|
| **Claude Code** | Reads the local login (`~/.claude/.credentials.json` on Linux, Keychain on macOS) and calls `https://api.anthropic.com/api/oauth/usage` with `anthropic-beta: oauth-2025-04-20`. Never refreshes or writes tokens. | Mac app falls back to `claude` `/usage` in a hidden terminal, then cached snapshot in `~/.claude.json` marked old. |
| **Codex** | Runs `codex app-server` over stdio JSON-RPC (`account/rateLimits/read`, `account/read`). | Newest `~/.codex/sessions/**/rollout-*.jsonl` record with `rate_limits` (`from_last_session: true`). |
| **Gemini CLI** | Reads `~/.gemini/oauth_creds.json` and calls Google's Code Assist quota endpoint. Each model's quota is one window. | Reports `not installed` when neither `gemini` nor creds exist. |
| **Antigravity** | Runs `agy usage --json` (searches `~/.gemini/bin` and `PATH`) and skips `disabled` buckets. | Reads account email from the newest `~/.gemini/antigravity-cli/log/*.log`. |
| **Custom** | Runs your shell command and parses a bare number (`37`, `37%`, `0.37`) or JSON (`{"left": 37}`, `{"used": 63}`, or `{"windows": [...]}`). | Reports error text if parsing or execution fails. |

## MCP for agents

Create a `read` key (or `full` to allow `refresh()`) in **Settings → Keys**, then add Juice to Claude Code:

```sh
claude mcp add --transport http juice http://100.64.0.1:8980/mcp --header "Authorization: Bearer juk_YOUR_KEY"
```

| Tool | Scope | What it returns |
|---|---|---|
| `juice_left()` | `read` | Every visible glass, one line each: computer, name, account, percent left, cup window, refill time. |
| `glass(name_or_id, computer?)` | `read` | One glass with every window and its reset time. |
| `which_has_juice(kind?)` | `read` | Matching glasses sorted by percent left descending. |
| `history(name_or_id, hours=24)` | `read` | Compact percent-left history points (1–720 h). |
| `refresh(computer?)` | `full` | Asks computers to read now, waits up to 20 s, then returns `juice_left()`. |

## Security and privacy

- **Tokens never leave your computer.** Juice never stores, refreshes, logs, prints, or uploads CLI OAuth tokens. The server receives only percentages, reset times, account emails, plan names, source names, and error messages.
- **Plain HTTP — keep it on Tailscale or WireGuard.** Juice does not terminate TLS itself. Do not expose port `8980` to the public internet or untrusted LANs.
- **Undocumented endpoints can break.** The Claude Code and Gemini CLI readers rely on undocumented usage endpoints, and Codex / Antigravity readers parse CLI output. When a read fails, Juice shows `can't read` and keeps any prior good snapshot as stale rather than inventing numbers.
- **Auth inside the app.** Passwords are hashed with scrypt (minimum 10 characters). Session (`jus_`) and API (`juk_`) tokens are stored only as hashes. Cookie-authenticated writes require `X-Juice: 1`. Login is rate-limited to 10 attempts per 5 minutes per IP and email.
- **No analytics, no trackers, no third-party scripts.**

## Development

The web app uses vanilla ES modules with no build step. Install editable with tests and run pytest:

```sh
uv venv .venv-site && uv pip install --python .venv-site/bin/python -e '.[test]'
```

```sh
.venv-site/bin/pytest -q
```

Check the Mac app build on macOS 14+:

```sh
cd macos && ./build.sh
```

Build and test the Android app (JDK 21, Android SDK, Gradle 8.11; `build.sh` says where it looks for them):

```sh
cd android && ./build.sh test
```

### Project layout

```text
CONTRACT.md              Frozen v1 API, reporter, and MCP contract
juice_server/            FastAPI server, SQLite DB, auth, SSE bus, MCP, reporter.py
  web/app/               Vanilla ES-module web app (canvas glass painter in js/glass/)
  web/landing/           Small server root landing page at /
macos/                   Native SwiftUI Mac app and DMG build script
android/                 Kotlin + Jetpack Compose Android app (./build.sh test|debug|release)
server/                  Dockerfile, docker-compose.yml, .env.example, deploy.sh
site/                    Static product landing site deployed to GitHub Pages
tests/                   pytest suite covering auth scopes, events, MCP, and reporter
docs/                    Product notes and demo screenshots
```

## License

MIT License — Copyright (c) 2026 OpenVibes. See [LICENSE](LICENSE).

Juice is not affiliated with Anthropic, OpenAI, or Google. Claude, Codex, and Gemini are trademarks of their respective owners.
