# `portly` on Other PCs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `portly status`, `portly devices` and `portly update` work from any PC that the main PC's Portly has approved.

**Architecture:** A new `scripts/lib/Remote.ps1` makes `portly` a connected `full` device (ARCHITECTURE section 20) that talks to the main PC's remote address with the device cookie. `portly.ps1` decides per command whether to act locally or on the main PC. nexus puts it on PATH through a new `nexus.repo.json`. No server, web or extension change.

**Tech Stack:** Windows PowerShell 5.1 and PowerShell 7, `System.Net.Http`, per-user DPAPI, the Node fixture `scripts/tests/health-fixture.mjs`.

**Spec:** [docs/design/cli-other-pcs.md](../../design/cli-other-pcs.md)

## Global Constraints

- ASCII only, CRLF for `.ps1`/`.cmd`, `Set-StrictMode -Version 3.0` clean in both PowerShell editions.
- Helpers use the `Pt` prefix. A function returning `return , $array` is assigned, never wrapped in `@(...)`.
- No change under `server/`, `shared/`, `web/`, `extension/`.
- The device secret never appears in output, logs, a command line or a plain file; it is sent only to the saved address.
- Requests: `X-Portly: 1`, no `Origin`, own `Cookie` header (no cookie container), no redirects, no proxy, `User-Agent: Portly-CLI (Windows)`.
- Connection file: `$env:LOCALAPPDATA\Portly-cli\connection.json` (read from the variable, so checks can point it elsewhere).
- Examples use `https://<pc>.<tailnet>.ts.net`; test names are fictional.
- Commit messages follow CLAUDE.md (summary, effect, `- file: change` bullets, `Docs:` line, what was and was not tested) and end with the session's attribution line.
- No child run of a check may depend on whether this PC has the `Portly Server` task, and none may run `start`.
- Task commits are working commits on a branch: the branch lands on `main` as one squashed commit that meets CLAUDE.md (docs, ROADMAP rows, the full CI set).
- Work on a branch, not `main`. No push, merge or release without the owner's yes.
- Run checks from the Bash tool:
  `powershell -NoProfile -ExecutionPolicy Bypass -File ./scripts/check-scripts.ps1 -SkipChildRuns` per task (below: **check**), and the full run without the switch in Task 5. Never two at once.

## Review Focus

- Address with a trailing slash is accepted; one without `https://` is refused with an example (Task 1).
- A connection file that is corrupt or was written by another Windows user: say to connect again, exit 1, leave the file; `disconnect` removes it (Tasks 1, 2).
- The proxy answers but Portly is down (502): "not reachable (HTTP 502)", nothing saved (Task 2).
- The address reaches the main port (`remote: false`): refuse and name `tailscale serve --bg 5758` (Task 2).
- `portly update` with redirected input and no `--yes`: refuse and say to pass `--yes`, never wait on a prompt (Task 3).

---

### Task 1: Address, connection file and HTTP

**Files:**
- Create: `scripts/lib/Remote.ps1`
- Modify: `scripts/build-release.ps1:59-60` (add `'lib\Remote.ps1'` to `$ReleaseScripts`)
- Modify: `scripts/check-release.ps1` (near line 214)
- Test: `scripts/check-scripts.ps1` (new section "portly on another PC"), `scripts/tests/health-fixture.mjs`

**Interfaces:**
- Consumes: `Get-PtProperty` from `lib/Common.ps1`.
- Produces:
  - `ConvertTo-PtRemoteAddress([string]$Text)` -> `'https://host[:port]'` or `$null`
  - `Get-PtConnectionPath` -> string
  - `Save-PtConnection -Path -Address -Label -Secret` (all strings, mandatory)
  - `Read-PtConnection -Path` -> `$null` (no file) or `{ Address; Label; Secret; Problem }`; `Problem` is a string and `Secret` `$null` when unreadable
  - `Remove-PtConnection -Path`
  - `Invoke-PtRemoteApi -Address -Method GET|POST|DELETE -Path [-Cookie 'name=value'] [-Body json] [-TimeoutSeconds 15]` -> `{ Status; Json; SetCookies }`; `Status` 0 when nothing answered, never throws on HTTP status
  - `Get-PtCookieValue -SetCookies -Name` -> value or `$null`

