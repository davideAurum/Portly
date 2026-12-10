# Design: a better Microsoft sign-in

**Status:** ideas for later; nothing here is decided or built. Written 2026-12-10.
[ARCHITECTURE](../ARCHITECTURE.md) stays the binding text.

**The question.** Would Microsoft's sign-in SDKs (MSAL) improve how Portly signs in to Microsoft?

## Answer

Not by themselves. The setup steps are where most of the friction is.

- **Server.** Portly is already a public client using PKCE, a localhost redirect and rotating
  refresh tokens in the vault. MSAL Node would do the same with more code underneath.
- **Browser-only site.** MSAL Browser cannot lift Microsoft's 24-hour limit on sign-ins made from
  a web page. Its silent renewal uses a hidden iframe, which third-party cookie blocking can
  break; the full-page `prompt=none` renewal Portly has now is the sturdier approach.

## Suggestions

1. **A built-in client ID.** Setting up your own app registration takes 20 to 30 minutes and an
   Azure account with card verification ([setup guide](../setup/microsoft.md)). A public client
   has no secret, so Portly could ship the project's client ID as the default and keep "use your
   own" as an option. This removes the whole setup. Against it: the current design is "a
   registration that you own", and the consent screen would show the app as unverified without
   publisher verification.
2. **Small changes, no SDK.**
   - Browser-only site: sign in through a popup, so the page is not left.
   - Server, on **Reconnect**: send `login_hint` (the site already does), so the account is
     filled in.
3. **A spike of the Windows broker (WAM)**, the one real SDK gain: `NativeBrokerPlugin` from
   `@azure/msal-node-extensions` shows the Windows account picker, with Windows Hello, instead of
   a browser page. Problems to answer first:
   - the server runs in the background and has no window for the dialog to attach to;
   - it ships a native binary, a new dependency that does not sit well with `ignore-scripts`;
   - its network calls bypass `safe-fetch` (ARCHITECTURE section 4);
   - MSAL does not fall back to the browser if the broker fails;
   - each registration needs another redirect URI,
     `ms-appx-web://Microsoft.AAD.BrokerPlugin/<client-id>`.

Source for the broker:
<https://learn.microsoft.com/entra/msal/javascript/node/brokering>.
