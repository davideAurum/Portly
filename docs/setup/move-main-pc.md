# Moving the main PC

A checklist for moving Portly's server from one PC to another, for example from your desktop to a
small PC that stays on. The new PC becomes the **main PC**. The old one becomes one of your
[other PCs](other-pcs.md) and connects to the new one like any other.

Work down the list in order. Nothing here has been tried for real yet, so a step that doesn't go
as described is worth a note, so this page can be corrected.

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
- **Export.** On the old PC: **Settings → Import & export** → **Export**. Bring the `.json` file
  to the new PC.
- **Note your other PCs.** Settings → Devices on the old PC lists the PCs, phones and paired
  browsers that will need to connect again.

## 1. Get the new PC ready to stay on

Portly runs only while your Windows user is signed in, because the vault needs it. A PC that
nobody sits at needs:

- **No sleep.** Settings → System → Power → set sleep to **Never** when plugged in.
- **Sign-in after a restart.** After Windows Update restarts the PC, Portly stays down until you
  sign in. To have Windows sign in by itself, use Microsoft's Sysinternals **Autologon** tool. The
  trade-off: anyone who can touch the PC gets your desktop, and through it Portly's mail and
  calendar. Lock the screen afterwards (Win+L); Portly keeps running while locked.
- **Power back on after a power cut** (optional): many small PCs have a firmware setting such as
  *Restore on AC power loss*.
- **A way to reach its screen.** A few things can only be done on the main PC itself (approving
  other PCs, connecting Google and Microsoft accounts). Use its own keyboard and screen, or a
  remote desktop tool. Windows' own Remote Desktop needs Windows Pro on the new PC.

## 2. Install Portly on the new PC

1. Run step 1 of the install (the extension) and step 2 (the server), with **Logon** mode so
   Portly starts at sign-in rather than when a browser opens:

   ```powershell
   irm https://davideaurum.github.io/portly/get-extension.ps1 | iex
   ```

   ```powershell
   & ([scriptblock]::Create((irm https://davideaurum.github.io/portly/install.ps1))) -Trigger Logon -PagesUrl https://<user>.github.io/
   ```

   Leave out `-PagesUrl` if you don't use a Pages site. Details: [Adding a PC](add-a-pc.md),
   sections 1 to 5.
2. In a new terminal, `portly status` shows Portly healthy and the **Portly Server** task present.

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

1. Install Tailscale on the new PC and sign in to the same tailnet.
2. Point Tailscale Serve at Portly's port for other PCs:

   ```powershell
   tailscale serve --bg 5758
   ```

   It prints the new PC's address, like `https://<new-pc>.<tailnet>.ts.net`. This address is
   different from the old PC's. Never use Tailscale Funnel.
3. Tell Portly that address. A release install has no `setup.ps1`, so set the variable and
   register the task again, from `%LOCALAPPDATA%\Programs\Portly\app`:

   ```powershell
   [Environment]::SetEnvironmentVariable('PORTLY_REMOTE_ORIGIN', 'https://<new-pc>.<tailnet>.ts.net', 'User')
   ```

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-autostart.ps1 -Trigger Logon
   ```

4. **Settings → Devices** shows the address for other PCs. Details:
   [Setting it up on the main PC](other-pcs.md#setting-it-up-on-the-main-pc).

## 5. Turn the old PC into another PC

On the old PC:

1. Stop Portly's server there and its autostart. From the old Portly folder (in a release install,
   `%LOCALAPPDATA%\Programs\Portly\app`):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\uninstall-autostart.ps1
   ```

   This removes the task and the launcher, so a new tab no longer starts a server here.
2. Stop Tailscale Serve there, so the old address answers nothing. `tailscale serve status` shows
   what is set; `tailscale serve reset` removes all of it.
3. Remove the old PC's `PORTLY_REMOTE_ORIGIN` and `PORTLY_REMOTE_PORT` user variables, if set.
4. Connect it to the new PC: open your Pages site, choose **Use Portly on another PC**, type the
   new PC's address, then **Approve** on the new PC
   ([Connecting another PC](other-pcs.md#connecting-another-pc)). With no launcher on the PC, a
   new tab opens that connect page by itself.
5. Leave the `portly` command if you develop Portly on this PC (`portly dev` and `portly update`
   in a checkout still work). Otherwise remove it with `scripts\install-cli.ps1 -Uninstall`.

## 6. Connect your other PCs again

On every other PC, phone and paired browser from your list: open the Pages site, choose **Use
Portly on another PC**, type the new PC's address, and approve it on the new PC. Their old
connections belonged to the old PC's Portly and no longer work.

## 7. When it all works

- Keep the old PC's data folder (`%LOCALAPPDATA%\Portly`) for a week or two, until the new PC has
  run through a few restarts and syncs. Until you delete it, it still holds working sign-ins: keep
  it on a PC only you use.
- `portly dev` copies that folder to try a change, and stops with *No data folder* without it. If
  you develop Portly on the old PC, keep it; otherwise delete it.
- Revoke the old PC's sign-ins at the providers only if you delete its data folder and want them
  gone: Google <https://myaccount.google.com/connections>, Microsoft
  <https://account.live.com/consent/Manage>. The new PC's own sign-ins are listed there too, so
  check the date before removing one.
- Update the new PC with `portly update` there, or with **Update** in Settings → About on its
  Tailscale address from another PC ([Updating the main PC from another PC](other-pcs.md#updating-the-main-pc-from-another-pc)).