- [ ] **Step 1: Add the `remote` fixture server** to `health-fixture.mjs`, printed in `ports` like the others. It requires `x-portly: 1` (else 403), refuses a request with an `origin` header (403), and serves:
  - `GET /api/health` -> `{ok:true, app:'portly', version:'9.9.9-fixture', vault:'ready', remote:true}`
  - `POST /api/devices/requests` -> 201 `{id:'req-9', code:'ABC-234', expiresAt}` with `Set-Cookie: __Host-portly_enroll=enroll-<label>; Secure; HttpOnly; Path=/`
  - `GET /api/devices/requests/current` -> by the cookie's label: contains `deny` -> `{status:'denied'}`, contains `expire` -> `{status:'expired'}`, else `{status:'approved'}` with `Set-Cookie: __Host-portly_device=fixture-secret-123; ...`
  - with cookie `__Host-portly_device=fixture-secret-123` (else 401 `{error:{code:'login_required'}}`): `GET /api/device`, `GET /api/devices` (as the `devices` server, plus approve/deny), `DELETE /api/device` -> 204, `GET /api/update`, `POST /api/update`.
  - `GET /api/update` answers `availability:'ready', installed:'1.0.0', latest:'1.1.0', updateAvailable:true`. After a POST, the next GET destroys the socket once, then answers `run.state:'done'`.
  - A second server `mainPort` answers health with `remote:false`; a third `badGateway` answers 502 to everything.

  The `update` bodies follow `shared/src/update.ts` (`UpdateStatusResponse`, `UpdateRun` with every field) and the device bodies `shared/src/devices.ts`.

- [ ] **Step 2: Write the failing checks** (dot-source `lib\Remote.ps1`; files under `$workDir`). The in-process checks run only in the engine running the script, so also add a probe run once under each of `$engines` (as `Invoke-HashProbe` does) that saves and reads a connection and requests health:
  - `ConvertTo-PtRemoteAddress`: `https://pc.example.ts.net/` -> `https://pc.example.ts.net`; `HTTPS://PC.example.ts.net:8443` -> lower-cased with port; `http://localhost:5758` accepted; `$null` for `pc.example.ts.net`, `http://pc.example.ts.net`, `https://u:p@pc.example.ts.net`, `https://pc.example.ts.net/x`, `https://pc.example.ts.net?q=1`, `''`.
  - Save then Read returns the same address, label and secret; the file's bytes do not contain the secret.
  - Read of a missing file is `$null`; of `{` or of a file whose secret field is `00ff` has a non-empty `Problem` and `$null` `Secret`, and the file still exists.
  - `Invoke-PtRemoteApi` to `remote` health is 200; to a free port is status 0; to `badGateway` is 502.

- [ ] **Step 3: Run check.** Expected: FAIL (`Remote.ps1` not found).

- [ ] **Step 4: Implement** the functions above. Encrypt with `ConvertTo-SecureString -AsPlainText -Force | ConvertFrom-SecureString`; decrypt through `[System.Net.NetworkCredential]::new('', $secure).Password`. Write the file through a temporary file and `Move-Item -Force`. HTTP follows `Invoke-PtLocalApi` (`portly.ps1:441`) with `UseCookies = $false`; POST sends `{}` when no body. Check that the SecureString cmdlets load in Windows PowerShell started from PowerShell 7 (see `Get-PtWindowsModulePath`).

- [ ] **Step 5: Ship it in releases.** Add the list entry; in `check-release.ps1` assert `app\scripts\lib\Remote.ps1` exists.

- [ ] **Step 6: Run check** (expected: all ok) and commit `CLI: connection file and requests for another PC's Portly`.

---

### Task 2: `connect` and `disconnect`

**Files:**
- Modify: `scripts/lib/Remote.ps1`
- Test: `scripts/check-scripts.ps1`

**Interfaces:**
- Consumes: Task 1; `Write-PtOk/Info/Failure` from `Common.ps1`.
- Produces:
  - `Invoke-PtConnect -Options [string[]] -Path [string] [-HasTask] [-PollSeconds 2]` -> exit code
  - `Invoke-PtDisconnect -Options [string[]] -Path [string]` -> exit code

- [ ] **Step 1: Write the failing checks** (against `remote`, `-PollSeconds 0`):
  - `@($address)` returns 0, prints `ABC-234` and `portly devices approve`, saves a connection with the default label `"$env:COMPUTERNAME command line"`, and no output line contains `fixture-secret-123`.
  - `@($address,'--name','deny me')` returns 1, "denied", no file; `'expire me'` returns 1, "expired", no file.
  - With `-HasTask`: 1, message says this PC runs Portly, nothing requested.
  - With a file present: 1, "disconnect first".
  - `mainPort` address: 1, message contains `tailscale serve --bg 5758`; `badGateway`: 1, `HTTP 502`; neither leaves a file.
  - No address, two addresses, unknown option, bad address: 2.
  - Disconnect: with a file returns 0 and removes it; with no file 0, "not connected"; with the address pointed at a free port returns 0, removes it, and says to remove the device in Settings > Devices; with a corrupt file removes it.

