# Hub redirect implementation plan

**Spec:** [docs/design/hub-redirect.md](../../design/hub-redirect.md)

1. Hub signs the PC in: the name suggestion answer says `autoApprove` (remote port, matching
   `PORTLY_REMOTE_LOGIN` only); the hub's connect screen asks once per tab; Disconnect stops it.
2. Site redirects: `web/src/app/hubRedirect.ts`, before the first render; `?stay`; the server's
   own forward to Pages adds `?stay`, so a main PC never redirects to itself that way.
3. Build and publish: `PORTLY_STATIC_HUB` (checked like a typed address, fails the build when
   bad), `publish-static.ps1 -Hub`, `static-pages.yml` input `hub`.
4. Docs, all CI checks.

Cases pinned by tests: sign-in returns (`?code`, `?oauth`, pairing) never redirect; framed never
redirects; one automatic request per tab; a dry run never writes the user variable.
