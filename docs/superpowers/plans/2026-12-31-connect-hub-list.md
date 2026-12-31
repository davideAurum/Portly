# Connect hub list Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Executed natively.

**Goal:** The Connect page lists known main PCs, and Settings -> Devices gives a link that hands
the address to a new PC.

**Architecture:** A small storage and link module (`web/src/localServer/hubs.ts`) used by the
connect page and the Devices settings. No server or extension change.

**Tech Stack:** React 19, TypeScript, vitest, Testing Library.

**Spec:** [docs/design/connect-hub-list.md](../../design/connect-hub-list.md)

## Global Constraints

- At most 5 remembered addresses, newest first; only values `parseRemoteServerAddress` returns.
- A link's address is not contacted until Connect is pressed.
- No new dependency. Fixtures use `desk.tail1234.ts.net`-style names.

## Review Focus

- A corrupted or hand-edited stored list: bad entries are dropped, the page still renders (Task 1).
- A link with a non-`.ts.net` or malformed `hub`: ignored (Tasks 1, 2).
- A link opened in a tab already on the connect page: the row appears (Task 2).
- Forgetting the address that came from the old single key: it stays forgotten (Task 1).
- Storage blocked: the page works as before, typing only (Task 1).

## Tasks

### Task 1: `hubs.ts`
Create `web/src/localServer/hubs.ts` and `hubs.test.ts`; modify `remote.ts` to call `rememberHub`.
Produces: `readHubs(storage, base?): string[]`, `rememberHub(storage, origin, base?): void`,
`forgetHub(storage, origin, base?): void`, `hubFromHash(hash): string | null`,
`hubLink(pagesUrl, remoteOrigin): string | null`, `hubsKey(base?): string`.
- [ ] Failing tests, then code, then pass.

### Task 2: connect page
Modify `web/src/app/RemoteConnectPage.tsx`, `PairPage.module.css`, `RemoteConnectPage.test.tsx`.
- [ ] Failing tests (rows with status, Connect, Forget, link row not contacted), then code, pass.

### Task 3: Devices link
Modify `web/src/settings/sections/Devices.tsx` and its test: a "Link for another PC" copy field
under the address when the Pages address is known (from the page itself on the Pages site, else
from the pairings list, which only the main PC may ask).
- [ ] Failing test, then code, pass.

### Task 4: docs and checks
`docs/setup/other-pcs.md`, `docs/ARCHITECTURE.md` section 20, `web/src/static/README.md`,
`docs/ROADMAP.md` not-tested row at commit time.
- [ ] `npm run typecheck`, `npm test`, `npm run build`, `npm run build:static`; look at the page
  in a browser.