- [ ] **Step 2: Run check.** Expected: FAIL.

- [ ] **Step 3: Implement** the flow of the spec section "Connecting": health must be 200 with `app = portly` and `remote = true`; poll until the status is not `pending` or the request's `expiresAt` passes; a 429 on the request says too many are waiting. Write the file only after the device cookie arrived.

- [ ] **Step 4: Run check** (all ok). Then try the real gate early: a scratch server (settings as in Task 5 Step 5), `Invoke-PtConnect` in the background with a scratch connection path, approve with `portly devices approve <code> --port <port>`, then disconnect. Stop the server. Commit `CLI: portly connect and disconnect`.

---

### Task 3: `status`, `devices` and `update` on the main PC

**Files:**
- Modify: `scripts/lib/Remote.ps1`, `scripts/portly.ps1:487-573` (`Invoke-PtDevices`)
- Test: `scripts/check-scripts.ps1`

**Interfaces:**
- Consumes: Tasks 1-2.
- Produces:
  - `Invoke-PtRemoteStatus -Connection -Options` -> exit code
  - `Invoke-PtRemoteUpdate -Connection -Options [-PollSeconds 2] [-TimeoutSeconds 1200] [-CanPrompt [bool](Test-PtCanPrompt)]` -> exit code
  - `Invoke-PtDevices -Options [-Connection]` (existing; without `-Connection` unchanged)
  - `Write-PtRemoteFailure -Response -Address` (shared wording for status 0, 401 and other codes)

- [ ] **Step 1: Write the failing checks** with a saved fixture connection:
  - status returns 0 and prints the address, `9.9.9-fixture`, `ready`, the device name, `1.1.0` and the count of waiting requests; `--full` returns 2; a free-port address returns 1 "not reachable"; a wrong secret returns 1 and names `portly disconnect` then `portly connect`, and the file still exists.
  - devices lists `K7Q-4MP`; `approve k7q4mp` returns 0; `--port 5757` with a connection returns 2. All existing `portly devices` checks still pass.
  - update `--dry-run` returns 0, prints `1.1.0`, sends no POST; `--yes` returns 0 after the dropped connection and says done; no `--yes` with `-CanPrompt $false` returns 1 naming `--yes`; `--version 1.0.0` returns 2.

- [ ] **Step 2: Run check.** Expected: FAIL.

- [ ] **Step 3: Implement.**
  - status: `GET /api/health`, then `/api/device`, `/api/update`, `/api/devices`; exit 0 only when reachable and connected.
  - devices: when `-Connection` is given, use `Invoke-PtRemoteApi` with the device cookie; a 403 on approve or deny says only the main PC, or a PC approved on it, can decide.
  - update: `GET /api/update?refresh=1`; explain `checkout`, `unsupervised`, `no-task` and `checkFailed`; `POST /api/update {version}`; poll until the run with that id is `done` (0), `failed` or `rolled-back` (1, with `code`). Status 0 and 5xx during polling are expected. Also count it done when `installed` equals the target. On timeout say to check `portly status`.

- [ ] **Step 4: Run check** (all ok) and commit `CLI: status, devices and update against the main PC`.

---

### Task 4: Which PC each command talks to

**Files:**
- Modify: `scripts/portly.ps1` (header help, `$PortlyCliCommands`, `Invoke-PtCli`), `scripts/check-scripts.ps1:2013-2070`, `scripts/check-release.ps1`, `scripts/README.md`

**Interfaces:**
- Consumes: Tasks 1-3.
- Produces: `Resolve-PtCliTarget -Command [string] -HasFile [bool] -HasTask [bool] -IsCheckout [bool] [-Unattended]` -> `'local' | 'remote' | 'refuse-start' | 'refuse-update'`

- [ ] **Step 1: Write the failing checks** as one table over `Resolve-PtCliTarget` (connected = `HasFile` and not `HasTask`):

