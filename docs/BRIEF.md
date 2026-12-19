# Juice: design brief (v0.1.0)

**Juice** is a macOS app that shows how much usage is left on each AI coding CLI installed on the Mac
(Claude Code, Codex, Gemini CLI, Antigravity, and any custom CLI), as a glass of juice per provider.
The juice level is the percent of the limit **left**. Empty glass = "Juice is over".

Slogan: **"Every limit, by the glass."**
Brand: pink grapefruit `#FF6F91` on near-black warm `#120E10`, with a mint `#7FE0C4` highlight for "full / refilled".
Icon: a bold, simple tumbler half full of grapefruit-pink juice with a striped straw, on a dark rounded square. Must
read at 16-24 px. No gradients-with-glow, no aqua/violet "AI" look, no logos of other products.

The UI is the product. Spend most of the effort there: it should feel physical, playful and alive, never a
dashboard of progress bars.

---

## 1. Tech

- SwiftUI app as a **Swift package** (no Xcode project), macOS 14+, Swift 6 toolchain (Xcode 27 is installed).
  Folder: `openvibes/juice/` (this folder). Layout suggestion: `Package.swift`, `Sources/Juice/...`, `brand/`,
  `build.sh`, `README.md`, `docs/`.
- Bundle id `com.openvibes.juice`, version 0.1.0. Ad-hoc signed (`codesign --force --deep -s -`), not notarised.
- `build.sh` → `dist/Juice.app` and `dist/Juice-0.1.0.dmg` (DMG with an /Applications link).
  `./build.sh install` also copies it to `/Applications` (quit the running copy first) and opens it.
  Build with `swift build -c release --arch arm64 --arch x86_64` if it works, else arm64 only.
- Icon: `brand/make-icon.swift` (Core Graphics, run with `swift`) writes `brand/juice-icon-1024.png`, then
  `iconutil` makes `AppIcon.icns`. Also make a template menu-bar glyph (a small glass outline) in code.
- Settings stored as JSON in `~/Library/Application Support/Juice/config.json` (Codable, versioned).
- No network calls except the usage endpoints below. No analytics. Nothing ever leaves the Mac otherwise.
- Never log, print or store tokens. Emails are shown only when "Show accounts" is on.

