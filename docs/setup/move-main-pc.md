# Moving the main PC

A checklist for moving Portly's server from one PC to another, for example from your desktop to a
small PC that stays on. The new PC becomes the **main PC**. The old one becomes one of your
[other PCs](other-pcs.md) and connects to the new one like any other.

Work down the list in order, and leave the old PC's Portly running until section 5: it is what
you use meanwhile. This checklist was run for real once, from a desktop to a mini PC reached by
Remote Desktop; a step that doesn't go as described is still worth a note, so this page can be
corrected.

## What moves and what doesn't

The credential vault is encrypted for one Windows user on one PC (Windows DPAPI), so it can't be
copied. Copying `portly.db` and `vault.key` to the new PC gives a locked vault
([troubleshooting](troubleshooting.md)).

| Moves with an export file | Set up again on the new PC |
| --- | --- |
| Settings, profiles, layouts and each widget's settings | Google, Microsoft, Spotify, Yahoo, CalDAV and IMAP accounts |
| Bookmark groups and bookmarks | The Google, Microsoft and Spotify client settings (the same values as before) |
| Background images and custom icons | Todoist, GitHub and FlightAware tokens and keys |
| | Calendar subscriptions and ICS links |
| | Every other PC, phone and paired browser (they connect again) |

Cached events and bookmark icons are fetched again by themselves.

## Before you start

