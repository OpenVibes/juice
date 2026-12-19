# Juice

**Every limit, by the glass.**

Juice is a Mac app that puts one glass of juice on a shelf for every coding CLI you use. The level of the juice is how much of that CLI's usage limit you have **left**. When a glass runs dry, a sticker on it says so (by default, "Juice is over"; you can change the words).

It is a native SwiftUI app: the glasses are drawn in code, the juice sloshes, and you can click, shake, drag, fling and re-order them.

## Install

1. Open `Juice-0.1.0.dmg` and drag **Juice** onto the **Applications** link.
2. The app is signed ad hoc, not notarised, so the first time you open it: right-click Juice → **Open** → **Open**.
3. Juice lives in the Dock and in the menu bar. Both can be turned off (one of the two stays on).

Needs macOS 14 or later.

To build it yourself: `./build.sh` writes `dist/Juice.app` and `dist/Juice-0.1.0.dmg`; `./build.sh install` also copies the app into `/Applications`.

## What you get

- **A glass per CLI.** Claude Code, Codex, Gemini CLI, Antigravity, plus any command-line tool you add yourself. Disabled providers are hidden. CLIs that are not installed show as a dashed ghost glass at the end of the shelf (switch that off in Settings).
- **Its own colour and garnish.** Defaults: Claude terracotta with a citrus wheel, Codex green with mint, Gemini violet-to-blue with berries, Antigravity indigo with star fruit, custom providers any colour with a lemon wedge. Pick colours, use two colours for layered juice, change the garnish, or swap colours between two glasses.
- **A live shelf.** Waves, bubbles, a straw that slurps when the glass is nearly empty, a drained glass with drops on the wall, a frosted glass with a "?" when a reading fails, and a pour animation when a glass refills.
- **A detail card.** Click a glass: the card under the shelf lists every usage window with a level bar, the percent left and when it resets.
- **A menu bar glass row.** Tiny glasses filled to their level, and a popover with the same shelf.
- **Notifications** when a glass runs empty, when it is full again, and (optionally) when it drops under 20%. Sounds are off by default.

### Playing with the glasses

| Do this | What happens |
|---|---|
| Hover | The glass lifts a little and the juice ripples |
| Click | It wobbles, sloshes and fizzes, and its detail card opens |
| Double-click | Reads that provider again, with a quick pour |
| Drag | The glass slides and tilts, the juice counter-tilts and sloshes, the others make room; drop it to re-order (the order is saved) |
| Fling | It slides on, bumps into its neighbours and clinks |
| Shake | Foam and bubbles |
| Scroll over a glass | It tips to peek |
| Drag the straw onto another glass | The two glasses swap juice colours |
| Right-click | Refresh · Colour… · Swap colour with ▸ · Garnish ▸ · Cup shows ▸ · Hide this glass · Provider settings… |
| ← / → | Move the selection · **Space** sloshes · **Esc** closes the card · **⌘R** reads everything again · **⌘,** Settings |

Reduce Motion (System Settings → Accessibility → Display) turns the physics down to simple, quick eases.

## How each provider is read

Juice only reads what your CLIs already know. It never asks you to paste a key, and it never writes to a CLI's files or refreshes a token.

| Provider | How |
|---|---|
| **Codex** | Runs `codex app-server` and asks it for the account's rate limits (the 5-hour and weekly windows). If that fails it falls back to the last rate-limit record in `~/.codex/sessions`, shown as stale. |
| **Claude Code** | 1) Uses the login Claude Code keeps in your Keychain to call Anthropic's usage endpoint (macOS asks once whether Juice may read that item). 2) If that is not possible, starts `claude` in a hidden terminal, opens `/usage` and reads the screen. 3) As a last resort it shows the usage snapshot Claude Code caches in `~/.claude.json`, clearly marked as old. |
| **Gemini CLI** | Uses the login in `~/.gemini/oauth_creds.json` to ask Google's Code Assist quota endpoint. Each model's quota is one window. |
| **Antigravity** | Runs `agy usage --json` (Antigravity installs `agy` in `~/.gemini/bin`, which Juice searches). Each model group (Gemini models; Claude & GPT models) gives a weekly and a 5-hour window; a 5-hour window marked `disabled` is left out. |
| **Custom** | Runs your usage command (see below). |

Any built-in provider can also be given a **usage command**; if one is set it takes over from the built-in reader.

When a reading fails, the glass keeps the last good level, dimmed, with "last read 12 min ago". When a window's reset time has passed, Juice assumes 0% used until the next real reading.

Juice finds the CLI programs even though a Dock app has no shell `PATH`: your override first, then the usual folders (Homebrew, `~/.local/bin`, npm, nvm, Bun…), then once per launch a login shell's `command -v`. Every subprocess has a time limit and is killed when it runs out.

### The cup shows

Each provider has more than one window (for example 5 hours and the week). **Cup shows** chooses which one fills the glass: *Tightest* (the lowest percent left, the default), *Short window*, or *Week*.

## Custom providers