### GUI apps don't get the shell PATH
Find binaries by: user override in settings → common dirs (`~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`,
`~/.npm-global/bin`, `~/.bun/bin`, `~/.opencode/bin`, `~/.volta/bin`, nvm's current bin) → once per launch,
`/bin/zsh -lic 'command -v <name>'` (with a 5 s timeout). Run child processes with a PATH that includes those dirs.
Every subprocess gets a timeout and is killed on timeout.

---

## 2. Providers and how usage is read

Common model:

```swift
struct UsageWindow { id: String; title: String /* "5 hours", "Week", "Week · Opus" */;
                     usedPercent: Double; resetsAt: Date?; windowMinutes: Int? }
struct ProviderReading { windows: [UsageWindow]; account: String?; plan: String?;
                         source: String /* "codex app-server", "Anthropic usage API", "/usage", "command" */;
                         fetchedAt: Date; error: String? ; installed: Bool }
```

`percentLeft` of the cup = `100 - usedPercent` of the window the user picked for that cup:
**Tightest** (default: the window with the least left), **Short window** (5 h) or **Week**.

Each built-in provider also accepts a **custom command override** in settings (see Custom providers), so any of
them can be fixed by the user if a reader breaks.

### Codex (ChatGPT) — verified working on this Mac (codex-cli 0.174.0)
Spawn `codex app-server` (stdio JSON-RPC, one JSON object per line), send:

```
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"juice","version":"0.1.0"}}}
{"jsonrpc":"2.0","method":"initialized"}
{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}
{"jsonrpc":"2.0","id":3,"method":"account/read","params":{"refreshToken":false}}
```

Real replies (ids 2 and 3; ignore notifications without `id`):

```
{"id":2,"result":{"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex","primary":{"usedPercent":73,
 "windowDurationMins":300,"resetsAt":1797698227},"secondary":{"usedPercent":13,"windowDurationMins":10080,
 "resetsAt":1798162061},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"planType":"plus",
 "rateLimitReachedType":null}, "rateLimitsByLimitId":{...}}}
{"id":3,"result":{"account":{"type":"chatgpt","email":"…","planType":"plus"},…}}
```

`resetsAt` is Unix seconds. Name windows from `windowDurationMins` (300 → "5 hours", 10080 → "Week").
If `rateLimitsByLimitId` has more than one limit, add each as extra windows. Close stdin and terminate the process
once both replies arrive (timeout 20 s). Fallback when the app-server fails: the newest
`~/.codex/sessions/**/rollout-*.jsonl` line containing `"rate_limits"` (payload.rate_limits with
primary/secondary `used_percent`, `window_minutes`, `resets_at`), marked as "from last session".

### Claude Code
1. **Primary:** read Claude Code's own OAuth login with the system tool
   `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w` (JSON; `claudeAiOauth.accessToken`,
   `expiresAt` in ms, `subscriptionType`). Using `/usr/bin/security` instead of SecItem APIs means macOS doesn't
   prompt again after every ad-hoc rebuild. Then `GET https://api.anthropic.com/api/oauth/usage` with headers
   `Authorization: Bearer <token>`, `anthropic-beta: oauth-2025-04-20`, `User-Agent: Juice/0.1.0`.
   Expected shape (decode leniently; unknown keys ignored, any of them may be null):
   `{"five_hour":{"utilization":42.0,"resets_at":"2026-…Z"},"seven_day":{…},"seven_day_opus":{…},
   "seven_day_sonnet":{…}, "extra_usage":{…}}` — `utilization` is percent used (0-100). ISO-8601 dates, possibly with
   fractional seconds. Map to windows "5 hours", "Week", "Week · Opus", "Week · Sonnet".
   If the token is expired (`expiresAt` past) or the API returns 401: **do not refresh it yourself and never write to
   the Keychain**; fall back to step 2, and if that fails show "Open Claude Code once to refresh its login".
2. **Fallback:** run `claude` in a pseudo-terminal (`openpty`/`forkpty`, 120×40, `TERM=xterm-256color`, cwd = a
   folder Juice owns: `~/Library/Application Support/Juice/probe`), wait for the prompt, type `/usage` + Enter,
   collect output for up to ~12 s, strip ANSI escapes, parse lines like `Current session … 42% used`,
   `Current week (all models) … 13% used`, `Resets 3:59pm (Asia/Kolkata)`, then send Escape and `/exit`, and kill
   the process group. If a "trust this folder" question appears, answer it (it's Juice's own empty folder).
   Parse defensively: if nothing parses, report an error, don't guess.
3. Account: `~/.claude.json` → `oauthAccount.emailAddress`, `oauthAccount.displayName`; plan from the Keychain JSON
   `subscriptionType` or `oauthAccount.billingType`.

### Gemini CLI (not installed on this Mac: can't be tested here, write it carefully)
Detected by the `gemini` binary or `~/.gemini/oauth_creds.json`. Read `access_token`/`expiry_date` from
`oauth_creds.json`; `POST https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist` (body
`{"metadata":{"ideType":"IDE_UNSPECIFIED","platform":"PLATFORM_UNSPECIFIED","pluginType":"GEMINI"}}`) to get
`cloudaicompanionProject`, then `POST …/v1internal:retrieveUserQuota` with `{"project": "<id>"}`; it returns
`buckets: [{modelId, remainingFraction, resetTime, tokenType}]`. Each bucket → a window ("Pro", "Flash" …),
usedPercent = (1 - remainingFraction) × 100. Expired token → "Open Gemini CLI once to refresh". Account:
`~/.gemini/google_accounts.json` → `active`. If any of this doesn't match reality, the error text must say what
failed, and the cup shows a "can't read" state, never a fake number.

### Antigravity (`agy`) (not installed on this Mac)
Detected by the `agy` binary or `~/.gemini/antigravity-cli/`. There's no known stable usage API: ship it with an
"I can't read Antigravity's limits yet — add a command" state that opens the provider's settings with the custom
command field focused. Account, if a readable non-secret file names it; otherwise none.

### Custom providers (user-added, any CLI)
Fields: name, binary name/path (for "installed" detection), liquid colour(s), **usage command** (run with
`/bin/zsh -lc`, 20 s timeout), **output means**: percent left / percent used, optional **account command**.
Output parsing: a bare number (`37`, `37%`, `0.37` when ≤ 1 and has a dot = fraction), or JSON
`{"left": 37}` / `{"used": 63}` / `{"windows":[{"title":"5 hours","used":63,"resets_at":"ISO or unix"}],
"account":"…","plan":"…"}`. Show the raw first line of stderr on failure. The same command fields work as an
override on built-in providers.

### Not installed
A provider whose CLI isn't found shows as a ghost (outline) glass at the end of the shelf labelled
"not installed", hidden by a setting "Show missing CLIs" (default on). Disabled providers are hidden entirely.

### Refreshing
- Interval in settings: 1, 2, 5 (default), 10, 15, 30, 60 min, or Manual. Also on wake from sleep, on app
  activation if the last reading is older than the interval, and on demand (double-click a glass, ⌘R, menu item).
- Providers fetch concurrently (Swift concurrency); one slow/broken provider never blocks others.
- Keep the last good reading on failure; show it dimmed with "last read 12 min ago" and the error on hover.
- When a reset time passes, assume that window is back to 0% used locally until the next fetch, so the glass
  refills on time even between fetches.

---

## 3. The look

A dark bar counter at night. The window is a **shelf**: a warm near-black backdrop (`#120E10`) with a very
subtle grain, a counter surface at about 70% height (slightly lighter, with a soft, blurred **reflection** of
each glass on it). Glasses stand on the counter in a row, centred, spaced evenly; the window resizes them.

Each **glass** is drawn in code (SwiftUI `Canvas`/`Shape`, `TimelineView(.animation)` for the motion):
- A tapered tumbler: thin translucent walls with a bright rim highlight, a heavier base, faint vertical shine streak.
- **The juice:** fills from the base to the level. The surface is a live wave (two summed sines with
  different speeds) clipped to the glass interior. A slightly lighter top band (foam / meniscus).
- **Bubbles** rise from the bottom at a rate tied to the level; a few pulp flecks drift.
- A **straw** in the brand colour stripe of the provider, leaning against the rim, its bottom end hidden by the juice.
- A **garnish** per provider on the rim, drawn simply: Claude a citrus wheel, Codex a mint leaf, Gemini a berry pair,
  Antigravity a small star fruit slice, custom a lemon wedge (user can change garnish per provider).
- **Colours (defaults, editable):** Claude terracotta orange `#D97757`; Codex/ChatGPT mint green `#10A37F`
  (deliberately not white); Gemini a **layered** juice: deep violet `#7B5CF0` at the bottom blending to blue
  `#4F8DF7` at the top (like a layered drink, no glow); Antigravity sky blue `#3FA9F5` over indigo `#3D4FD1`;
  custom providers pick one or two colours. Any provider can be one or two colours.
- Under each glass, on the counter: the provider name (tight display sans, e.g. SF Pro Rounded Semibold),
  a big percent left in a monospaced-digit style, a small line "refills in 2 h 13 m", and when "Show accounts" is on,
  the account (email or name) and plan as a small pill. Use a small monospace (SF Mono) for captions and status.
- Low (< 20%): the juice darkens slightly and the percent turns amber; the straw starts making a "slurp" wiggle
  every few seconds.
- **Empty** (0% left or the provider reports the limit reached): the glass is dry, with a few drops at the bottom and
  a sticky film line where the juice was; the straw tips over; a slightly tilted **sticker** label on the glass reads the
  empty text — default **"Juice is over"**, user-editable (presets: "Juice is over", "Juice khatam", "Out of juice",
  plus free text). Under it: "refills in 1 h 04 m".
- **Refill** (level goes up, including at a reset): a pour stream drops from above the glass into it while the level
  springs up, with a splash of bubbles and the mint highlight briefly on the rim. **Drain** (level goes down): the level
  eases down over ~0.8 s.
- Error / can't read: the glass is frosted (blurred, low-contrast), a small "?" sticker; hover shows the error.

Respect **Reduce Motion**: no idle waves or bubbles, no tilt physics; level changes still animate briefly.
All interaction animations stay quick (150-600 ms), except the slosh decay (~1.2 s) and pours (~0.9 s).

---

## 4. Interactions (make them feel physical)

Model a little physics per glass: position x, velocity, tilt angle with a damped spring, and the liquid surface
as a damped spring too (surface tilts against acceleration and keeps sloshing briefly after stops).

- **Hover:** the glass lifts ~4 pt, its shadow/reflection grows, the juice surface ripples toward the cursor.
- **Click:** the glass wobbles (tilt spring kick ±6°), the juice sloshes (wave amplitude spike decaying ~1.2 s), a
  burst of bubbles, and the glass becomes **selected**: a detail card slides up under the shelf (see below).
- **Double-click:** refresh that provider now, with a quick "pour" on success.
- **Drag left/right:** the glass slides along the counter following the pointer; it tilts in the direction of
  motion proportional to velocity, and the juice surface tilts the other way (stays roughly level in world space)
  and sloshes. Neighbours slide aside to make room; on release it springs into the nearest slot. The new **order is
  saved**. A hard **fling** sends it sliding with friction; if it hits a neighbour, both wobble (and a soft "clink" if
  sounds are on).
- **Shake** (fast back-and-forth drag): extra bubbles and foam.
- **Scroll / two-finger swipe over a glass:** tips it slightly to peek (then springs back).
- **Right-click menu:** Refresh · Colour… · Swap colour with ▸ (each other provider) · Garnish ▸ · Cup shows ▸
  (Tightest / Short window / Week) · Hide this glass · Provider settings…
- **Swap colours by drag:** dragging a glass's straw onto another glass swaps their liquid colours (with a little
  pour animation between them). Also in the right-click menu and in Settings. "Reset colours" in Settings.
