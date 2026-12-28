# The `portly` command on other PCs

Status: built 2026-12-27; a second PC has not tried it (docs/ROADMAP.md). Date: 2026-12-27.

## Intent

The `portly` command only does anything useful on the main PC, because every command acts on the
machine it is typed on. The owner wants it on any PC the main PC's Portly trusts: see that Portly
is up, handle device requests and start an update, without SSH.

## Goals

- On a connected PC: `portly status`, `portly devices [approve|deny <code>]`, `portly update`.
- Trust comes from Portly itself: the approve-on-the-main-PC flow (ARCHITECTURE section 20).
- nexus puts `portly` on PATH on any PC that has the repository cloned.

## Non-goals

- `start`, `stop` of the main PC's server, logs and diagnostics from another PC (the API can't
  start a server that is down, and logs stay as they are).
- A client that installs without a clone.
- Any change to the server, the database, the web app or the extension.
- Behaviour changes on the main PC.

## Anti-goals (a failure even if it works)

- A command typed on another PC that changes that PC's own Portly install or data when the user
  meant the main PC's.
- The device secret in output, logs, command lines or a plain file.

## Constraints

- Windows PowerShell 5.1 and PowerShell 7, `Set-StrictMode -Version 3.0`, ASCII, CRLF.
- ARCHITECTURE section 4 applies.
- The client must work against the latest released server with no server change.

## Approaches

1. **Client mode in `portly.ps1`, connected as a normal (`full`) device** (chosen). No server
   change. Each PC needs the repository cloned. The stored secret can do whatever a connected
   browser can.
2. **The same with a new limited device scope** for status, devices and update. Least privilege,
   but needs server, database and web changes and a release first.
3. **A one-file client downloaded on its own.** No clone, but a second thing to publish and keep
   in step with the server.

The owner picked 1 on 2026-12-27. **Accepted risk:** any program running as the same Windows user
can use the stored secret to call whatever a connected browser may, reading mail and starting an
update included.

**Also accepted:** update-button.md section 7 keeps the Pages site from starting an update, because
one GitHub account publishes both the site and the releases. A client run from a clone comes from
that account too. Whoever took it could publish a bad release and change the client, which would
start the update the next time it is pulled and run. That needs a pull and a command, not only a
new tab, but no click on Update. remote-update.md is otherwise unaffected: the server still only
starts its fixed updater task.

## Design

### Which PC a command talks to

A PC is **connected** when its connection file exists and it has no `Portly Server` task. Only
`portly connect` creates the file, and it refuses where the task exists. If Portly is installed
on a connected PC later, the task wins: commands are local, and `status` says the connection file
is being ignored (`disconnect` still removes it).

| Command | Connected PC | Not connected (as today, plus) |
| --- | --- | --- |
| `connect <address> [--name <label>]` | says to disconnect first | connects |
| `disconnect` | disconnects | says it is not connected |
| `status` | the main PC's Portly | local; with no local server, also says `portly connect` exists |
| `devices [approve\|deny <code>]` | the main PC's Portly | local |
| `update [--yes] [--dry-run]` | the main PC's Portly | local; in a checkout with no server task, stops and points to `connect` or `rebuild` |
| `start` | refuses: run it on the main PC | local |
| `stop`, `rebuild`, `settings`, `dev`, `release`, `help`, `-v` | local, unchanged | local |

`update --unattended` (the updater task) is always local. `--port` with `devices` is refused on a
connected PC, as are the checkout and release-install update options.

### The connection file

`%LOCALAPPDATA%\Portly-cli\connection.json` (outside the data folder, so removing an old Portly
there does not disconnect the PC): the address, the label and the device secret, the
secret encrypted with per-user DPAPI (`ConvertFrom-SecureString`, which both PowerShell editions
have). `PORTLY_DATA_DIR` does not move it. Tests override the path through a function parameter.

### Connecting

1. Accept `https://<host>[:port]` with no path, query or credentials (`http://localhost:<port>`
   too, for trying it on one PC).
