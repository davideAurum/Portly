/**
 * Pages build published with a main PC's address (`PORTLY_STATIC_HUB`): a browser that has no
 * login here goes to the main PC's own page, which connects it (docs/design/hub-redirect.md).
 * Decided before the first render (`main.tsx`). It stays on the site:
 * - with `?stay` in the address, remembered until "Go to the main PC" is chosen (the main PC's own
 *   page adds it when it forwards here, so the main PC does not become a client of itself);
 * - on any route but the dashboard, or with a query (a sign-in's answer);
 * - when this browser is paired or connected already, or the page is framed;
 * - when the main PC does not answer as a Portly that sees another PC (its own page is served by
 *   it, so a version difference with the site does not matter).
 */
import { probeHealth, type FetchLike } from '../localServer/probe.ts';
import { stayKey } from '../localServer/stay.ts';
import type { LoopbackPermission } from '../localServer/types.ts';

export const HUB_PROBE_TIMEOUT_MS = 3000;
/** While the browser still asks "may this site reach devices on your network?": time to answer. */
export const HUB_PROMPT_TIMEOUT_MS = 20_000;

export interface HubRedirectDeps {
  /** The main PC's origin, or `''` when the site was published without one. */
  hub: string;
  base: string;
  location: Pick<Location, 'hash' | 'search' | 'pathname' | 'replace'>;
  history: Pick<History, 'replaceState' | 'state'>;
  local: Pick<Storage, 'getItem' | 'setItem'> | null;
  framed: boolean;
  /** This browser has a pairing or connection record. */
  paired: boolean;
  fetch: FetchLike;
  /** The browser's local network permission, which the health request needs. */
  permission: () => Promise<LoopbackPermission>;
}

/** True when the page is leaving for the main PC. */
export async function redirectToHub(deps: HubRedirectDeps): Promise<boolean> {
  const { location, local, hub } = deps;
  const query = new URLSearchParams(location.search);
  if (query.has('stay')) {
    query.delete('stay');
    const rest = query.toString();
    try {
      local?.setItem(stayKey(deps.base), '1');
      deps.history.replaceState(deps.history.state, '', `${location.pathname}${rest === '' ? '' : `?${rest}`}${location.hash}`);
    } catch {
      // Not remembered; this load still stays.
    }
    return false;
  }
  if (hub === '' || deps.framed || deps.paired) return false;
  if (location.search !== '' || !['', '#', '#/'].includes(location.hash)) return false;
  // Without storage neither `?stay` nor a pairing could have been remembered: stay.
  if (local === null || local.getItem(stayKey(deps.base)) !== null) return false;
  const permission = await deps.permission();
  if (permission === 'denied') return false;
  const signal = AbortSignal.timeout(permission === 'prompt' ? HUB_PROMPT_TIMEOUT_MS : HUB_PROBE_TIMEOUT_MS);
  const result = await probeHealth(hub, { fetch: deps.fetch, remote: true, signal });
  if (result.kind !== 'ok' || result.health.app !== 'portly' || result.health.remote !== true) return false;
  location.replace(`${hub}/`);
  return true;
}