**Settings → Providers → +**, then give it a name, a colour and a **usage command**. The command runs through `/bin/zsh -lc` with a 20 second limit. What it prints can be:

- a bare number: `37`, `37%` or `0.37`
- JSON with one number: `{"left": 37}` or `{"used": 63}`
- JSON with several windows:

```json
{
  "account": "work",
  "plan": "Team",
  "windows": [
    { "title": "5 hours", "used": 63, "resets_at": "2026-12-19T16:10:00Z" },
    { "title": "Week",    "left": 41, "resets_in": 86400 }
  ]
}
```

`resets_at` is an ISO date or a Unix time; `resets_in` is seconds from now. **Output means** tells Juice whether a bare number is the percent *left* or the percent *used*. An optional **account command** prints a name or e-mail to show under the glass when **Show accounts** is on. **Test now** runs it and shows what Juice understood.

## Settings

- **General**: refresh every 1, 2, 5 (default), 10, 15, 30 or 60 minutes, or manual only; the empty-glass sticker text (presets "Juice is over", "Juice khatam", "Out of juice", or anything you type, with a live preview); show accounts (off by default); show missing CLIs; show the main window at launch; Dock and menu bar; open at login; sounds; notifications.
- **Providers**: switch each on or off, drag to re-order, and edit colours, garnish, cup, program path, usage command and account command.
- Juice also reads again when the Mac wakes, when you come back to the app after the data went stale, and on demand (double-click a glass, ⌘R, the refresh button).

Settings are one JSON file: `~/Library/Application Support/Juice/config.json`.

## Privacy

- Juice talks to the network only for the usage endpoints of the CLIs you use (Anthropic and Google when you use Claude Code or Gemini CLI; Codex talks to its own service through `codex` itself). There is no analytics and no update ping.
- Tokens are read at the moment of a request, are never logged, printed or stored by Juice, and are never refreshed or written back.
- E-mail addresses are only shown on screen when **Show accounts** is on, and are never saved in Juice's config.

## Test hooks

For layout checks without a screen-recording permission. All of them render the real views off screen and exit.

```sh
# made-up providers and readings, no subprocess, no network, nothing saved
JUICE_DEMO=1 dist/Juice.app/Contents/MacOS/Juice

# write a PNG of a view (2x) and quit
JUICE_DEMO=1 JUICE_SNAPSHOT=/tmp/shelf.png dist/Juice.app/Contents/MacOS/Juice
```

| Variable | Values |
|---|---|
| `JUICE_DEMO` | `1` — demo data. `JUICE_DEMO_SHOW_ACCOUNTS=1` also shows the made-up accounts |
| `JUICE_SNAPSHOT` | output PNG path |
| `JUICE_SNAPSHOT_VIEW` | `shelf` (default), `menubar`, `menubar-label`, `settings-general`, `settings-providers`, `settings-add`, `settings-about`, `detail:<provider>`, `glass:<provider>` |
| `JUICE_SNAPSHOT_SIZE` | e.g. `1100x640` |
| `JUICE_SNAPSHOT_TIME` | animation clock in seconds (waves and bubbles), default `4.5` |
| `JUICE_SNAPSHOT_ACTION` | `slosh:<provider>`, `select:<provider>`, `drag:<provider>:<dx>[:release]`, `hover:<provider>`, `pour:<provider>` |
| `JUICE_SNAPSHOT_PROVIDER` | which provider the Providers tab shows |
| `JUICE_CLAUDE_NO_KEYCHAIN` | `1` — skip the Keychain and read Claude through `/usage` only |
| `JUICE_CONFIG` | path of a config file to use instead of the one in Application Support (for tests) |
| `JUICE_TRACE` | `1` — print frames per second and paint time to stderr |

```sh
# what the real readers return, as JSON (e-mails are shown as <account>)
dist/Juice.app/Contents/MacOS/Juice --probe
dist/Juice.app/Contents/MacOS/Juice --probe codex claude
dist/Juice.app/Contents/MacOS/Juice --probe --show-accounts
```

Screenshots of every view are in `docs/shots/`.

## Layout

```
Package.swift            Swift package, macOS 14+
build.sh                 app + DMG
brand/make-icon.swift    draws the icon (Core Graphics) and builds AppIcon.icns
Sources/Juice/
  Model/                 config, store, demo data, notifications
  Readers/               one reader per provider, process runner, terminal emulator
  Painting/              glass, liquid, straw, garnishes, stickers (all Core Graphics via SwiftUI Canvas)
  UI/                    shelf, physics, detail card, menu bar, settings
```

MIT licence.

### Film footage

`JUICE_DEMO=film JUICE_RECORD=/out/dir JUICE_RECORD_SCRIPT=takes.txt Juice` renders the real shelf frame by frame
at 60 fps while playing a script of cues (`<seconds> slosh|select|drag|fling|shake|set|pour|swap|label|accounts …`,
documented in `Sources/Juice/Recorder.swift`). `JUICE_DEMO=film` is a five-glass demo shelf where every glass reads.