- **Collect your client settings.** The app registrations you made for Google, Microsoft and
  Spotify carry over: their redirect addresses (`http://localhost:5757/...`,
  `http://127.0.0.1:5757/...`) are the same on every PC, as long as the new PC also uses port
  `5757`. Have each client ID (and Google's client secret) ready, for example in your password
  manager. Don't register new apps.
- **Collect your other secrets:** the Yahoo, iCloud or Fastmail app passwords, and the Todoist,
  GitHub and FlightAware tokens. An app password you can't find can be replaced by a new one at
  the provider.
- **Export.** On the old PC: **Settings → Import & export** → **Export**. It saves
  `portly-export-<date>.json`. Bring it to the new PC; through Remote Desktop, copy it in Explorer
  on the old PC and paste it into the remote window.
- **Note your other PCs.** Settings → Devices on the old PC lists the PCs, phones and paired
  browsers that will need to connect again.

## 1. Get the new PC ready to stay on

Portly runs only while your Windows user is signed in, because the vault needs it. A PC that
nobody sits at needs:

- **No sleep.** Settings → System → Power → set sleep to **Never** when plugged in.
  From PowerShell: `powercfg /change standby-timeout-ac 0` and
  `powercfg /change hibernate-timeout-ac 0`.
- **Sign-in after a restart.** After Windows Update restarts the PC, Portly stays down until you
  sign in. To have Windows sign in by itself, use Microsoft's Sysinternals **Autologon** tool
  (`winget install --id Microsoft.Sysinternals.Autologon -e`, then run `autologon` in a new
  terminal and type your Windows password, not your PIN, into its window). Run it on the PC's own
  screen or in Remote Desktop: its window doesn't open over SSH. The trade-off: anyone who can
  touch the PC gets your desktop, and through it Portly's mail and calendar. Lock the screen
  afterwards (Win+L); Portly keeps running while locked, and while a Remote Desktop session is
  disconnected.
- **Password sign-in allowed.** With a Microsoft account, Autologon and Remote Desktop need your
  password. If Windows only offers a PIN, turn off *For improved security, only allow Windows
  Hello sign-in for Microsoft accounts* (Settings → Accounts → Sign-in options).
- **Power back on after a power cut** (optional): many small PCs have a firmware setting such as
  *Restore on AC power loss*.
- **A way to reach its screen.** A few things can only be done on the main PC itself (approving
  other PCs, connecting Google and Microsoft accounts). Use its own keyboard and screen, or a
  remote desktop tool. Windows' own Remote Desktop needs Windows Pro on the new PC: turn it on in
  Settings → System → Remote Desktop, then connect from the old PC with `mstsc /v:<new-pc>`.
- **Tailscale.** Install it now (`winget install --id Tailscale.Tailscale -e`) and sign in to the
  same tailnet: Remote Desktop can then reach the new PC by its tailnet name, and step 1 of the
  install checks for it. Serve comes later, in section 4.

## 2. Install Portly on the new PC

Do this signed in on the new PC's desktop (its own screen or Remote Desktop), not over SSH: the
scripts open the browser, and the server's task runs only in a signed-in Windows session.

1. Run step 1 of the install (the extension) and step 2 (the server), with **Logon** mode so
   Portly starts at sign-in rather than when a browser opens:

   ```powershell
   irm https://davideaurum.github.io/portly/get-extension.ps1 | iex
   ```

   ```powershell
   & ([scriptblock]::Create((irm https://davideaurum.github.io/portly/install.ps1))) -Trigger Logon -PagesUrl https://<user>.github.io/
   ```

   Use the same Pages address as on the old PC (its `PORTLY_PAGES_URL`), or leave out `-PagesUrl`
   if you don't use a Pages site. Step 1 ends by opening the site's connect page and saying
   *Connect this PC to the main PC*: ignore that here, this PC is becoming the main PC.
2. Close every terminal window, open a fresh one from the Start menu, and run `portly status`:
   Portly healthy and the **Portly Server** task present. A terminal opened before the install can
   still answer *'portly' is not recognized*; the full path works anywhere:
   `& "$env:LOCALAPPDATA\Portly\bin\portly.cmd" status`.
3. Load the extension and pair the browser, as for any PC with its own Portly
   ([Adding a PC](add-a-pc.md), sections 4 and 5): **Load unpacked**
   `%LOCALAPPDATA%\Programs\Portly\extension`, **Test launcher** in its options, open a new tab and
   keep it, then pair the browser with Portly on this PC from the Pages site's footer. Use the
   browser you will sign in to Google and Microsoft with.
4. **Settings → About** reads *Unlocked and ready*.

## 3. Bring your set-up in

On the new PC, in Portly:

1. **Settings → Import & export** → **Import** the file from the old PC. Check the summary, then
   confirm.
2. **Settings → Accounts**: enter the same client settings when a tile asks for them, and connect
   each account again ([Connect your accounts](../SETUP.md#connect-your-accounts)).
3. Enter the tokens and keys again in the widgets that use them, and add your calendar
   subscriptions and ICS links again.
4. **Settings → Diagnostics**: every subject green after the first sync (a few minutes).

## 4. Let your other PCs reach the new PC

Still on the new PC's desktop:

1. Tailscale is installed from section 1. Check it is signed in to the same tailnet
   (`tailscale status --self`).
2. Point Tailscale Serve at Portly's port for other PCs:

   ```powershell
   tailscale serve --bg 5758
   ```

   It prints the new PC's address, like `https://<new-pc>.<tailnet>.ts.net`. This address is
   different from the old PC's. Never use Tailscale Funnel.
3. Tell Portly that address. A release install has no `setup.ps1`, so set the variable and
   register the task again (Portly restarts for a few seconds):

   ```powershell
   [Environment]::SetEnvironmentVariable('PORTLY_REMOTE_ORIGIN', 'https://<new-pc>.<tailnet>.ts.net', 'User')
   ```

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\Portly\app\scripts\install-autostart.ps1" -Trigger Logon
   ```

   The script may warn that `PORTLY_REMOTE_ORIGIN` *is not set in this PowerShell window* and
   tell you to set it as a user variable: you just did, and the task uses it, so carry on.
4. `portly status --full` shows the address under **Other PCs**, and so does **Settings →
   Devices**. Details: [Setting it up on the main PC](other-pcs.md#setting-it-up-on-the-main-pc).

## 5. Turn the old PC into another PC

On the old PC:

Before you start, look at **Settings → Devices** on the old PC once more: every PC, phone and
paired browser listed there connects again in section 6.

1. Stop Portly's server there and its autostart. In a release install:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\Portly\app\scripts\uninstall-autostart.ps1"
   ```

   (in a checkout, `.\scripts\uninstall-autostart.ps1` from the checkout). Add `-DryRun` first to
   see what it removes. It removes both tasks (**Portly Server** and **Portly Updater**), the
   launcher and Portly's copies of `node.exe`, so a new tab no longer starts a server here. If it
   stops at *Removing the task 'Portly Updater'* with *Windows denied access (0x80070005)*, that
   task was registered from an administrator window at some point: run the same command in
   PowerShell opened with **Run as administrator**. It removes what is left.
2. Stop Tailscale Serve there, so the old address answers nothing. `tailscale serve status` shows
   what is set; `tailscale serve reset` removes all of it.
3. Remove the old PC's `PORTLY_REMOTE_ORIGIN` and `PORTLY_REMOTE_PORT` user variables, if set:

   ```powershell
   [Environment]::SetEnvironmentVariable('PORTLY_REMOTE_ORIGIN', $null, 'User')
   ```

   ```powershell
   [Environment]::SetEnvironmentVariable('PORTLY_REMOTE_PORT', $null, 'User')
   ```

   Leave `PORTLY_PAGES_URL` (and `PORTLY_PAGES_REPO`, if you publish the Pages site from this PC):
   with no server here they do nothing.
4. Connect it to the new PC: open your Pages site, choose **Use Portly on another PC**, type the
   new PC's address, then **Approve** on the new PC
   ([Connecting another PC](other-pcs.md#connecting-another-pc)). With no launcher on the PC, a
   new tab opens that connect page by itself.
5. Remove the `portly` command when it runs a release install (its `portly.cmd` in
   `%LOCALAPPDATA%\Portly\bin` names `Programs\Portly\app`). With no task left, `portly update`
   there registers the task and the launcher again and starts a server on the old data:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\Portly\app\scripts\install-cli.ps1" -Uninstall
   ```

   If you develop Portly on this PC, run the checkout's own script instead, for example
   `.\scripts\portly.ps1 dev` in the checkout. With no task, its `update` rebuilds without
   starting a server.

## 6. Connect your other PCs again

On every other PC, phone and paired browser from your list: open the Pages site, choose **Use
Portly on another PC**, type the new PC's address, and approve it on the new PC. Their old
connections belonged to the old PC's Portly and no longer work.

## 7. When it all works

- Keep the old PC's data folder (`%LOCALAPPDATA%\Portly`) for a week or two, until the new PC has
  run through a few restarts and syncs. Until you delete it, it still holds working sign-ins: keep
  it on a PC only you use. The old PC's program folder (`%LOCALAPPDATA%\Programs\Portly` in a
  release install) can go at the same time.
- `portly dev` (`scripts\portly.ps1 dev` in a checkout) copies that data folder to try a change,
  and stops with *No data folder* without it. If you develop Portly on the old PC, keep it;
  otherwise delete it.
- Revoke the old PC's sign-ins at the providers only if you delete its data folder and want them
  gone: Google <https://myaccount.google.com/connections>, Microsoft
  <https://account.live.com/consent/Manage>. The new PC's own sign-ins are listed there too, so
  check the date before removing one.
- Update the new PC with `portly update` there, or with **Update** in Settings → About on its
  Tailscale address from another PC ([Updating the main PC from another PC](other-pcs.md#updating-the-main-pc-from-another-pc)).
