# Connect page: a list of known main PCs, and a link to hand one over

Status: built, 2026-12-31. Builds on [multi-pc.md](multi-pc.md).

## Intent

Connecting another PC should not mean remembering and typing the main PC's Tailscale address. The
Connect page (`#/connect`) offers the addresses it already knows, and still takes any other.

A web page cannot scan the network or ask Tailscale which PCs exist, so the page does no
automatic discovery. An address is known only because this browser used it, or because a link
brought it.

## What it looks like

    Connect to Portly on your main PC

    desk.tail1234.ts.net     Answering        [Connect]
    old.tail1234.ts.net      Not reachable    [Connect]  [Forget]

    Another address: [ https://<pc>.<tailnet>.ts.net ]  [Continue]

With nothing known, only the address field shows, as today.

## Behaviour

- **Remembered addresses.** The browser keeps up to five addresses it has connected to, newest
  first, in localStorage. The single address stored today becomes the first entry. Disconnecting
  keeps the entry; Forget removes it.
- **Status.** Opening the page checks each remembered address with the existing health check and
  says whether it answers. Connect on a row runs the same steps as typing it.
- **Link from the main PC.** Settings -> Devices shows **Link for another PC**, with a Copy button, when
  both the Pages site and the address for other PCs are set. The link is
  `<pages site>#/connect?hub=desk.tail1234.ts.net`.
- **Opening a link.** The address is listed as "From your link" and is not contacted until Connect
  is pressed. Only an address the field itself would accept is listed; anything else is ignored.
- **Approval is unchanged.** The main PC still approves each browser by code.
- **A link from someone else.** A link can name any `.ts.net` host, including a stranger's, and that
  host's owner can approve the request. The row says to connect only to your own main PC.

## Non-goals

Scanning, a helper program, syncing addresses between browsers, and any change to the server,
the extension, or the main PC's set-up.

## Approaches

1. **Known addresses plus a link (picked).** Small and needs no new permissions. A new PC shows an
   empty list until the link is opened or the address typed once.
2. **Sync through the extension.** Could show the address by itself, but needs the extension and a
   synced profile on each PC, loosens the extension's rules, and stores the address with the
   browser vendor. Not verified for an unpacked extension.
3. **A helper on each PC that asks Tailscale.** Real discovery, but ends "nothing to install".

## Builder's calls

- A link is not contacted by itself, so a link someone else wrote cannot make the browser call an
  address unasked. Remembered addresses are checked, since the browser already allowed them.
- A link is the only hand-over; no QR code (it would need a new dependency).
- Tests: the stored list and its migration, the page with and without a link, a rejected link
  value, and the Devices button. `docs/setup/other-pcs.md` and ARCHITECTURE section 20 change with
  the code.
