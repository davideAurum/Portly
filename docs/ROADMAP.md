# Portly — Roadmap

> Status: ⬜ Planned · 🚧 In Progress · ✅ Done · ⛔ Blocked. The badges and the Progress block are kept by `roadmap.py update`; do not edit them by hand. Adopted from the earlier roadmap on 2026-12-23; the original is kept, unchanged, at `docs/archive/ROADMAP-2026-12-pre-adoption.md`.

## Current Progress

<!-- roadmap:progress:start -->
> 📍 **CURRENT PROGRESS**
>
> **Now:** Phase 3 — Every PC on Portly and Homebase retired 🚧
>
> **Next:** **3.3** Connect the first other PC
>
> **Done:** 61 of 67 tasks (91%) · 5 of 8 phases
<!-- roadmap:progress:end -->

## Rules

- Anything that makes something public, or touches another PC, waits for an explicit go-ahead at that moment.
- An item is done only when it has been met for real. Green tests with fakes are the floor, not the proof.
- A commit's *Not tested* note is copied into the checks table below in the same commit.
- Manual runs use a scratch `PORTLY_PORT` and `PORTLY_DATA_DIR` with `PORTLY_PAGES_URL` cleared. Installer scripts never run for real unasked.
- No full test suites in several sessions at once. Chromium (Chrome, Edge) is the supported browser for the alpha.

## Standing decisions

- Launch pad sync: OneDrive or a private GitHub repository, one sync connection per browser, no passphrase encryption; layouts and theme stay per PC.
- The Pages site stays on the shared `davideaurum.github.io` origin; the risk is accepted until someone else uses it.
- The other PCs run no server of their own; they connect to the main PC through Tailscale Serve.

## Checks never run for real

