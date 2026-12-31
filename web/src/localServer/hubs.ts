/**
 * The main PCs this browser knows (`app/RemoteConnectPage.tsx`): the addresses it has connected to,
 * and the link that hands one to another PC (`<pages site>#/connect?hub=<pc>.<tailnet>.ts.net`).
 * A page cannot discover them: an address is known only because this browser used it or a link
 * brought it. Every value read, from storage or a link, is untrusted and must be one the address
 * field would accept.
 */
import { parseRemoteServerAddress } from './origin.ts';
import { readItem, writeItem, type StorageLike } from './pairing.ts';

const MAX_HUBS = 5;

/** localStorage key older versions kept the one last address under; the list starts from it. */
export function remoteAddressKey(base: string = import.meta.env.BASE_URL): string {
  return `portly:remote-address:${base}`;
}

/** localStorage key of the list (JSON array of origins, newest first; not a secret). */
export function hubsKey(base: string = import.meta.env.BASE_URL): string {
  return `portly:remote-addresses:${base}`;
}

/** The remembered addresses. Without a list yet, the single address an older version stored. */
export function readHubs(storage: StorageLike | null, base?: string): string[] {
  const raw = readItem(storage, hubsKey(base));
  let values: unknown;
  if (raw === null) values = [readItem(storage, remoteAddressKey(base))];
  else {
    try {
      values = JSON.parse(raw);
    } catch {
      return [];
    }
  }
  if (!Array.isArray(values)) return [];
  const known = values.filter((value): value is string => typeof value === 'string' && parseRemoteServerAddress(value) === value);
  return [...new Set(known)].slice(0, MAX_HUBS);
}

export function rememberHub(storage: StorageLike | null, origin: string, base?: string): void {
  const next = [origin, ...readHubs(storage, base).filter((hub) => hub !== origin)].slice(0, MAX_HUBS);
  writeItem(storage, hubsKey(base), JSON.stringify(next));
}

/** Writes the list even when it empties, so the old single address is not read again. */
export function forgetHub(storage: StorageLike | null, origin: string, base?: string): void {
  writeItem(storage, hubsKey(base), JSON.stringify(readHubs(storage, base).filter((hub) => hub !== origin)));
}

/** The address a `#/connect?hub=…` link names, or null. */
export function hubFromHash(hash: string): string | null {
  const [path, query] = hash.split('?', 2);
  if (path !== '#/connect' || query === undefined) return null;
  const hub = new URLSearchParams(query).get('hub');
  return hub === null ? null : parseRemoteServerAddress(hub);
}

/** The link to send to another PC, or null when either address is missing or unusable. */
export function hubLink(pagesUrl: string | null, remoteOrigin: string | null): string | null {
  const origin = remoteOrigin === null ? null : parseRemoteServerAddress(remoteOrigin);
  if (origin === null || pagesUrl === null) return null;
  let url: URL;
  try {
    url = new URL(pagesUrl);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
  return `${url.origin}${url.pathname}#/connect?${new URLSearchParams({ hub: new URL(origin).hostname }).toString()}`;
}