2. `GET /api/health` must say `app: portly` and `remote: true`.
3. `POST /api/devices/requests {label}` (default label: `<computer name> command line`). Print the
   code and how to approve it on the main PC itself: Settings > Devices there, or
   `portly devices approve <code>`. A client approved from another connected PC works, except that
   it can't approve or deny others.
4. Poll `GET /api/devices/requests/current` every 2 seconds, with the enrollment cookie, until
   approved, denied or expired (10 minutes). Ctrl+C leaves no file.
5. Save the value of the `__Host-portly_device` cookie.

The client sends `X-Portly: 1`, no `Origin`, its own `Cookie` header (no cookie container), no
redirects, no proxy, and a `User-Agent` containing `Windows` so the request lists sensibly. The
secret is only ever sent to the saved address.

### Commands on a connected PC

- **status:** address, reachable or not, version, vault state, this device's name, update
  availability, and the number of waiting device requests. Exit 0 when reachable and connected,
  else 1.
- **devices:** the same listing and approve/deny as today, over the remote address. A CLI
  approved on the main PC may approve others; one let in by Tailscale sign-in may not (the server
  says 403, the CLI says why). This assumes `PORTLY_REMOTE_LOGIN` is unset on the main PC. With it
  set, every new connection from the owner is a sign-in one and `devices` can only list.
- **update:** `GET /api/update?refresh=1`. Explain any `availability` other than `ready`. If a
  newer version exists, ask (unless `--yes`), `POST /api/update {version}`, then poll every 2
  seconds until `done`, `failed` or `rolled-back`. Connection failures while the server restarts
  are expected; give up after 20 minutes and say to check `portly status`.
- **disconnect:** `DELETE /api/device`, then delete the file. If the main PC can't be reached,
  delete the file anyway and say to remove the device in Settings > Devices.

`401 login_required` anywhere means the device was removed or idle for 30 days: say so and point
to `portly disconnect` then `portly connect`. Never delete the file by itself.

### Files

- `scripts/lib/Remote.ps1` (new): connection file, HTTP, connect, disconnect, the remote forms of
  status, devices and update. Add it to `$ReleaseScripts` in
  `scripts/build-release.ps1`, which lists files one by one, and cover it in `check-release.ps1`.
- `scripts/portly.ps1`: the two new commands, the dispatch above, help text.
- `portly.cmd` (new, repository root): if this PC has the `Portly Server` task and
  `%LOCALAPPDATA%\Portly\bin\portly.cmd` exists, run that (so the installed `portly` behaves the
  same whichever is first on PATH); else run this checkout's `scripts\portly.ps1`.
- `nexus.repo.json` (new):

```json
{
  "nexus": 1,
  "compatible": true,
  "commands": { "portly": { "file": "portly.cmd" } }
}
```

- Docs: README, `docs/SETUP.md`, `docs/setup/other-pcs.md`, `scripts/README.md`, ARCHITECTURE
  sections 4.1, 4.2, 18 and 20 (a command-line client is now a connected device, and may start an update:
  a person types the command and confirms).

No `setup` entry: `install-cli.ps1` would repoint a release install's `portly` at the clone. It
stays a script to run by hand on a main PC that runs from a checkout.

**One change in the nexus repository:** remove `"Portly": { "setup": "scripts/install-cli.ps1" }`
from `nexus.json`. nexus keeps an old setup entry when the repo's file names none, so it would go
on being offered.

nexus reads `nexus.repo.json` from the default branch, so `portly` appears on other PCs only after
this is merged and pushed. On each: `nexus add Portly` (or `nexus pull`, then `nexus cmd sync`),
then `portly connect <address>`.

## Testing

- `check-scripts.ps1`, against its fixture server: connect (approved, denied, expired), each row
  of the dispatch table, 401, the update poll across a dropped connection, and that the secret
  appears in no output and not in clear in the file.
- `nexus compat check`.
- By hand, against a scratch server with `PORTLY_REMOTE_ORIGIN=http://localhost:<port>`.
- Not covered until done for real, to be recorded in `docs/ROADMAP.md`: a second PC over
  Tailscale, a real update started from it, and which `portly` wins on the main PC once nexus
  adds its shim.

## Left to the builder

Function names, output wording and styling (follow the existing theme helpers), and how the
fixture server is extended.