| Check | From | Planned in | Result |
| --- | --- | --- | --- |
| Going to the main PC: a real publish with `-Hub`, the redirect from the Pages site on another PC after its site data was cleared (with the browser's local network prompt), Tailscale sign-in without a click there, `?stay`, and the main PC's own New Tab staying put; only fakes, jsdom and dry runs ran (a local preview showed the site still loads with a hub set and local network access blocked) | this change, 2026-12-31 | the owner, after the next release | not yet |
| The `portly` command, what is still untried: a real `update` started from another PC and followed across the restart; `portly.cmd` handing over to the installed launcher on the PC with the server task (nexus has not added its `portly` there, so only the installed one is on PATH). Tried for real on 2026-12-27 from a second PC over Tailscale, with `portly` added by nexus: connect and approval, `status`, `devices`, `update` with nothing newer to install, `disconnect` and connecting again; `portly status` on the main PC still shows its own Portly | `portly` on other PCs, 2026-12-27 | the owner, at the next release | partly |
| The spinner cut to the window's width in a real `portly update`: a long step ("Unpacking into ...") in a narrow Windows Terminal window under PowerShell 7.7 staying on one line that updates in place, child lines such as "Stopped 2 Portly process(es)." landing on their own line, the `portly start` progress bar the same, and resizing the window while a spinner runs; only the self-checks and a fake child step in a 60-column conhost window (Windows PowerShell 5.1 and PowerShell 7.6) ran | spinner width fix, 2026-12-12 | the next `portly update` on the main PC | not yet |
| The new `portly status` on a connected PC showing **Errors** and **Not detected** with the real main PC (vault locked, this PC removed, main PC off), and its colored light in Windows Terminal; only Healthy ran against the real one, the other states against fixtures | `portly status` layout, 2026-12-28 | the owner, when one of these happens | not yet |
| Approving a device from an already connected PC through Tailscale Serve, the "Approved from" badge and the 7-day expiry warning in a real browser; the one-refusal grace (`REVOKE_CONFIRM_MS`) against a real server restart; only fakes and jsdom ran | this change, 2026-12-17 | the owner, with the second PC | not yet |
| Mail subfolders against real mailboxes: the folder tree and listing a ticked folder on a real Gmail account (nested labels), an Outlook.com account (child folders) and a Yahoo/IMAP account (nested mailboxes); only fakes ran, so provider quirks (label name clashes, hidden folders, namespace prefixes) are unseen | this change, 2026-12-17 | the owner, with a real account of each kind | not yet |
| The calendar and mail sidebars in a real browser: dragging the border, the arrow keys on it, the eyes and switches staying inside at the smallest width (names cut with an ellipsis, the mail unread count dropped under 140 px), the saved width after a reload, and the calendar sidebar floating below 420 px; only component tests in jsdom ran, no layout was seen | this change, 2026-12-17 | the owner, after the next release | not yet |
| `portly devices` and `portly devices approve <code>` over a real SSH session on krakel, with a real request from another PC; run against a scratch server on this PC (listing, approving by a lower-case code, the request leaving the list) and against a fixture only | this change, 2026-12-17 | the owner, after the next release is installed on krakel | not yet |
| The weather card fitting its height (it drops the wind line, then feels-like and the strips' small print, then the strip or the 7-day list's last days) on a real card at several heights, zoom levels and font sizes; only a hook test with a faked box ran | this change, 2026-12-17 | the owner, after the next release | not yet |
| This browser's old copy (B.11 phase 2, step 3) in a real browser: the card shown on a page using the main PC whose browser still holds its own copy, *Download and remove* saving a file that imports on the browser-only site and then deleting the copy (gone from the browser's site data), *Remove without downloading* after the confirmation, and another tab still on the browser copy asking for a reload; only tests against a fake IndexedDB and component tests in jsdom ran | B.11 phase 2 step 3, 2026-12-10 | the owner, after the next release, on another PC | not yet |
| The read-only last view (B.11 phase 2, step 2) on real PCs: another PC's open page with the main PC stopped showing "Your main PC isn't answering" after about 45 s instead of switching to the browser's copy, a change failing with that message, Check again, the page carrying on by itself when the main PC is back, and a new tab opened while it is away starting on the main PC with the last view; only controller tests with fake timers and component tests in jsdom ran | B.11 phase 2 step 2, 2026-12-10 | the owner, after the next release, on the main PC and another PC | not yet |
| Shared frosted glass and weather default (B.11 phase 2, step 1) on real PCs: the frosted glass switch reaching a second PC's page, *Frosted glass on this PC* overriding it there only, a browser that had frosted glass on before the update keeping it on, *Every PC uses its own location by default* asking each browser for its own position, and *On this PC* (its own position or a place) changing the weather on one PC only; only component tests in jsdom ran | B.11 phase 2 step 1, 2026-12-10 | the owner, after the next release, on the main PC and another PC | not yet |
| Tailscale sign-in (B.11 phase 1) on a real tailnet: Serve's `Tailscale-User-Login` matching `PORTLY_REMOTE_LOGIN` so a new browser on another PC connects with no approval (through the Pages site and the Tailscale address), a request from a tagged device still waiting, the "Signed in with Tailscale" marker on the main PC, and `portly status --full` showing "Tailscale login"; only route tests with headers set by hand, the web tests, `setup.ps1 -DryRun -RemoteLogin` and `check-scripts.ps1` ran | B.11 phase 1, 2026-12-09 | the owner, after a release with it is installed on the main PC and the variable is set | not yet |
| The new main PC after a restart: Autologon signs in and the Logon-mode task brings Portly back with no one at the PC, other PCs reconnect by themselves, and Portly keeps running after a Remote Desktop session is disconnected | the move-main-pc fixes, 2026-12-08 | the first Windows Update restart of the mini PC | not yet |
| The Flights widget against the real AeroAPI: saving a key (the free `/account/usage` check), a real flight's answer mapped right (times, gates, phase, progress, the flight picked for the local date), the status codes for a refused key and a rate limit (the spec documents none), the spend for one tracked flight, and calendar detection on real airline events; the look in light and dark and at narrow widths. Only fixtures shaped from the OpenAPI spec 4.17.1 and component tests ran | this commit, 2026-11-16 | the owner's first AeroAPI key | not yet |
| `portly stop` for real (the task's server with its supervisor, a leftover `npm run dev`, `--all`), and `portly dev` stopping a leftover Portly server or Vite on its ports: only `portly status`, `portly stop --dry-run`, `portly stop --all --dry-run`, `portly dev --dry-run` and the selection checks in `check-scripts.ps1` ran | this commit, 2026-11-17 | the next leftover development server | not yet |
| The CLI banner in a real Windows Terminal: the status light's colors and the dot glyph in Windows PowerShell 5.1 and PowerShell 7; only output forced with `PORTLY_FANCY=1` through a pipe was read | this commit, 2026-11-17 | the next `portly status` | not yet |
| `portly status`'s Health block in the installed Portly: the Processes line with the real `portly-supervisor.exe` and `portly-server.exe`, and the Health lines for a browser whose native host is missing or broken; only this worktree's run (no processes of its own, both hosts OK) and the fixture checks ran | this commit, 2026-11-17 | the next update of the installed Portly | not yet |
| The design system docs in `docs/brand/` against the app: the component guides and brand book were checked against the code by reading it, the wordmark SVGs only as rendered images; nobody has built a screen from the guides yet, and the porthole wordmark is not used anywhere in the app | this commit, 2026-11-16 | the next UI change that follows `docs/brand/` | not yet |
| Step 1 (`get-extension.ps1`) and step 2 (`install.ps1`) on real PCs: the Tailscale check (installed, not signed in, missing), the connect page opening after the extensions page, and step 2 refilling step 1's extension folder so the browser needs only a Reload; only a dry run, a temporary folder and fakes | this change, 2026-11-16 | phase 4, the Surface and the main PC | not yet |
| New-tab extension 0.5.4 on a PC with the extension and no launcher: a new tab opening the Pages site at `#/connect`; only fakes in the page tests | this change, 2026-11-16 | phase 4, the Surface | not yet |
| The new `portly` command and its Harbor theme on screen: `portly update` (release and checkout) and `portly start` with the spinner and progress bar in Windows Terminal, and the theme in conhost, Git Bash and PowerShell 7; only the self-checks (plain output), a forced-theme run with the output piped, and `portly help`/`status`/`-v` in one terminal tab | this change, 2026-11-16 | the next `portly update` on the main PC | not yet |
| Why Weather's requests to Open-Meteo timed out on the main PC from 9:21 on 2026-11-16, and why the widget said "Updated 2 days ago" while Diagnostics said the last success was two hours earlier; seen only from dg-surfacepro | this commit, 2026-11-16 | a look on the main PC | not yet |
| The vault's canary rewrite on a real DPAPI-protected vault: the first start of the new version should log `vault: canary rewritten` once and keep every secret; only the fake protector ran | this commit, 2026-11-16 | the next update of the main PC | not yet |
| The `pt-` rename of the CSS names and classes in a real browser: every page and widget unchanged in light and dark; only component tests and both builds ran | this commit, 2026-11-16 | the owner's next look after the next release | not yet |
| The `Pt` rename of the PowerShell helpers in a real install, update and `portly` command; only the self-checks (dry runs and stand-ins) ran | this commit, 2026-11-16 | the next release's `portly --update` on the main PC | not yet |
| A browser bookmark import from a real Chrome or Edge profile after the source seed changed; only fixtures ran | this commit, 2026-11-16 | the owner's next bookmark import | not yet |
| The mail widget's folder chips (Inbox, Sent, Drafts, Spam, Trash) with real Gmail, Outlook.com and Yahoo accounts: that each provider's folders list and look right, Sent/Drafts rows (they show the sender, not the recipient), IMAP servers whose folder names the fallback list misses, and the look in light and dark and at narrow widths; only fake providers and component tests ran | this commit, 2026-11-16 | the owner's next look at the widget | not yet |
| The mail widget's account sidebar in a real browser with real accounts: its look in light and dark, the collapsed rail, narrow cards, and the saved choices surviving a reload and the Pages build; only component tests ran | this commit, 2026-11-08 | the owner's next look at the widget | not yet |
| A phone really sending a report: the helper app doesn't exist yet, so the full run of the server side (29 of 29, on a scratch server) used this PC's curl with the phone unplugged. Also never run: a reporter connecting through the real Tailscale Serve address | 8ebe243, 2026-11-06 | M.5 phase 3 | not yet |
| The Pages site on the main PC showing a report in hybrid mode, and a connected PC showing it through Tailscale; the widget was seen only on Portly's own page on this PC, and the gate lets both through in tests | 8ebe243, 2026-11-06 | M.5 phase 3 | not yet |
| The phone's player beside a real Spotify account: what shows when both play, or when Spotify needs reconnecting. The rules are tested with a fake Spotify; the scratch run had no account connected | this commit, 2026-11-06 | M.5 phase 3 | not yet |
| The browser-only site answering the phone question in a real browser: its `null` was covered by a unit test and the build only, so the Music widget on that site with no paired server was not looked at | this commit, 2026-11-06 | M.5 phase 3 | not yet |
| Whether Android keeps the helper's listener alive for a day on battery, whether Tailscale stays connected on the phone all day and on mobile data, and what that costs in battery. Phase 0 saw minutes with the phone plugged in; the one-day reading of the test app's *Background check* lines is still owed | 8ebe243, 2026-11-06 | M.5, the one-day phone test, then phase 3 | not yet |
| Whether the helper can send with the screen off and the phone idle: the test app has no internet permission, so phase 0 could not show it. If it can't, the helper may need a battery exemption | 8ebe243, 2026-11-06 | M.5 phase 3 | not yet |
| Whether a command from another app reaches Pocket Casts' session | 8ebe243, 2026-11-06 | M.5 phase 4, if it is chosen | not yet |
| The GitHub widget on the published Pages site against the real `api.github.com`: GitHub's CORS answer was checked with a preflight from the command line, not from a browser | this commit, 2026-11-05 | the owner's first token on the published site | 2026-11-05 on 0.2.0-alpha.8 (b751661): the browser-only build reached `api.github.com` in the desktop app's browser pane under the real CSP, from the local preview and with no token. The published site itself: not yet |
| The Update button against the real thing: registering a real `\Portly Updater` task with `install-autostart.ps1`, `schtasks` starting it with no visible window, `install.ps1` stopping `\Portly Server` from inside it, the check against the real GitHub API through the server, a real run writing `update-status.json` and `update.log`, `portly --update --force` setting up a missing task, a real browser being refused `POST /api/update` from the Pages site and allowed from Portly's own page, and the card through a real update from each PC: its look in light, and the other PC's first connect at the Tailscale address. Scripts ran in temporary folders with stand-ins for the task, and the card in a real browser with `/api/update` faked in the page | this commit, 2026-11-05 | the release after 0.2.0-alpha.8, on the home PC (design/update-button.md section 14) | not yet |
| The OpenSSH steps of design/remote-update.md section 8 on a real main PC: key sign-in, `portly --update` over SSH, a dropped connection during an update, whether `command=` limits the key; the `\Portly Update` task, never registered; the outage length of a real update; scratch tests and a dry run only | this commit, 2026-11-05 | the owner's SSH setup, after the review of that document | not yet |
| The "older than this site" notice in a real browser, with its look in light and dark, on the live Pages site against a server that really is older, on a connected PC and in a paired browser, and going away after a real `portly --update`; only component tests with a fake controller ran | this commit, 2026-11-05 | the next time a Pages publish gets ahead of the main PC | not yet |
| A real `install-autostart.ps1` and `portly --update` run after the Homebase code was removed (dry runs, fakes and `check-release.ps1`'s temporary install passed; a scratch start of the server ignored leftover Homebase files); the CSP of both builds by hand | Homebase removal, 2026-11-04 | 3.7, the first update of the main PC after merging | The real runs: not yet (the PC that made 0.2.0-alpha.6 has no installed Portly). The CSP: 2026-11-04 on 0.2.0-alpha.6 (c1182b6), zero violations in both builds (ARCHITECTURE 13) |
| The OneDrive spike (sign-in, app folder reads and writes, cross-origin download URLs) in Firefox and Safari; only the desktop app's Chromium-based browser pane was used | 3b3edd7, 2026-10-19 | 6.7 (Firefox smoke run); Safari stays unsupported | not yet |
| The 6-hour retry guard after Reconnect on the published site (at most one further `prompt=none` attempt): 2.1 saw the fallback to Reconnect, but nobody counted the redirects or read Diagnostics > This browser | this commit, 2026-10-26 | 6.7 (the two-browser test signs in on Pages again) | not yet |
| A PC whose policy blocks running programs from `%LOCALAPPDATA%` (the task should fall back to `node.exe` and the supervisor to its own program) | 89e4325, 2026-10-18 | none: parked, cannot be reproduced on Windows 11 Home | not yet |
| `setup.ps1` on a fresh PC without Node.js, now that the major is pinned: it must install Node 24 (today winget's `OpenJS.NodeJS.LTS`, later `OpenJS.NodeJS.24`) and stop on another major; checked only with `node.exe` hidden from PATH on this PC | 1.11, 2026-10-21 | none planned: the other PCs connect instead (F11, 2026-10-29); the next PC that installs Portly with `setup.ps1` | not yet |
| The Node 26 move: `build-release.ps1` downloading nodejs.org's 26.13.0 zip against the SHA-256 in `node-runtime.json` (copied from nodejs.org's SHASUMS256.txt, not yet downloaded); `setup.ps1` on a fresh PC without Node.js installing 26 through winget (`OpenJS.NodeJS.LTS`); the autostart task and native host on Node 26 | Node 26 move, 2026-11-16 | the next release build and the next PC set up with `setup.ps1` | not yet |
| The connect screen's name filled in on the second PC through Serve (its computer name): only `curl` with a forwarded address against a scratch server on this PC, which asked the real Tailscale, and the web tests with a mocked answer | B.6 name commit, 2026-10-21 | 3.3 (the owner's next connect from another PC) | not yet |
| The name suggestion on a main PC without Tailscale installed (every lookup null, nothing spawned, one log line at start): only the executable rule with a fake environment and the test stub; this PC has Tailscale | B.6 name commit, 2026-10-21 | none yet: Tailscale is installed for every account on this PC, so 4.3 could not try it; a PC without Tailscale | not yet |
| The name lookup's in-flight cap (four processes at most) against real `tailscale.exe` processes: six addresses at once finished too fast to hit it on this PC; the unit test pins it | B.6 name commit, 2026-10-21 | a later check with a slow or stalled Tailscale | not yet |
| Connecting an Android phone through Tailscale Serve (the connect screen, the code, the `__Host-` cookie in Chrome on Android, the stacked layout below 768 px, the name Tailscale suggests for a phone): documented from the code only; every real check used a second Windows PC | phone docs commit, 2026-10-25 | the owner's first connect from a phone | not yet |
| [Adding a PC](setup/add-a-pc.md) followed verbatim on a real PC, from the install to green Diagnostics; written from the scripts and guides only | 4.4 commit, 2026-10-27 | none planned: the other PCs connect instead (F11, 2026-10-29); 3.3 follows other-pcs.md | not yet |
| The `bookmarks-sync-fields` upgrade on a real browser's existing launch pad (IndexedDB data from before 6.3) and the stamps after real edits across two tabs; only static tests over memory storage | 6.3 commit, 2026-10-27 | 6.7 | not yet |
| GitHub's answers to a refused contents write: `409` for a stale `sha`, `422` for a missing one, what a `sha` on a missing file gets (the store assumes `422`, handles `404`), and a `409` for two writes to the branch at once; only GitHub's docs and the in-memory GitHub | G.2 commit, 2026-10-27 | G.3 | not yet |
| Archiving and trashing a Yahoo message over IMAP for real (2.6 saw both offered, with only fakes behind them) | 2.6 commit, 2026-10-29 | the owner's next Yahoo archive or trash | not yet |
| A field-by-field comparison of each provider's live answer with the fields its mapper reads (drift that keeps health green); 2.7 checked health only | 2.7 commit, 2026-10-29 | the next provider sweep with the verbose Diagnostics log, if wanted | not yet |
| An install or update on a PC where another Windows account already has Portly: today Windows refuses the shared `\Portly Server` task name (0x80070005) and the installer advises running as administrator, which does not help; the clearer message is not built yet | 6.8 commit, 2026-10-29 | 0.2.0-alpha.3 (the message), with *Several Windows accounts on one PC* | not yet |
| The grouped new-event calendar list with real Google and Outlook.com accounts in a browser; only the widget test with a mocked account | alpha.3 commit, 2026-10-29 | the owner's next new event | not yet |
| The reworded access-denied message of `install-autostart.ps1` on a PC where another account owns `\Portly Server`; only the text, read through the scripts' self-checks | alpha.3 commit, 2026-10-29 | a second account on a PC (*Several Windows accounts on one PC*) | not yet |
| Manage's App registration field (status and Edit) in the running app; only the settings test with mocked answers | alpha.3 commit, 2026-10-29 | the owner's next look at Manage | not yet |
| The Portly UI design system inside Claude Design: the preview cards in the project's Design System pane, and a design built there with `window.PortlyUI` (styles, Cascadia fonts, `PortlyQueryProvider`); only headless Chrome screenshots of the local cards before upload | design-sync commit, 2026-10-29 | the owner's first look at the project | not yet |
| A re-sync from a fresh clone (`prepare.mjs`, then the converter with `--remote` against the uploaded `_ds_sync.json`); only first-sync builds in this checkout | design-sync commit, 2026-10-29 | the next design sync | not yet |
| The dimmed disabled Slider and tab in the running app (a settings page with a disabled slider or tab, in light and dark themes); only headless Chrome screenshots of the design-sync preview cards | disabled-style commit, 2026-10-29 | the owner's next use of such a setting | not yet |
| The Pages site connected to the main PC on a phone (Chrome on Android with the Tailscale app); never tried | B.7 commit, 2026-10-30 | the owner's next phone connect | not yet |
| Approving another PC on the published Pages site paired on the owner's main PC (Approve and Deny there, and `localhost:5757/#/settings/devices` forwarding to the site) with a real second PC through Tailscale Serve; checked on a scratch server with a local Pages build and a remote port on loopback (pairing, a request from a script, Approve on the site, the poll answering approved, the own page forwarding), plus route and page tests | approve-on-Pages commit, 2026-10-30 | the owner's next approve (0.2.0-alpha.5 is installed and the site published, 2026-11-04) | not yet |
| The notes widget on two real PCs editing one note (through the main PC's server), on the published Pages site and in hybrid mode, and in Edge or Chrome themselves; checked only in the desktop app's browser pane on a scratch server build (add, autosave, a conflict made by a direct `PATCH`, *Keep mine*, the draft restored after a reload, *Not saved* with the server stopped and the retry, the settings dialog, light theme at 2 × 2) and on `preview:static` in two tabs (a save showing in the other tab, a real two-tab conflict, *Use saved*) | notes commit, 2026-10-30 | the owner's first use of the notes widget | not yet |
| The provider widgets opened by hand on 0.2.0-alpha.4 with the owner's accounts (release step 3); only the Diagnostics health subjects, all ok after the update | alpha.4 published commit, 2026-10-30 | the owner's next use, or the next release's check | not yet. 2026-11-04 (0.2.0-alpha.5): again only the health subjects, 39 of 39 ok after the update. 2026-11-04 (0.2.0-alpha.6): not run, the PC that made it has no installed Portly. 2026-11-05 (0.2.0-alpha.7 and 0.2.0-alpha.8): not run before publishing, for the same reason; the owner's update does it |
| `portly --update` started from PowerShell 7: `Get-FileHash` is not recognized, because the second Windows PowerShell that `portly.ps1` starts loads PowerShell 7's `Microsoft.PowerShell.Utility` 7.0 through the inherited `PSModulePath`. It stops before anything changes. Fixed, not released: `Common.ps1` takes PowerShell 7's folders out of `PSModulePath` in Windows PowerShell. Checked through a `.cmd` file with a fake of the module and with this PC's real folders, using a stand-in script, not a real update | alpha.5 published commit, 2026-11-04 | a real `portly --update` started from PowerShell 7 on a version with the fix (the copy that runs is the installed one, so the update to that version still goes through Windows PowerShell) | not yet |
| A whole update of the installed Portly with its start check passing. 0.2.0-alpha.5 got there with `install.ps1 -SkipAutostart` and `portly --start`, checked by `/api/health` and Diagnostics, so the installer's own check of the new version did not count. The rollback did run for real on 2026-11-04 and put 0.2.0-alpha.4 back (task enabled, database restored), though it printed that the previous version did not start, the same false result | alpha.5 published commit, 2026-11-04 | the update to the next release (`Get-HbPortListeners` is fixed, not released; the new version's own `install-autostart.ps1` runs the check) | not yet |
| Spotify from the browser-only site with a real account: the sign-in through the site's own address, a token refresh, and every player call. Checked instead, in a real browser under the real CSP: Spotify's player and token addresses answered in a way the page could read (401 and 400, with no account), a refused refresh left the account at **Reconnect**, and the built widget ran against answers stood in for inside the page | M.3, 2026-11-05 | the owner's first sign-in on the published site | not yet |
| The server's Spotify code with a real account since its mapping moved to `spotify-mapping.ts`. The owner's real run was on 0.2.0-alpha.7, before the move; the server's Spotify tests pass unchanged apart from where they import from | M.3, 2026-11-05 | the owner's first use of the next release | not yet |
| Whether Spotify exposes `Retry-After` on a real 429 across origins. Its 401 exposes no headers, so the browser backend is built to wait 30 s when it cannot read it | M.3, 2026-11-05 | the first rate limit in the browser | not yet |
| Quick presses on the Music widget against real Spotify: repeat cycled and shuffle pressed in a burst, ending on the state shown, with no button flipping back. Only tests with a fake Spotify and held answers covered it, so how long Spotify really takes to apply a command, and whether `MUSIC_SETTLE_MS` is enough after a burst, were not seen | this commit, 2026-11-05 | the owner's first use of the release after 0.2.0-alpha.7 | not yet |
| The Calendar widget's sidebar in a real browser: its look in light and dark, the floating layout below 420px, the eye toggles with real Google, Outlook.com and ICS calendars, and the saved open state after a reload; only unit tests ran | this commit, 2026-11-08 | the owner's next look at the Calendar widget | not yet |
| The question before `npm ci` in `portly update` (a checkout), typed at a real terminal: Enter and n, and `--yes` / `--skip-dependencies` on a real outdated install; only dry runs and the non-interactive self-check ran | this commit, 2026-11-16 | the next `portly update` in the main checkout after a lockfile change | not yet |
| `portly start` stopping a real stale `node serversrcindex.ts` that holds the port (Stop-PtStaleServers, Get-CimInstance and Stop-Process on a real process); only the selection was run, on fake process lists | this commit, 2026-11-17 | the next time a development server is left running | not yet |
| The kept device location and **Update my location** with a real browser permission prompt (*Allow this time*, then a new tab; a dismissed prompt on Update), and the button on a widget with its header hidden or at the smallest size; only tests with fakes, and the built site in the desktop app's browser pane with a faked position | this commit, 2026-12-23 | the owner's next use of the weather widget | not yet |
| The updated `node-html-parser` (9.0.22) on real bookmark files, feeds and calendar descriptions, and the provider check with real accounts for 0.2.0-alpha.14; only tests and a made-up bookmark file | this commit, 2026-12-23 | the next `portly update` and use of those widgets | not yet |
| The vite development server (`npm run dev`) on vite 8.4.4 | this commit, 2026-12-23 | the next time it is used | not yet |
| The connect page's list of known main PCs between two real PCs: **Answering** against the real main PC, **Link for another PC** copied from Settings → Devices in a real browser and opened on a second PC, then connecting from it; only tests with fakes ran, and the list was seen in a local build with made-up addresses | connect page hub list, 2026-12-31 | the owner, after the next release and Pages publish | not yet |

## Before this plan

Portly started as a snapshot of Homebase with fresh history. The full account is in the archived roadmap.

## Phases

### Phase 1 — Baseline and a truthful public surface

**Status:** ✅

**Goal:** Main, the public pages and the known issues are current and true.

- [x] **1.1** Fast-forward to main and tidy the workspace <!-- done: 2026-10-26; ev: manual:recorded done on 2026-10-26 in the archived roadmap -->
- [x] **1.2** Land the plan in ROADMAP, CLAUDE.md and SETUP <!-- done: 2026-10-21; ev: commit:ffea286 -->
- [x] **1.3** Republish the Pages site <!-- done: 2026-10-21; ev: manual:recorded done on 2026-10-21 in the archived roadmap -->
- [x] **1.4** Register the Pages origin as a redirect in Azure <!-- done: 2026-10-25; ev: manual:recorded done on 2026-10-25 in the archived roadmap -->
- [x] **1.5** Make the privacy and terms pages true for Portly <!-- done: 2026-10-21; ev: file:site/privacy.html -->
- [x] **1.6** Republish the consent pages <!-- done: 2026-10-21; ev: manual:recorded done on 2026-10-21 in the archived roadmap -->
- [x] **1.7** Clear advisories and pin the Node.js major <!-- done: 2026-10-21; ev: release:v0.2.0-alpha.1 -->
- [x] **1.8** Harden publish-static.ps1 and portly update <!-- done: 2026-10-21; ev: release:v0.2.0-alpha.1 -->
- [x] **1.9** Fix the TimeoutOverflowWarning <!-- done: 2026-10-21; ev: release:v0.2.0-alpha.1 -->
- [x] **1.10** Fix contract and docs drift and the shortcut help <!-- done: 2026-10-21; ev: release:v0.2.0-alpha.1 -->
- [x] **1.11** setup.ps1 installs the pinned Node.js major <!-- done: 2026-10-21; ev: release:v0.2.0-alpha.1 -->

### Phase 2 — Prove what is built on this PC

**Status:** ✅

**Goal:** Behaviour that only fakes had exercised has been run with real accounts and browsers.

- [x] **2.1** Outlook.com on the published site with a real account <!-- done: 2026-10-26; ev: manual:recorded done on 2026-10-26 in the archived roadmap -->
- [x] **2.2** Real Google and Microsoft sign-ins on the installed server <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **2.3** Hybrid pairing and hidden tabs in a real browser <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **2.4** Real-browser UI and appearance sweep <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **2.5** Production builds without CSP violations <!-- done: 2026-10-25; ev: file:docs/ARCHITECTURE.md -->
- [x] **2.6** Yahoo calendar and mail with an app password <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **2.7** Provider-drift sweep and re-date of the provider notes <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->

### Phase 3 — Every PC on Portly and Homebase retired

**Status:** 🚧

**Goal:** Every PC uses the main PC through Portly and nothing runs Homebase.

- [x] **3.1** Rehearse the switch-over with a real DPAPI key <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **3.2** Per-PC checklist page <!-- done: 2026-10-29; ev: file:docs/setup/other-pcs.md -->
- [ ] **3.3** Connect the first other PC
- [ ] **3.4** Connect the remaining PCs
- [x] **3.5** Document browser-side data with -NoHomebaseCopy (later removed with the migration code) <!-- done: 2026-11-04; ev: release:v0.2.0-alpha.6 -->
- [x] **3.6** Archive the Homebase repository <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **3.7** Remove the migration code <!-- done: 2026-11-04; ev: release:v0.2.0-alpha.6 -->

### Phase 4 — Release rehearsal in private

**Status:** ✅

**Goal:** Build, install, failed update and uninstall work before anything is public.

- [x] **4.1** Build with the pinned runtime download <!-- done: 2026-10-25; ev: manual:recorded done on 2026-10-25 in the archived roadmap -->
- [x] **4.2** Run the release workflow with publish off <!-- done: 2026-10-26; ev: manual:recorded done on 2026-10-26 in the archived roadmap -->
- [x] **4.3** Install and fail an update and uninstall on a fresh Windows account <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **4.4** Newcomer read of README and SETUP <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **4.5** Release notes from the CHANGELOG <!-- done: 2026-10-25; ev: release:v0.2.0-alpha.1 -->
- [x] **4.6** Write the extension-store and ID policy <!-- done: 2026-10-25; ev: file:docs/setup/releases.md -->
- [x] **4.7** Scan the full history before going public <!-- done: 2026-10-25; ev: manual:recorded done on 2026-10-25 in the archived roadmap -->

### Phase 5 — Go public and publish 0.2.0-alpha.1

**Status:** ✅

**Goal:** The repository is public and the first release installs from the internet.

- [x] **5.1** Make the repository public <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **5.2** Install the release candidate on a clean account <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **5.3** Publish 0.2.0-alpha.1 <!-- done: 2026-10-28; ev: release:v0.2.0-alpha.1 -->
- [x] **5.4** Republish the Pages site at the released commit <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **5.5** One-line installer from the internet on a clean account <!-- done: 2026-10-28; ev: manual:recorded done on 2026-10-28 in the archived roadmap -->
- [x] **5.6** Portly name on the consent screens <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **5.7** Close the loop on docs and statuses <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->

### Phase 6 — Launch pad sync

**Status:** ✅

**Goal:** The launch pad syncs between browsers through OneDrive or a private GitHub repository.

- [x] **6.1** Remember the scopes each sign-in asked for <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.2** Sync design decisions and the launchpadSync contract <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.3** Bookmarks groundwork for sync <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.4** Sync file format and merge <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.5** OneDrive client and sync engine <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.6** Accounts and interface for sync <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.7** Sync docs and republish and two-browser test <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.8** Release 0.2.0-alpha.2 <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.9** GitHub gist sync store (replaced by the private repository store) <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.10** GitHub private repository as the sync store <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.11** Hook the GitHub store into the sync engine <!-- done: 2026-10-29; ev: release:v0.2.0-alpha.2 -->
- [x] **6.12** Four parked fixes released as 0.2.0-alpha.3 <!-- done: 2026-10-30; ev: release:v0.2.0-alpha.3 -->

### Phase 7 — Multi-PC

**Status:** 🚧

**Goal:** One server on the main PC serves every PC and browser.

- [x] **7.1** Server side of the remote address <!-- done: 2026-10-21; ev: commit:2f3c647 -->
- [x] **7.2** Web side of the connect screen <!-- done: 2026-10-21; ev: file:docs/design/multi-pc.md -->
- [x] **7.3** Docs and scripts for other PCs <!-- done: 2026-10-21; ev: file:docs/setup/other-pcs.md -->
- [x] **7.4** Run the connect flow in a real browser <!-- done: 2026-10-21; ev: manual:recorded done on 2026-10-21 in the archived roadmap -->
- [x] **7.5** Real check with a second PC <!-- done: 2026-10-29; ev: manual:recorded done on 2026-10-29 in the archived roadmap -->
- [x] **7.6** One address for every PC <!-- done: 2026-10-30; ev: release:v0.2.0-alpha.4 -->
- [x] **7.7** Update button in Settings <!-- done: 2026-11-05; ev: release:v0.2.0-alpha.8 -->
- [x] **7.8** Pages site at /portly/ and two install steps <!-- done: 2026-11-16; ev: release:v0.2.0-alpha.9 -->
- [ ] **7.9** Retire the New Tab extension
- [x] **7.10** One sign-in and the same Portly in every browser <!-- done: 2026-12-11; ev: file:docs/ARCHITECTURE.md -->

### Phase 8 — More widgets

**Status:** 🚧

**Goal:** Music and GitHub widgets work with real accounts.

- [x] **8.1** Spotify remote <!-- done: 2026-11-05; ev: release:v0.2.0-alpha.7 -->
- [ ] **8.2** Music search and playlists
- [x] **8.3** Music on the browser-only site <!-- done: 2026-11-05; ev: release:v0.2.0-alpha.8 -->
- [ ] **8.4** A second music provider
- [ ] **8.5** Pocket Casts playback reported from the phone (needs a helper app)
- [x] **8.6** GitHub status board widget <!-- done: 2026-11-05; ev: release:v0.2.0-alpha.8 -->

## Parked ideas

- GitHub board: Real Fetch, Pull and Push inside Portly
- GitHub board: GitHub-side actions
- GitHub board: CI results through the Actions API
- The New Tab extension asks for the server address on another PC
- A better Microsoft sign-in
- Several Windows accounts on one PC, each with its own Portly server
- Terms and privacy addresses on the Microsoft registration
- Save the current page from a toolbar menu
- A second icon source on the browser-only site
- Tell the user when a browser's Homebase copy gives up
- Portly on PCs without Tailscale (Cloudflare Tunnel with Cloudflare Access)
- First-run checklist in the app
- Default Google and Microsoft sign-in apps
- Extension in the Chrome Web Store (unlisted) and Edge Add-ons
- CalDAV writes
- Custom domain or separate account for the Pages site
- The published release on a secondary PC
- Portly on a PC joining the launch pad sync
- Sharing-violation holder during updates (8f5fe93)
- Runtime warnings hidden by `--no-warnings`, and Node type stripping
- Comparing live provider responses with the fields each mapper reads
- Browser-side `-NoHomebaseCopy` opt-out marker
- Fantasy sports widget, automatic profile switching, per-profile themes, sending mail
- Proton Mail; Microsoft work or school accounts
- Vault key rotation
- Scrollbar space reservation
- Brand: animated mark without its tile, animated lockup, brighter beam where it crosses the tower
- An SVG background with blur above 0 looks a little softer than intended
- Firefox and Safari as supported browsers for the browser-only build
- DPAPI fallback (pwsh 7 or a native binding) and a PC whose policy blocks programs in `%LOCALAPPDATA%`
- Automating the CSP-violation check with a browser driver
- IMAP worker isolation against a real hostile or slow server; IMAP snippets; series edits; the fixed calendar sync window
- Code-signed release packages
- `static-pages.yml` deploy-key route
- Widget definition-of-done tests (minW x minH, stale indicator, Retry, keyboard) for Sports, Feeds, Search and Launch pad
- App-level skip link and forced-colors / prefers-contrast rules
- vitest speed-up (pool vmThreads or isolate false); `check-release.ps1` downloading the runtime in every CI run; a manual live-smoke script for providers
- A *Combine both* first-sync option matching by group name and URL
- How the installer looks in the terminal
- ARCHITECTURE sections 14 and 15