- Keyboard: ←/→ moves the selection, Space sloshes it, ⌘R refreshes all, ⌘, settings.

**Detail card** (for the selected glass): provider name and logo-free glyph (its garnish), account + plan (if shown),
then one row per window: title, a slim horizontal "level" bar in the juice colour, `% left`, `resets in … (Tue 3:59 pm)`;
then "read via codex app-server · 2 min ago" and the error if any. A close (×) and Esc.

### Menu bar
A `MenuBarExtra` (window style). Its label is a tiny drawing of the glasses (one small rounded rect per enabled
provider, filled to its level in its colour; template-safe outline when a glass is empty), max ~5 glasses, so you
can read levels at a glance. Clicking opens a compact version of the shelf (smaller glasses, same interactions)
with "Open Juice", "Refresh", "Settings…", "Quit".
Settings: show the main window at launch (on), show in Dock (on), show in menu bar (on). At least one of Dock/menu bar
must stay on.

### Notifications (optional, default on for "empty" and "refilled")
"Claude: Juice is over — refills at 3:59 pm" (uses the user's empty text) and "Codex is full again". Also optional
"below 20%". Use `UNUserNotificationCenter`; ask for permission the first time one would be shown.

### Sounds (default off)
Soft clink on collisions, a short pour on refill, using system sounds (`NSSound(named: "Glass")`, etc.).

---

## 5. Settings window (SwiftUI `Settings` scene, ⌘,)

Tabs:
- **General:** refresh every (picker); empty label (preset picker + free text, live preview of the sticker);
  show accounts (default **off**); show missing CLIs; show main window at launch; Dock / menu bar; launch at login
  (`SMAppService.mainApp`); sounds; notifications (empty / refilled / below 20%).
- **Providers:** a list with drag-to-reorder (same order as the shelf). Each row: enabled toggle, a tiny live glass
  preview, name, status ("installed · /opt/homebrew/bin/codex" or "not found"). Selecting a row shows: colour 1
  and optional colour 2 (`ColorPicker`), "Swap colour with…", garnish picker, cup shows (Tightest / Short / Week),
  binary path override, custom usage command override + output means + account command, "Test now" button showing
  the parsed result.
- **Add provider** (`+` under the list): the custom provider form; "Test now" before saving. Custom providers can be
  deleted (`−`).
- **About:** icon, "Juice 0.1.0", the slogan, a one-line privacy note ("Juice reads your CLIs' own logins on this Mac
  and only talks to their providers' usage endpoints").

---

## 6. Test hooks (needed for development without screen recording permission)

- `JUICE_DEMO=1`: made-up providers and readings (e.g. Claude 58% left, Codex 27%, Gemini 0% = empty, Antigravity
  "can't read", one custom "Local LLM" 91%, one not installed), fake account names like `sam@example.com`.
  No subprocesses or network in demo mode.
- `JUICE_SNAPSHOT=/path/shot.png`: render the main window (or `JUICE_SNAPSHOT_VIEW=menubar|settings-general|
  settings-providers|detail:<provider>`) to a PNG after ~1.5 s (animations at a representative frame) and quit.
  `JUICE_SNAPSHOT_SIZE=1100x640` optional. Render with `ImageRenderer` or by caching the window's view to a bitmap.
- `Juice.app/Contents/MacOS/Juice --probe`: fetch every provider once (real readers) and print JSON to stdout
  (windows, plan, source, error, installed; account redacted as `<account>` unless `--show-accounts`), then exit.
  No UI. Never print tokens.

## 7. Done means
- `./build.sh` makes the app and the DMG with no warnings that matter; the app launches.
- `--probe` shows real Codex numbers on this Mac; Claude via either path (if the Keychain/API path can't be checked
  by the builder, say so plainly).
- Snapshots of: the shelf (demo), the empty glass with the sticker, the detail card, the menu bar popover, both
  settings tabs, reviewed by eye for layout problems.
- README.md: what it is, install (DMG), how each provider is read, custom provider command format, privacy note,
  test hooks. Written plainly; never compare Juice with another product.
