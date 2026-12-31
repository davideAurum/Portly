/**
 * The hub's connect screen may ask to be connected by itself when the main PC will approve this
 * sender (Tailscale sign-in). Once per tab, so an approval that does not stick cannot loop, and
 * never after a deliberate Disconnect until the user asks again.
 */
const STOPPED_KEY = 'portly:auto-connect-stopped';
const USED_KEY = 'portly:auto-connect-used';

/** True when this tab may send the automatic request; marks it as sent. */
export function takeAutoConnect(): boolean {
  try {
    if (localStorage.getItem(STOPPED_KEY) !== null || sessionStorage.getItem(USED_KEY) !== null) return false;
    sessionStorage.setItem(USED_KEY, '1');
    return true;
  } catch {
    // Without storage the guard can't hold, so the user asks.
    return false;
  }
}

export function stopAutoConnect(): void {
  try {
    localStorage.setItem(STOPPED_KEY, '1');
  } catch {
    // No storage: nothing is sent automatically either.
  }
}

export function allowAutoConnect(): void {
  try {
    localStorage.removeItem(STOPPED_KEY);
  } catch {
    // Nothing to remove.
  }
}
