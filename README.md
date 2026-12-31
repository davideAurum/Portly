# Portly

Portly is a single-user, highly customizable browser home page — a "portal to the internet" that
runs entirely on your own Windows 11 PC. A small Node.js server bound to loopback serves the
dashboard and holds every credential; a tiny browser extension makes it the New Tab page in Chrome
and Edge. There is no Portly cloud service: besides the accounts you connect, Portly only contacts the
public services its features use (search suggestions, site icons, weather, sports scores and the
place name of your location), as the [privacy policy](site/privacy.html) lists.

**Get started: [docs/SETUP.md](docs/SETUP.md)** · What changed: [CHANGELOG.md](CHANGELOG.md)

## Features

- **Search** — multiple engines with keyword switching (`yt cats`), URL detection, suggestions and
  bookmark matches.
- **Launch pad** — bookmark groups with auto-fetched icons, drag-and-drop ordering, and import from
  Chrome, Edge or an HTML bookmarks file.
- **Calendar** — Google and Outlook.com with create/edit/delete; Yahoo and any CalDAV server plus
  ICS/webcal subscriptions read-only. Agenda, week and month views.
- **Mail** — Gmail, Outlook.com and IMAP (Yahoo, iCloud, Fastmail, …): unread counts, recent
  messages, mark read/unread, archive, trash, open in webmail.
- **Todoist** — tasks by filter, natural-language quick add, complete with undo.
- **GitHub** — a read-only status board of your repositories: CI results, open pull requests and
  issues, latest release, and a quick way into GitHub Desktop.
- **RSS feeds** — the latest headlines from RSS and Atom feeds, merged newest first.
- **Sports scores** — live scores, recent results and upcoming games for your teams, with box scores
  and where to watch.
- **Flights** — track your flights by number, typed in or found in your calendar: times, delays,
  gates and progress in the air, from FlightAware with your own AeroAPI key.
- **Music** — a remote control for Spotify: what is playing, play, pause, skip, seek, volume and which
  device it plays on. Needs Spotify Premium.
- **Weather** (Open-Meteo, no key) and a **clock** with greeting and extra time zones.
- **Notes** — plain-text notes saved as you type, one per widget. A note edited in two tabs or on
  two PCs is never silently overwritten: Portly asks which version to keep.
- **Customization** — a 12-column widget grid (add, remove, move, resize, several instances of any
  widget), per-widget settings, themes (light/dark, accent, gradient or image background, fonts,
  density, optional frosted glass), named profiles, and config export/import. The page is kept
  light on the graphics card: a background photo is stored as a still picture sized for your
  screen, its blur is prepared once instead of redrawn live, and the frosted-glass effect is off
  unless you turn it on.
- **Diagnostics** — **Settings → Diagnostics** shows the health of every account, calendar, feed
  and background job with what to do about a failure, the server log (short by default, Verbose
  on request), what the browser noticed, and a downloadable report. Secrets, contents and full
  addresses are never logged.

## How it fits together

```text
  Chrome / Edge                     Your PC, loopback only                     Internet
 +--------------------+          +-----------------------------------+      +-----------------+
 | New-tab extension  |--------->| Node server  localhost:5757       |----->| Google, Graph,  |
 | checks /api/health | redirect |  - serves the React app           |      | Yahoo, CalDAV,  |
 | and redirects      |          |  - JSON API /api/*                |      | IMAP, Todoist,  |
 +--------------------+          |  - SQLite + DPAPI-protected vault |      | Open-Meteo, ... |
 | Portly web app     |<-------->|  - sync scheduler, OAuth, fetch   |      +-----------------+
 +--------------------+   /api   +-----------------------------------+
                                   started by Task Scheduler when the
                                   extension's launcher asks (browser
                                   start / new tab) or at sign-in
                                   -> supervisor.ts -> index.ts, shown in
                                   Task Manager as portly-supervisor.exe
                                   and portly-server.exe
```