| Command | HasFile | HasTask | IsCheckout | Result |
| --- | --- | --- | --- | --- |
| status, devices, update | yes | no | any | remote |
| status, devices, update | yes | yes | any | local |
| start | yes | no | any | refuse-start |
| stop, rebuild, settings, dev, release, help, version | yes | no | yes | local |
| update | no | no | yes | refuse-update |
| update | no | no | no | local |
| update | no | yes | yes | local |
| update, `-Unattended` | any | any | any | local |

  and one child run: `--help` lists `connect` and `disconnect`. `refuse-start` is pinned by the table only.

- [ ] **Step 2: Run check.** Expected: FAIL.

- [ ] **Step 3: Implement.** `portly.ps1` dot-sources `lib\Remote.ps1` after `Common.ps1`. `--update` stays the same command as `update`. Check an update's options before refusing it, so a bad or release-only option still exits 2. The `refuse-update` text names `portly connect <address>` and `portly rebuild` and exits 1. `status` adds "this connection file is ignored" when a task and a file both exist, and names `portly connect` when there is neither.

  `connect` and `disconnect` are not in the resolver: they call Task 2's functions with `Get-PtConnectionPath`, `connect` with `-HasTask` from `Get-PtTask`.

- [ ] **Step 4: Keep the existing checks independent of the PC.** Copy `lib\Remote.ps1` wherever the checks copy `portly.ps1` into a scratch checkout. Set `$env:LOCALAPPDATA` to a folder under `$workDir` around every child run of `portly.ps1` in `check-scripts.ps1` and `check-release.ps1`, restoring it in `finally`. Change the `--update --allow-dirty` pass-through checks to use `--rebuild`, since `update` in a checkout now depends on the task.

- [ ] **Step 5: Run check** (all ok), update the help header and `scripts/README.md`, commit `CLI: portly picks this PC or the main PC`.

---

### Task 5: PATH, documents and the end-to-end run

**Files:**
- Create: `portly.cmd`, `nexus.repo.json`
- Modify: `scripts/check-scripts.ps1`, `README.md`, `docs/SETUP.md`, `docs/setup/other-pcs.md`, `docs/ARCHITECTURE.md` (4.1, 4.2, 18, 20), `docs/ROADMAP.md`, `docs/design/cli-other-pcs.md` (status line)

- [ ] **Step 1: Write the failing checks:** `portly.cmd` is ASCII with CRLF; `cmd /c portly.cmd --help` exits 0 and prints `Usage: portly`; `nexus.repo.json` parses, has `commands.portly.file = portly.cmd` and no `setup`.

- [ ] **Step 2: Create both files.** `portly.cmd`: when `schtasks /query /tn "Portly Server"` succeeds and `%LOCALAPPDATA%\Portly\bin\portly.cmd` exists, run that with `%*`; else run `%~dp0scripts\portly.ps1` with Windows PowerShell (`-NoProfile -ExecutionPolicy Bypass`). Pass the exit code on. `nexus.repo.json` is the block in the spec.

- [ ] **Step 3: Run check**, then `nexus compat check`. Expected: exit 0.

- [ ] **Step 4: Write the docs.** ARCHITECTURE 4.1 records both accepted risks from the spec; 4.2 and 20 name the command-line client as a `full` device; 18 says it may start an update after a person confirms.

- [ ] **Step 5: End to end against a scratch server** (`PORTLY_PORT`, `PORTLY_DATA_DIR` scratch, `PORTLY_REMOTE_ORIGIN=http://localhost:<port+1>`, `PORTLY_PAGES_URL` cleared, scratch `LOCALAPPDATA` for the CLI only): connect, approve with `portly devices approve <code> --port <port>`, `status`, `devices`, `update --dry-run` (expect the checkout explanation), `disconnect`. Stop the server.

- [ ] **Step 6: Record what was not tried** in the ROADMAP "Checks never run for real" table: a second PC over Tailscale; a real update started from it; which `portly` wins on the main PC once nexus adds its shim.

- [ ] **Step 7: Full checks** (`npm run typecheck`, `npm test`, both builds, full `check-scripts.ps1`, `check-release.ps1`), then commit `CLI: put portly on PATH for other PCs`.

---

## After the branch (each needs the owner's yes)

1. Merge and push Portly: nexus reads `nexus.repo.json` from the default branch.
2. In the nexus repository (read its `CLAUDE.md` first), and before any `nexus add Portly`, which would offer `install-cli.ps1` while the entry exists: remove `"Portly": { "setup": "scripts/install-cli.ps1" }` from `nexus.json`, update the Portly block in `docs/migration/repo-files/plain-repos.md` to match, commit and push.
3. On each other PC: `nexus add Portly` (or `nexus pull`, `nexus cmd sync`), then `portly connect <address>`.
