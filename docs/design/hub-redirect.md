# Client PCs go to the hub by themselves

Status: built, 2026-12-31; not yet tried between real PCs. Builds on [multi-pc.md](multi-pc.md).

## Intent

Opening Portly on any of the owner's PCs ends up connected to the main PC with no clicks, also
after the browser's data was cleared. A login and a saved address live in the browser and go with
its data, so neither may be required.

## How it works

1. **The address comes with the site.** A build setting, `PORTLY_STATIC_HUB`
   (`https://<pc>.<tailnet>.ts.net`), given when the Pages site is published
   (`publish-static.ps1 -Hub`, remembered as the user variable `PORTLY_PUBLISH_HUB` so a later
   publish keeps it and other builds do not; an input of `static-pages.yml`). Never committed. Without it the site behaves as today.
2. **The page checks and goes.** Before the first render the site asks the hub's health. If it
   answers as a compatible Portly and takes the request as another PC's, the browser goes to the
   hub's own address. Otherwise the site loads as usual, after at most 3 seconds.
3. **The hub signs the PC in.** With Tailscale sign-in on (`PORTLY_REMOTE_LOGIN`), the name
   suggestion also says that this sender will be approved, and the hub's connect screen asks by
   itself, once per tab, under that name.

## When it does not redirect

- The address has `?stay`. This is remembered in the browser until **Go to the main PC** is chosen.
- Any route but the dashboard (`#/connect`, `#/settings/...`, pairing).
- A browser already paired or connected on this site.
- A framed page, or a main PC's own page or New Tab opening the site (they add `?stay`).
- A browser that was disconnected on this site.

Not covered: a browser on the main PC that opens the site by hand, is not paired and never came
through the main PC's own page or New Tab is sent to the Tailscale address and connects as another PC.

A deliberate **Disconnect this PC** stops the automatic sign-in in that browser, until the person
chooses to connect again.

## What this costs

- The published site names the main PC. Outsiders cannot reach it, and Tailscale's HTTPS
  certificates already list the name in public certificate logs. This replaces the earlier
  decision in multi-pc.md that the address is never built in.
- With Tailscale sign-in, every device signed in to Tailscale as the owner gets in without
  approval, and **Remove** does not keep such a device out.
- The browser may ask once for permission to reach devices on the network.
- The copy of Portly kept in a client's browser is reachable only with `?stay`.
- Each wipe adds a new entry under Connected PCs; unused ones expire after 30 days.

## Approaches

1. **Redirect to the hub (picked).** The login is the hub's own cookie; the least to go wrong.
2. **Connect the Pages site in place.** One address everywhere, but the login and cross-site
   requests stay on the public origin.
3. **Bookmark the hub.** No code, but one click remains and each PC is set up by hand.

## Rollout

Needs a Portly release on the main PC, a Pages publish with `-Hub`, and `PORTLY_REMOTE_LOGIN` set
on the main PC, which the owner does or approves.

## Tests

The redirect decision (each case above), the publish setting, the suggestion with a matching,
other and missing login, the automatic request and its stop after Disconnect.
