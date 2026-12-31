# Scripts

PowerShell helpers for running Portly on Windows. They work in Windows PowerShell 5.1 and
PowerShell 7. Windows blocks scripts by default, so run them like this (nothing is changed
system-wide):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\<script>.ps1 [options]
```

| Script | What it does |
| --- | --- |
| `setup.ps1` | Sets up a new PC in one go: installs Git (only when cloning) and Node.js 26 with winget when missing (`OpenJS.NodeJS.26`, or `OpenJS.NodeJS.LTS` while winget's LTS is still 26 and the 26 id does not exist yet; a PC with another Node.js major stops with *Portly needs Node.js 26, found v...*, what to do and which winget id carries 26 today), upgrades npm below 11.10, clones `-RepoUrl` into `-InstallDir` (default `%USERPROFILE%\Coding\Portly`) when not run from a checkout and continues with that checkout's copy, then `npm ci`, `npm run build`, `install-autostart.ps1` (`-Trigger`), `install-cli.ps1`, and prints the extension steps (opens the browser's extensions page, path on the clipboard). `-PagesUrl` saves your Pages site as `PORTLY_PAGES_URL` before Portly starts (`off` removes it); `-RemoteOrigin` saves the address your other PCs use as `PORTLY_REMOTE_ORIGIN` (`off` removes it, and `PORTLY_REMOTE_LOGIN` with it; [other-pcs.md](../docs/setup/other-pcs.md)); `-RemoteLogin` saves your Tailscale login as `PORTLY_REMOTE_LOGIN`, so your own Tailscale devices connect without approval (`off` removes it). Self-contained (no `lib\Common.ps1`), so it also runs as `irm <url> \| iex`. `-SkipAutostart`, `-SkipCli`, `-NoBrowser`, `-Branch`, `-DryRun`. Safe to run again. |
| `install.ps1` | Installs a **release package** (no Git, Node.js, npm or administrator rights: the package carries its own Node.js) into `-InstallDir` (default `%LOCALAPPDATA%\Programs\Portly`, program in `app\`), or updates an installed one: finds the latest release of `-ReleaseRepo` (or `-Version`, or a local `-ZipPath`), checks the package's SHA-256, unpacks and checks it, and on an update disables the task and stops the copy in `app\` (so a Portly tab cannot start it again mid-update), copies the database to `backups\`, keeps the old version in `app.previous` (each folder renamed in one step: a file in use leaves everything in place) and puts it and the database copy back if the new one doesn't start (the database the new one left stays in `backups\portly-failed-*.db`). Then `install-autostart.ps1` (with `app\runtime\node.exe`, the installed mode kept) and `install-cli.ps1`. Self-contained, so it also runs as `irm <url> \| iex`; `portly update` runs a temporary copy. `-PagesUrl`, `-Trigger`, `-Force`, `-SkipAutostart`, `-SkipCli`, `-NoBrowser`, `-DryRun`. See [docs/setup/releases.md](../docs/setup/releases.md). With `-OnlyNewer -StatusFile` (`portly --update --unattended`) it installs only a newer version and writes each stage to the status file; one install runs at a time. |
| `get-extension.ps1` | Downloads **only the new-tab extension** from the Pages site (`-SiteUrl`, default `https://davideaurum.github.io/portly/`): reads `portly-extension.json`, downloads `portly-extension.zip`, checks its SHA-256 and that it is Portly New Tab with the pinned extension key, and unpacks it into `-Destination` (default `%LOCALAPPDATA%\Programs\Portly\extension`), replacing an earlier copy there (never a folder holding anything else, nor a release install's `app\extension`). Then shows the Load unpacked steps (extensions page opened, path on the clipboard), or says to click Reload after an update. Installs no server. Self-contained, so it also runs as `irm <url> \| iex`. `-ZipPath`, `-Sha256`, `-Force`, `-NoBrowser`, `-DryRun`. |
| `build-release.ps1` | Builds the release package: `npm run build`, the server's production dependencies only, the Node.js runtime pinned in `release\node-runtime.json` (downloaded once, SHA-256 checked), the staged files (with `LICENSE` and `THIRD_PARTY_NOTICES.md`), `release.json`; writes `dist-release\portly-<version>-win-x64.zip` and `portly-release.json`. Refuses uncommitted changes unless `-AllowDirty`; `-NodeExe` puts a local node.exe in (test builds), `-SkipBuild`, `-OutDir`, `-ReleaseRepo`. |
| `check-release.ps1` | Puts a database copy back as after a failed update (`install.ps1`'s `Restore-InstDatabase`, temporary folder). Builds a test package (or takes `-ZipPath`) and checks it end to end in a temporary folder: install, the installed `portly` command and autostart dry run, starting the server from the package, "already installed", an update with its database copy and `app.previous`, an update to another extension version ending with the Reload notice, an update blocked by a file in use leaving `app\` whole, and the refusals (wrong SHA-256, missing package, bad `-PagesUrl`, foreign folder, dry run). Never touches the real task, PATH, data or install folder. Also runs unattended updates: a newer package, one that is not, a file in use, a second install, and a version that does not start, with stand-ins for the task. |
| `publish-release.ps1` | Publishes the built package and `portly-release.json` as release `v<version>` (latest, tagging the commit it was built from) of the public repository (default `davideAurum/Portly`) with the GitHub CLI. Release notes: the version's `CHANGELOG.md` section at the package's commit, printed first (`-Notes` replaces them). Refuses test builds, a private repository, a version already published and a CHANGELOG without that version. Then publishes the GitHub Pages site with `publish-static.ps1` (`-PublicRepoPath` or `PORTLY_PAGES_REPO`), so the site is the released version too; skipped with a warning when this checkout is not at the release commit or there is no Pages repository (`-SkipPages` leaves it out). `-DryRun` (the Pages step too), `-ReleaseRepo`, `-Notes`, `-PublicRepoPath`, `-SkipPages`. |
| `start.ps1` | Runs Portly in the foreground (Ctrl+C stops it). Builds `web\dist` if missing (`-Rebuild` forces a build, `-NoBuild` fails instead of building), refuses to start a second copy, `-Port` / `-DataDir` for one-off runs. |
| `install-autostart.ps1` | Registers the per-user scheduled task **Portly Server** and the native messaging host `com.portly.launcher` for Chrome and Edge. `-Trigger Browser` (default): the task has no trigger and the new-tab extension starts it through the host when the browser opens or a new tab needs it; `-Trigger Logon` (`-LogonDelaySeconds`): at sign-in. Builds `web\dist` if missing, makes Portly's copies of `node.exe` (`portly-supervisor.exe`, `portly-server.exe`, see below), starts the task and waits for `/api/health`. First validates the task's `PORTLY_*` environment with `server\src\config.ts` (the task has no visible console). `-DryRun` prints the task definition, every host file with its content and every registry value, and changes nothing (exit 1 if something must be fixed first). `-NoStart`, `-NoNativeHost`, `-ExtensionId`, `-NodePath`, `-TimeoutSeconds`. In a release install it also registers the **Portly Updater** task, which the Update button starts. |
| `uninstall-autostart.ps1` | Removes the host's registry keys (Chrome and Edge) and `%LOCALAPPDATA%\Portly\native-host` first (so no browser can restart Portly meanwhile), then stops Portly, removes the task and deletes `%LOCALAPPDATA%\Portly\node` (`-DryRun` supported). Never touches your data. |
| `status.ps1` | Two sections, health first. **Status** (`-View Status`, `portly status`), in this order: **Health**, the same state as the banner's light (`Get-PtStatusSnapshot`) with a line for each part of it: whether `/api/health` answers and its version, the vault, whether Chrome and Edge can start Portly (the native host) and other Portly servers the task did not start, on any port (development servers and Vite run from a Portly checkout; `Get-PtStrayServers`); then the task's last run and result, the last launcher request, the processes (`portly-supervisor.exe (PID 1), portly-server.exe (PID 2)`), autostart and the updater, and warnings for a missing task program or out-of-date copies of `node.exe`. **Settings** (`-View Settings`; `portly status --full` shows both sections): port, URL, checkout, data folder and logs, task mode and command, what it runs as, extension ID, host manifests, `PORTLY_PAGES_URL` / `PORTLY_PAGES_REPO`, the address for other PCs (`PORTLY_REMOTE_ORIGIN` and the remote port). Default `-View All` shows both. Covers: task state and mode, native host registration for both browsers (key, manifest, files, `allowed_origins` vs. the extension's pinned ID, `node.exe`, installed `launcher.mjs` vs. this checkout's), last launcher request, processes, health, data folder, `server.log` and `supervisor.log`; checks the configuration when Portly isn't answering. `-LogLines 30` shows the log tails. Exit code 0 = healthy. |
| `publish-static.ps1` | Builds the browser-only Portly (`npm run build:static` with `PORTLY_STATIC_BASE` = `-Base`, and `PORTLY_STATIC_HUB` = `-Hub`, remembered in `PORTLY_PUBLISH_HUB`) and publishes `web\dist-static` to a local clone of your **public** GitHub Pages repository (`-PublicRepoPath`): fetches its upstream first (a clone that is only behind it, with no local commits, is fast-forwarded; one that has diverged is refused with the exact commands to merge it, `git merge -X ours`, or to discard the local commits, and the script never merges on its own), lists and removes its tracked files (keeps `CNAME`, `README.md`, never `.git`), copies the build plus `.nojekyll` and a `.gitattributes` in (`*.ps1 -text`, `*.woff2 binary`: `install.ps1` and `setup.ps1` are committed byte for byte, CRLF endings included, whatever `core.autocrlf` the clone uses; lines of its own the file already had are kept) and stages only those, commits (skipped when unchanged) and pushes (`-NoPush` to skip, `-Message` for the text), then reminds you that GitHub Pages can serve the previous page for up to 10 minutes (`Cache-Control: max-age=600`), so hard-refresh. **It deletes everything tracked in the repository it is given: use a new, empty public repository made for the site, never one that already serves other pages, such as a `<user>.github.io` with its own pages.** Refuses a folder that is not a git repository root, a Portly checkout, a dirty working tree, a diverged clone, a repository holding anything but an earlier Portly publish (its `.gitattributes` included; unless `-ReplaceEverything`), and a `-Base` that does not match the github.com repository (`/<repo>/`, or `/` for `<user>.github.io` or a `CNAME`). `-DryRun` fetches, prints the plan, builds nothing and refuses the same things (except a fetch that fails, offline say: that stops only a real run; the dry run says so and goes on with the clone's own files). Undo a wrong publish with `git revert <publish commit>` + `git push` in that clone. See [docs/setup/static-build.md](../docs/setup/static-build.md). |
| `install-cli.ps1` | Installs the **`portly`** command for the current user: writes `portly.cmd` (PowerShell, Command Prompt) and `portly` (Git Bash) to `%LOCALAPPDATA%\Portly\bin`, both running this checkout's `portly.ps1`, and adds that folder to the user PATH (stored unexpanded). `-PublicRepoPath` also sets the `PORTLY_PAGES_REPO` user variable for `portly update`. Refuses a `.claude\worktrees` checkout; re-run after moving the checkout. `-Uninstall` removes the launchers and the PATH entry, `-DryRun` prints everything and changes nothing. |
| `portly.ps1` | What the `portly` command runs. On a connected PC (see below) `status`, `devices` and `update` act on the main PC and `start` refuses. Commands: `connect <address>` and `disconnect` (see below), `release` (a Git checkout: `build-release.ps1`, then `publish-release.ps1` with the Pages site; asks first unless `--yes`; `--dry-run`, `--skip-build`, `--skip-pages`), `status` (the default; `status.ps1 -View Status`, `--full` both sections, `--logs` the log tails), `start` (refreshes Portly's copies of `node.exe` when out of date, starts the task and waits for `/api/health`), `update` (a release install: a temporary copy of `install.ps1` against the install folder, `--version <x>`, `--force`; a Git checkout: `update.ps1`, `--allow-dirty`, `--no-publish`, `--yes`, `--skip-dependencies`; both `--dry-run`), `stop [port]` (stops the Portly processes listening on Portly's port or `port`, `--all` on every port: the task's server with its supervisor first, development servers and Vite run from a Portly checkout, never another program; `--dry-run`; `Get-PtPortlyListeners`), `dev [folder]` (`try-branch.ps1`) and `help`; `-v` prints the version. The older spellings (`--status`, `--update`, `--rebuild`, `--settings`, `--skip-publish`, `--skip-server`, ...) still work. Unknown commands and options exit with 2. `--update --unattended` is how the **Portly Updater** task runs it: only a newer version, progress in `update-status.json`, output in `logs\update.log`. In a terminal the output uses the Harbor theme ([The look](#the-look)). |
| `update.ps1` | Updates everything from this checkout in one go: missing or outdated dependencies (`package-lock.json` newer than `node_modules`): asks first, then `npm ci` (stopping the server first; piped or unattended runs install without asking), `npm run build` (`web\dist`, the local page), restarts the **Portly Server** task if it was running (so server changes take effect; Portly's copies of `node.exe` are refreshed first when the source `node.exe` was updated) and waits for `/api/health`, then runs `publish-static.ps1` for the GitHub Pages site (`-PublicRepoPath`, or the `PORTLY_PAGES_REPO` user environment variable; skipped without either). Refuses to run from a `.claude\worktrees` checkout, and refuses uncommitted changes (the message counts them) unless `-AllowDirty`, so what is built and published is always a commit; a branch other than `main` is only a warning. `-SkipPublish`, `-SkipServer`, `-AllowDirty`, `-InstallDependencies` (no question), `-SkipDependencies` (no install, no question), `-DryRun` (refuses what a real run refuses), `-TimeoutSeconds`. |
| `try-branch.ps1` | Tries this checkout's Portly live on a copy of your data before you commit it: builds the page and the Pages build, pauses your normal Portly (stops it and disables the **Portly Server** task) and stops any other Portly server on the port (a leftover `npm run dev`, for example) and leftover Portly Vite servers on the stand-in site's port, copies the data folder (without backups, logs and the `node` folder) to a temporary folder, starts this checkout's server on port 5757 with the copy and serves its Pages build at `http://localhost:<PagesPort>` (default 5175; nothing is published). Press Enter to stop: it deletes the copy (unless `-KeepData`), turns the task back on and starts your normal Portly again, also after Ctrl+C or an error. Your real data folder is only read. `-SkipBuild`, `-DryRun`. `portly dev [<folder>]` runs it for the current checkout (or `<folder>`) and passes on `--pages-port`, `--keep-data`, `--skip-build`, `--dry-run`. |
| `check-scripts.ps1` | Self-checks for these scripts and the native host: syntax (5.1 and 7), ASCII/CRLF, the Node major named alike by `package.json`, `release\node-runtime.json`, `ci.yml`, `lib\Common.ps1` and `setup.ps1`, helper unit checks (task definitions, process selection, PowerShell 7's module folders kept out of Windows PowerShell (a fake of its `Microsoft.PowerShell.Utility`, through a `.cmd` file like the `portly` command), listeners found whatever state Windows reports, Portly's copies of `node.exe` in a temporary folder, the retry for a file another program holds for a moment, extension IDs (with Chromium's own vectors), the browser-only build's files against what `publish-static.ps1` recognises, its publish helpers against throwaway repositories (the fetch and fast-forward of a clone behind its origin, a fetch that fails, the `.gitattributes` that keeps `install.ps1` byte for byte under `core.autocrlf=true`), host files with a fake registry, the generated `launcher.cmd` run like Chrome runs it), the node tests below, dry runs (including `try-branch.ps1 -DryRun`, `publish-static.ps1 -DryRun` against clones level with, behind, ahead of and diverged from a local origin and one whose origin cannot be fetched, and `update.ps1 -DryRun` on a checkout with uncommitted changes, refused unless `-AllowDirty`). Never registers, starts or writes the registry. |
| `check-native-host.mjs` | Runs the native host's `node:test` suite (`tests\native-host-launcher.test.mjs`): `node scripts/check-native-host.mjs` or `npm run test:native-host` (part of `npm test`). |
| `check-extension.mjs` | Runs the new-tab extension's tests: `node scripts/check-extension.mjs`. |

Shared code lives in `lib\Common.ps1`. In Windows PowerShell, dot-sourcing it also takes PowerShell 7's
module folders out of `PSModulePath`, for this process and the ones it starts: without that, a Windows
PowerShell started from PowerShell 7 through the `portly` command has no `Get-FileHash`.
`tests\health-fixture.mjs` is a loopback HTTP fixture used
by `check-scripts.ps1`. `tests\schtasks-stub.mjs` stands in for `schtasks.exe` whenever a check runs
the generated `launcher.cmd`: it is preloaded into the launcher through `NODE_OPTIONS` (`--import`),
replaces `child_process.execFile`, records each call and answers like `schtasks.exe`
(`PORTLY_TEST_SCHTASKS` = `success`, `missing` or `denied`). It fails closed, so no check can ever
run the real task.

## The autostart task

| Setting | Value |
| --- | --- |
| Name | `\Portly Server` |
| Trigger | `-Trigger Browser` (default): none - runs on demand only (`schtasks /run` from the native host, or `Start-ScheduledTask`). `-Trigger Logon`: at log on of the current user, optional delay |
| Action | `%SystemRoot%\System32\conhost.exe --headless "%LOCALAPPDATA%\Portly\node\portly-supervisor.exe" "<repo>\server\src\supervisor.ts"` (or `"<node.exe>"` when that copy cannot be made or does not run), working directory `<repo>` |
| Principal | Current user, `LogonType Interactive`, `RunLevel Limited` (never elevated) |
| Settings | No time limit; starts on battery and keeps running; `MultipleInstances IgnoreNew`; `StartWhenAvailable`; on-demand runs allowed; priority 4; 3 restarts, 1 minute apart |

`conhost --headless` gives Node a console without a window (no VBScript, no hidden-window tricks).
The task's restart settings only cover launch failures; `server\src\supervisor.ts` restarts the
server if it crashes (backoff 1 s … 60 s) and gives up when the port is already taken (exit code 3).
`Stop-ScheduledTask` ends only `conhost.exe`, so the install and uninstall scripts also stop the
processes whose command line is this checkout's `supervisor.ts` (and their children), whatever
their program. The `conhost.exe` host itself (whose command line also names `supervisor.ts`) is
not treated as a supervisor; it exits on its own once the process under it is gone.

### portly on another PC

`lib\Remote.ps1` makes `portly` a connected device of the main PC (ARCHITECTURE section 20;
[the design](../docs/design/cli-other-pcs.md)). `portly connect https://<pc>.<tailnet>.ts.net`
asks to be let in and waits while you approve it on the main PC (Settings > Devices, or
`portly devices approve <code>`). The device secret is kept in
`%LOCALAPPDATA%\Portly-cli\connection.json`, encrypted for your Windows user (DPAPI), and is sent
only to the saved address.

A PC is **connected** when that file exists and it has no **Portly Server** task
(`Resolve-PtCliTarget`):

| Command | Connected PC | Any other PC |
| --- | --- | --- |
| `status`, `devices`, `update` | the main PC's Portly | this PC's |
| `start` | refuses: run it on the main PC | this PC's |
| `stop`, `rebuild`, `settings`, `dev`, `release`, `help`, `-v` | this PC | this PC |

`update --unattended` (the updater task) is always local. In a checkout on a PC with neither the
task nor a connection, `update` stops and names `connect` and `rebuild`. `portly disconnect`
removes the device on the main PC and deletes the file.

### Portly's copies of Node.js

Task Manager's Details tab and Resource Monitor name a process after its program file, so the
task does not run `node.exe` itself but copies named for Portly, in `%LOCALAPPDATA%\Portly\node`
(fixed per user; not `bin`, which is on PATH for the `portly` command):

| File | What |
| --- | --- |
| `portly-supervisor.exe` | A byte copy of the chosen `node.exe` (`-NodePath`, a release's `runtime\node.exe`, else PATH), modification time kept. The task runs it. |
| `portly-server.exe` | A hard link of `portly-supervisor.exe` (one file on disk), else a second copy. `server\src\supervisor.ts`, running as `portly-supervisor.exe`, starts the server with it (and makes it again when it is missing). |
| `runtime.json` | `{"version":1,"source":"<node.exe>","nodeVersion":"<x.y.z>"}`: what they were copied from. |

The copies are not modified, so the Processes tab still says "Node.js JavaScript Runtime" and the
signature stays valid. `Update-PtRuntimeCopies` (in `lib\Common.ps1`) makes them current (same
size and modification time as the source), checks that `portly-supervisor.exe` runs and reports
the source's version, and writes `runtime.json`. Windows PowerShell 5.1 opens a file for writing
to set its modification time, which fails while another program (a virus scanner reading the new
copy) has it open, so that step is tried again for up to 1.5 s (`Invoke-PtSharingRetry`); a copy
that stays in use is still reported. `install-autostart.ps1` runs it before registering
the task and again after stopping a Portly that runs from them; when they cannot be made or do not
run (for example a policy that blocks programs in `%LOCALAPPDATA%`), the task runs `node.exe`
itself. `Start-PtTask` (used by `update.ps1`, `portly start` and `try-branch.ps1`) refreshes them first when the source was updated (`Sync-PtTaskRuntime`), and stops stale Portly servers first (`Stop-PtStaleServers`): a process listening on Portly's port that runs `server\src\index.ts` with no supervisor above it, such as a leftover development run, would otherwise keep the task's server from starting. The task's own server and any other program are never touched; it warns with the program name and PID for each one it stops.
`status.ps1` shows what the task runs as and warns about a missing or out-of-date copy;
`uninstall-autostart.ps1` deletes the folder after the task; `install.ps1` also stops copies whose
command line names its `app\` folder.

## The native messaging host

| What | Value |
| --- | --- |
| Name | `com.portly.launcher` |
| Files | `%LOCALAPPDATA%\Portly\native-host\`: `launcher.cmd` (generated from `native-host\launcher.cmd` with the absolute `node.exe`), `launcher.mjs` (copied from `native-host\`), `com.portly.launcher.json` (host manifest: name, description, absolute `path` to `launcher.cmd`, `type: stdio`, `allowed_origins: ["chrome-extension://<id>/"]`), `config.json` (the same allowed origin, checked again by the launcher); `launcher.log` is written by the launcher |
| Registry | Default value of `HKCU\Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher` and `HKCU\Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher` = path of the host manifest |
| Extension ID | Computed from the `key` in `extension\manifest.json`: SHA-256 of the base64-decoded key, first 16 bytes as hex, digits 0-f mapped to a-p (`Get-PtExtensionIdFromKey`). The installer refuses to register the host when the manifest has no `key` (`-NoNativeHost` skips it, `-ExtensionId` overrides it). |

The host never starts the server itself: it only runs `%SystemRoot%\System32\schtasks.exe /run /tn
"\Portly Server"`, so the server is created by the Task Scheduler service and is not part of the
browser's (kill-on-close) job objects. See `native-host\README.md` for the message contract.

Style rules: ASCII only (Windows PowerShell 5.1 reads BOM-less files as ANSI), CRLF line endings,
`Set-StrictMode -Version 3.0`. A function that returns an array with `return , $array` must be
assigned (`$x = Get-Thing`), never wrapped in `@(...)` (that nests the array). Run
`check-scripts.ps1` after editing.

User guide: [docs/setup/autostart.md](../docs/setup/autostart.md).

## The look

The scripts share their output helpers (`Write-PtStep`, `Write-PtOk`, `Write-PtFailure`,
`Write-PtWarn`, `Write-PtField`, `Write-PtSection` in `lib/Common.ps1`), so they all look alike.

- **In a terminal** (Windows Terminal, or a console that understands ANSI escapes) they use the
  **Harbor** theme: 24-bit colors (teal headings, coral errors, amber warnings, mint for done),
  icons (an anchor in the banner, arrows for steps, check and cross marks), a spinner while a
  step works, and a progress bar while Portly is starting (`Wait-PtHealth`). The banner names
  the command and what it does; for `portly status` it shows a light with the overall state
  instead: Healthy, Warnings (the vault is not ready, other Portly servers run, or a browser cannot start Portly), Not running
  or Errors (`Get-PtOverallStatus`). `portly -v` shows the kind of install. `portly devices [approve|deny <code>] [--port <n>]` (`Invoke-PtDevices`) lists the PCs and browsers waiting to connect and the connected ones, and answers a waiting one by its code, from a shell on the main PC (SSH too): it calls `/api/devices` and `/api/devices/requests/:id/approve|deny` on the task's port (or `--port`) as Portly's own page does (`X-Portly: 1`, no Origin), with no pairing or device cookie. `portly update`
  runs the installer or `update.ps1` in a child PowerShell and shows its lines in the theme,
  with a spinner and the step's elapsed time while it is quiet (`Invoke-PtStreamedProcess`).
  The spinner line is cut to the window's width (with an ellipsis), so it never wraps and
  each frame overwrites the last, even for a long step in a narrow window; when the width
  cannot be read, no spinner is drawn (`Format-PtSpinnerLine`).
- **Everywhere else** (output redirected to a file or another program, the scheduled tasks,
  the self-checks, the PowerShell ISE) they print plain text with the fixed prefixes `==>`,
  `OK`, `ERROR:` and `WARNING:`, as before. Set `NO_COLOR` or `PORTLY_PLAIN` to get plain
  text in a terminal too; `PORTLY_FANCY=1` forces the theme on.

The script files stay ASCII-only: the icons are built from their code points at run time.