- **server/** — Node 26 + Hono, run directly from TypeScript (no bundling). SQLite via
  `node:sqlite`, credentials encrypted with AES-256-GCM under a DPAPI-protected key, all outbound
  requests through one guarded fetch (SSRF protection, size caps, timeouts).
- **web/** — React 19 + Vite 8 single-page app with TanStack Query; widgets are lazy-loaded
  modules in a registry.
- **shared/** — the API contract: TypeScript types and zod schemas used by both sides.
- **extension/** — Manifest V3 new-tab extension, plain JavaScript, no build step.
- **scripts/** — PowerShell helpers: setting up a new PC, foreground start, autostart
  install/remove, status, the `portly` command, update, try-branch, release package
  install/build/check/publish, publishing the browser-only site, and the self-checks
  (`check-scripts.ps1`, the extension and native host tests).

The full design, including the security model, is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Security in one paragraph

The server only listens on loopback, checks the `Host` header, requires `X-Portly: 1` plus
same-origin fetch metadata on API calls, sends CORS headers to nobody but the one Pages site you
configure (and answers it only for browsers paired on Portly's own page, with a token on every
request; the paired site can do everything Portly's own page does except approve a new pairing —
see [Pages site with Portly on this PC](docs/setup/pages-local-server.md#security-one-site-every-page-on-it)),
lets your other PCs in only through a reverse proxy you run on this one and only after you approve each PC here
([Using Portly from your other PCs](docs/setup/other-pcs.md); the server itself never listens beyond loopback),
serves the app with a strict Content-Security-Policy (no inline or eval'd script), stores
credentials encrypted with a DPAPI-protected key and never returns them to the browser, treats every
email, calendar feed and favicon as hostile input, and fetches untrusted URLs only through a guarded
client that refuses private-network addresses. Details: [ARCHITECTURE §4](docs/ARCHITECTURE.md#4-security-model-mandatory).

## Requirements

- Windows 11 (DPAPI vault, Task Scheduler autostart)
- Chrome or Edge for the new-tab extension
- From the source code: Node.js 26 (any 26.x release; other majors are refused by `engine-strict`)
  and npm ≥ 11.10. A release package brings its own Node.js.

## Install

In PowerShell:

```powershell
irm https://davideaurum.github.io/portly/install.ps1 | iex
```

installs the latest release package (its own Node.js included; no Git, npm or administrator rights)
into `%LOCALAPPDATA%\Programs\Portly`, with autostart and the `portly` command;
`portly update`, or **Update** in Settings → About, updates it. Details: [docs/SETUP.md](docs/SETUP.md#install); building and
publishing releases: [docs/setup/releases.md](docs/setup/releases.md).

## Quick start (from the source code)

```powershell
npm ci
npm run build
npm start        # http://localhost:5757
```

On a new PC, `scripts\setup.ps1` does all of this plus Node/Git, autostart and the `portly`
command in one go ([one-command setup](docs/SETUP.md#one-command-setup-on-a-new-pc)).

Then [install the extension](docs/setup/extension.md), [turn on autostart](docs/setup/autostart.md)
and [connect your accounts](docs/SETUP.md#connect-your-accounts).

## Browser-only build

Portly can also be built as plain files that run entirely in the browser — no server, hosted on
GitHub Pages — with search, bookmarks, clock, weather, notes, Todoist, GitHub, sports scores, themes, profiles
and export/import, Outlook.com calendars (the browser signs in to Microsoft and syncs them itself) and
the Music widget (the browser signs in to Spotify and controls it itself).
Mail, feeds, Google and app-password accounts, and ICS links need the server and are left out. Your
data lives in that browser's storage (IndexedDB), moved between computers with export/import. The
launch pad (groups, bookmarks and custom icons) can also sync between browsers through your
OneDrive or a private GitHub repository
([launch pad sync](docs/setup/static-build.md#launch-pad-sync)).

Supported browsers for the alpha: Chromium ones, that is **Chrome** and **Edge**. Firefox is
checked by hand at most (a smoke run: the page loads and its widgets work), never with the full
test pass, and even that run is still to come; Safari drops a site's storage after seven days
without a visit. So neither is supported yet ([details](docs/setup/static-build.md#browsers)).

```powershell
npm run build:static     # web\dist-static; set PORTLY_STATIC_BASE=/<repo>/ for a project site
npm run preview:static   # http://localhost:5173 (localhost only)
```

Publishing goes to a separate **public** repository made for the site (a new, empty one, or your
`<user>.github.io` user site), since every publish replaces its whole content:
`scripts\publish-static.ps1`, or the manual GitHub Actions workflow
`.github\workflows\static-pages.yml`. What is and isn't available, where the data lives and the
privacy notes are in [docs/setup/static-build.md](docs/setup/static-build.md).

**Hybrid mode.** When Portly also runs on the PC, the published site can use it: a browser paired
once on Portly's own page gets Portly's data and every feature; while Portly isn't running it shows
the last view, read-only, until Portly is back. Only a browser that was never paired uses the site's
own in-browser copy (the two are never synced). The new-tab extension follows Portly on
this PC: it opens the Pages site when the server has one. Set-up:
[docs/setup/pages-local-server.md](docs/setup/pages-local-server.md) (server: `PORTLY_PAGES_URL`;
build: `PORTLY_STATIC_SERVER`, default `http://127.0.0.1:5757`, `off` to disable).

**Other PCs.** One Portly can serve your other PCs too: an encrypted reverse proxy on the main PC (Tailscale
Serve, inside your own tailnet) forwards them to a second loopback port, each PC asks to connect once and shows a
short code, and you approve it in Settings → Devices on the main PC. Accounts connected on the main PC work from
every PC; what needs the main PC itself stays there: signing in to Google or Microsoft, resetting credentials,
importing browser bookmarks, approving PCs and paired browsers, the OAuth client settings and the diagnostics report.
With a Pages site, every PC opens the same address: on another PC the site connects to the main PC's Portly once
(**Use Portly on another PC**, with the Tailscale address typed once per browser, or filled in by the link in
Settings → Devices). Set-up:
[docs/setup/other-pcs.md](docs/setup/other-pcs.md) (`setup.ps1 -RemoteOrigin`, or `PORTLY_REMOTE_ORIGIN` by hand). With `-RemoteLogin` (`PORTLY_REMOTE_LOGIN`),
your own Tailscale devices connect without being approved one by one.

## Repository layout

| Path | Package | What it is |
| --- | --- | --- |
| `shared/` | `@portly/shared` | API contracts: TypeScript types + zod schemas |
| `server/` | `@portly/server` | Hono + `node:sqlite` server, run directly from TypeScript |
| `web/` | `@portly/web` | React 19 + Vite 8 single-page app; `web/src/static/` is the browser-only build's in-browser backend |
| `extension/` | — | Manifest V3 new-tab extension (plain JS) |
| `native-host/` | — | Native messaging host the extension uses to start Portly |
| `scripts/` | — | PowerShell scripts: setup, start, autostart install/remove, status, the `portly` command, update, try-branch, release package install/build/check/publish, publishing the browser-only site, and their checks |
| `site/` | — | Static home, privacy and terms pages for the Google and Microsoft consent screens |
| `docs/` | — | Architecture, setup guides, roadmap, and the design system in `docs/brand/` (brand book, tokens, component guides, logos) |

## npm scripts

| Command | What it does |
| --- | --- |
| `npm ci` | Install exactly what `package-lock.json` pins (install scripts are disabled in `.npmrc`). |
| `npm run dev` | Server with `node --watch` (`PORTLY_DEV=1`) plus the Vite dev server; open the Vite URL. |
| `npm run build` | Build the web app to `web/dist` (the server needs no build). |
| `npm run build:static` | Build the browser-only app to `web/dist-static` (`vite build --mode static`; `PORTLY_STATIC_BASE` sets the URL prefix). See [docs/setup/static-build.md](docs/setup/static-build.md). |
| `npm run preview:static` | Serve `web/dist-static` at `http://localhost:5173` to check it (localhost only). |
| `npm start` | Run the server (`node server/src/index.ts`), serving `web/dist`; fails clearly if it is missing. |
| `npm run typecheck` | `tsc --noEmit` for shared, server, web and the web build's config. |
| `npm test` | `vitest run` (server, web and static projects; one project alone: `node node_modules/vitest/vitest.mjs run --project static`), the extension tests (`npm run test:extension`), the native host tests (`npm run test:native-host`), then `npm audit --omit=dev --audit-level=high`. |

GitHub Actions runs `npm run typecheck`, `npm test`, both builds, `scripts\check-scripts.ps1` and
`scripts\check-release.ps1` on Windows for every push to `main`, every pull request and on demand
(`.github\workflows\ci.yml`).

## Scripts

Run PowerShell scripts as `powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\<name>.ps1`.
The ones you need most:

| Command | What it does |
| --- | --- |
| `scripts\setup.ps1` | Sets up a new PC from the source code in one go ([one-command setup](docs/SETUP.md#one-command-setup-on-a-new-pc)). |
| `scripts\start.ps1` | Runs Portly in the foreground with checks: Node version, builds `web\dist` if missing, refuses to start twice. |
| `scripts\install-autostart.ps1` | Registers the **Portly Server** scheduled task and the launcher the extension uses to start Portly ([Autostart](docs/setup/autostart.md)). `-DryRun` shows everything and changes nothing. |
| `scripts\uninstall-autostart.ps1` | Removes autostart and the launcher; leaves your data alone. |
| `scripts\status.ps1` | Health, processes, other Portly servers on any port, task, launcher, settings and log tails (also `portly status` and `portly status --full`). |
| `scripts\get-extension.ps1` | Downloads just the new-tab extension from the Pages site, for a PC without Portly (`irm https://davideaurum.github.io/portly/get-extension.ps1 \| iex`; [how](docs/setup/extension.md#get-the-extension-on-a-pc-without-the-code)). |
| `scripts\publish-static.ps1` | Builds the browser-only app and publishes it to your public Pages repository; `-Hub` sends new browsers to your main PC ([how](docs/setup/static-build.md#publish-to-github-pages)). |
| `scripts\check-scripts.ps1` | Self-checks for the PowerShell scripts and the native host (dry runs only). |

Every script with all its options, including the release scripts, `update.ps1`, `try-branch.ps1`
and the `portly` command: [scripts/README.md](scripts/README.md). The extension and native host
tests also run alone (`node scripts/check-extension.mjs`, `node scripts/check-native-host.mjs`), and
`node extension/tools/generate-icons.mjs` regenerates the extension icons.

On your other PCs, `portly connect` makes the `portly` command act on the main PC: status, device
requests and updates ([how](docs/setup/other-pcs.md#the-portly-command-on-another-pc)). `portly.cmd`
in the repository root runs it from a clone.

## Configuration

Portly reads its settings from environment variables (`server/src/config.ts`): the port
(`PORTLY_PORT`, default `5757`), the data folder (`PORTLY_DATA_DIR`), your Pages site
(`PORTLY_PAGES_URL`), the address your other PCs use (`PORTLY_REMOTE_ORIGIN`) and a few more. Every variable, including the development and build-time ones,
is listed in [SETUP: Configuration](docs/SETUP.md#configuration).

## Documentation

- [Setup overview and quick start](docs/SETUP.md)
- Accounts: [Google](docs/setup/google.md) · [Outlook.com](docs/setup/microsoft.md) ·
  [Yahoo](docs/setup/yahoo.md) · [CalDAV, IMAP & ICS](docs/setup/caldav-imap.md) ·
  [Todoist](docs/setup/todoist.md) · [Spotify](docs/setup/spotify.md)
- [New-tab extension](docs/setup/extension.md) · [Autostart](docs/setup/autostart.md) ·
  [Adding a PC](docs/setup/add-a-pc.md) · [Moving the main PC](docs/setup/move-main-pc.md) ·
  [Troubleshooting](docs/setup/troubleshooting.md)
- [Browser-only build on GitHub Pages](docs/setup/static-build.md) ·
  [Pages site with Portly on this PC](docs/setup/pages-local-server.md) ·
  [Using Portly from your other PCs](docs/setup/other-pcs.md)
  ([on a phone or tablet](docs/setup/other-pcs.md#using-portly-on-a-phone-or-tablet))
- [Architecture](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md)

## License

MIT — see [LICENSE](LICENSE).
