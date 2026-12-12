# One sign-in, and the same Portly in every browser

Decided by the owner on 2026-12-09 (ROADMAP B.11). Phase 1 (Tailscale sign-in) was built the same
day and is described in ARCHITECTURE §4.1 and §20. Phase 2 was built in four steps: step 1 (shared
settings), step 2 (the read-only last view, §16) and step 3 (the old copy's export, then removal)
on 2026-12-10, step 4 (§16's rule and the guides) on 2026-12-11. Both phases were released in 0.2.0-alpha.12 on 2026-12-12.

## The problem

With Portly on one always-on main PC (2026-12-08), settings still drift between PCs and browsers:

1. **Each browser keeps a second copy of Portly.** The Pages site holds its own dataset in the
   browser (IndexedDB) beside the main PC's. When the main PC stops answering for 45 s (`GRACE_MS`,
   §16: the main PC off, asleep or restarting, or a laptop outside the tailnet), the page switches
   to that browser's own copy, which has an older layout, launch pad and settings. Changes made
   there never reach the main PC. This is the main cause.
2. **Some settings live in each browser even when it is connected** (localStorage):
   `portly:frosted-glass`, `portly:wikipedia-suggestions-instead`, `portly:weather:device-location`
   and the notes drafts (`portly:notes-draft:*`).
3. **Every browser is its own device.** Each browser profile and the phone types the main PC's
   address and is approved on the main PC. One left unused for 30 days expires and falls back to
   its own copy (point 1).
4. **Launch pad sync (OneDrive or GitHub) syncs only the browsers' own copies**, never the main
   PC's, so a connected browser and a fallen-back one show different launch pads.

## Decisions

1. **Your Tailscale sign-in is the Portly sign-in (phase 1).** Tailscale Serve adds
   `Tailscale-User-Login` to every request it forwards, and B.5 showed that it replaces a forged
   copy, from this PC and from another device alike. With a new opt-in setting
   `PORTLY_REMOTE_LOGIN=<you>@example.com`, a connect request on the remote port whose header equals
   that login is approved by itself. The browser still becomes a device in Settings -> Devices, which
   can be removed as today. Without the setting, or when the header is missing (requests from tagged
   Tailscale devices carry none) or different, approval works as today.
2. **The main PC is the only store for a connected or paired browser (phase 2).** Such a page never
   switches to the browser's own dataset. When the main PC is away, it shows the last view it saw
   (the query cache already keeps one), read-only, with "Your main PC isn't answering" and Check
   again (built 2026-12-10: after the 45 s grace the page is *away*; reads keep waiting, so the
   last view stays, and a change fails at once with that message). A server that refuses this
   browser, speaks another API version or is blocked by the browser still switches it to its own
   copy, since those need the user to act; step 3 removes that copy for connected browsers. Of the per-browser settings in problem 2, frosted glass and the weather location become
   settings every browser shares, each with an override for one PC (below; built 2026-12-10). The
   other two stay in the browser: Wikipedia suggestions only matter while a page has no Portly to
   ask, which a connected page never is, and a notes draft is a safety copy of unsaved typing that
   must survive the main PC being away. A browser that has never been connected or paired keeps
   working on its own copy as today, launch pad sync included.
   **The weather location** (the owner's answer of 2026-12-09): the default location (set in a
   weather widget's settings) is shared, so every browser follows it. It is either a place or a new
   choice, *Every PC uses its own location by default*; with that one, every browser uses its own
   position (the remembered position, `portly:weather:device-location`, stays a per-browser cache,
   not a setting). A new optional setting, *On this PC*, overrides the default for one PC with a
   place or its own position, for a laptop that travels. Portly knows browsers, not PCs, and an override is about the PC the browser
   runs on, so it is kept in the browser (`portly:weather:this-pc`): two browsers on one PC each set
   it once. A widget's own location still wins over both. **Frosted glass** (agreed 2026-12-10) works
   the same way: `general.frostedGlass` for every PC, and *Frosted glass on this PC* (on or off)
   kept in the browser, because what it costs depends on the PC's graphics.
3. **Not now:**
   - a Portly passkey (stays the later second factor in B.6);
   - signing in with Google, Microsoft or GitHub (an outside company would decide who gets in, and
     it goes against "no Portly account, no cloud service");
   - Cloudflare Tunnel with Cloudflare Access, for PCs that can't run Tailscale (parked in the
     ROADMAP with the reasons, "Portly on PCs without Tailscale").

## Options weighed (2026-12-09)

| Option | Fixes | Cost | Why chosen or not |
| --- | --- | --- | --- |
| A. The main PC as the only store | The drift itself | M | Chosen (phase 2) |
| B. A Portly passkey | One sign-in per browser; a second lock for a stolen laptop | M-L | Later (B.6). Needs a WebAuthn library or hand-written COSE code, and a passkey is bound to a domain: `<user>.github.io` is shared by every project site there |
| C1. Tailscale identity | No approval step for your own devices | S | Chosen (phase 1) |
| C2. Google, Microsoft or GitHub sign-in | The same as C1 | L | No: an outside company decides who gets in |
| D. Cloudflare Tunnel plus Access | One sign-in from any browser, including PCs that can't run Tailscale | L | Parked: Portly on the public internet with one gate; Cloudflare sees the traffic in clear; no Pages site for those PCs |

## Security (§4 stays binding)

- Phase 1: the header is read only on the remote port and only when `PORTLY_REMOTE_LOGIN` is set.
  The main port still refuses any `Tailscale-User-*` header (`proxied_local_host`). The remote port
  listens on loopback only, so another device reaches it only through Serve, which writes the real
  header. A process on the main PC can reach the remote port and send the header itself, but §4.1
  already trusts local processes.
- What changes is that no person approves any more. Another site open in your browser can't
  enroll: the connect routes need `X-Portly: 1`, whose preflight the remote port answers only for
  the Pages origin, and the enrollment secret comes back in a body only that origin can read. But
  a script on the Pages origin (the accepted shared-origin risk of §4.1) in a browser on one of
  your tailnet devices could now get itself a device without a click on the main PC. Mitigation
  built in phase 1: Settings -> Devices marks each device approved this way ("Signed in with
  Tailscale", with when it connected and was last used). A toast on the main PC naming each new one
  was considered and not built: the main PC's page has no app-wide poll of the devices list today.
- The setting is opt-in because another reverse proxy may pass a forged header through. The setup
  guide says so, and `setup.ps1 -RemoteLogin` refuses to set it without the remote address.
- A stolen laptop still signed in to Tailscale gets in until it is removed in the Tailscale admin
  console or in Settings -> Devices; Tailscale's key expiry bounds it. §4.1 says so.
- Phase 2 adds no new way in. The cached view is already stored in the browser today.

## What it breaks

- Phase 2: editing while the main PC is away. A laptop outside the tailnet shows the last view and
  can't change it. The two-dataset rule of §16 changes for connected and paired browsers, so the
  grace and switch logic, its tests and `docs/setup/pages-local-server.md` are rewritten.
- A connected browser's own old copy goes (the owner's answer of 2026-12-09). Settings offers an
  export of it once (a file to download); after the download, or when the user chooses to skip it,
  the browser's own dataset is deleted, never before. Its launch pad sync stops with it. Built
  2026-12-10 for every server-backend page (paired or connected): a card first in Settings ->
  Import & export, *Download and remove* or *Remove without downloading* (ARCHITECTURE §16).

## Open questions for the owner (before phase 2)

None: both were answered on 2026-12-09 (the weather location under Decisions, the old copy under
What it breaks).

## Phases

1. **Tailscale sign-in** (S; built 2026-12-09): the setting, the auto-approval on the remote port,
   the "Signed in with Tailscale" marker, `status.ps1`'s "Tailscale login" line, tests with
   `testRequest()` (a matching login in any case, and a missing, empty, different, look-alike or
   doubled header; the Pages site; the setting unset; this PC's own page), `setup.ps1 -RemoteLogin`
   with `-DryRun`, §4.1, §20, `docs/setup/other-pcs.md`. Real check, not yet run: a new browser on
   another PC gets in with no approval, and one on a tagged device still waits for approval.
2. **The main PC as the only store** (M): no switch to the browser's dataset for a connected or
   paired page; the read-only last view; the per-browser settings moved to the server; the shared
   weather default with *This device's location* and the per-PC override; the export, then removal,
   of a connected browser's own copy; §16 and the guides rewritten. Real check: the main PC
   stopped while another PC's page is open shows the last view and comes back by itself when it
   returns.
