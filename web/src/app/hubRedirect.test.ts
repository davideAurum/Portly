import { describe, expect, it, vi } from 'vitest';
import { PORTLY_API_VERSION } from '@portly/shared';
import { stayKey } from '../localServer/stay.ts';
import { redirectToHub, type HubRedirectDeps } from './hubRedirect.ts';

const HUB = 'https://desk.tail1234.ts.net';

function health(extra: Record<string, unknown> = {}): Response {
  const body = { ok: true, version: '1.0.0', vault: 'ready', app: 'portly', apiVersion: PORTLY_API_VERSION, remote: true, ...extra };
  return new Response(JSON.stringify(body), { headers: { 'Content-Type': 'application/json' } });
}

function setup(overrides: Partial<HubRedirectDeps> & { hash?: string; search?: string } = {}) {
  const replace = vi.fn();
  const replaceState = vi.fn();
  const items = new Map<string, string>();
  const fetch = vi.fn(overrides.fetch ?? (async () => health()));
  const deps: HubRedirectDeps = {
    hub: HUB,
    base: '/portly/',
    location: { hash: overrides.hash ?? '', search: overrides.search ?? '', pathname: '/portly/', replace },
    history: { replaceState, state: null },
    local: { getItem: (k) => items.get(k) ?? null, setItem: (k, v) => void items.set(k, v) },
    framed: false,
    paired: false,
    permission: async () => 'granted',
    ...overrides,
    fetch,
  };
  return { run: () => redirectToHub(deps), deps, replace, replaceState, fetch, items };
}

describe('redirectToHub', () => {
  it.each(['', '#', '#/'])('goes to the main PC from the dashboard (%j)', async (hash) => {
    const t = setup({ hash });
    expect(await t.run()).toBe(true);
    expect(t.fetch.mock.calls[0]?.[0]).toBe(`${HUB}/api/health`);
    expect(t.replace).toHaveBeenCalledWith(`${HUB}/`);
  });

  it.each([
    ['the site has no hub', { hub: '' }],
    ['the page is framed', { framed: true }],
    ['the browser is paired or connected', { paired: true }],
    ['another route is asked for', { hash: '#/connect' }],
    ['a sign-in answers with a code', { search: '?code=a&state=b' }],
    ['a sign-in reports its result', { search: '?oauth=connected' }],
    ['there is no storage', { local: null }],
    ['the browser blocks local network access', { permission: async () => 'denied' as const }],
  ])('stays, without asking the main PC, when %s', async (_case, overrides) => {
    const t = setup(overrides);
    expect(await t.run()).toBe(false);
    expect(t.fetch).not.toHaveBeenCalled();
    expect(t.replace).not.toHaveBeenCalled();
  });

  it('goes to a main PC of another version: that page is served by it', async () => {
    const t = setup({ fetch: async () => health({ apiVersion: PORTLY_API_VERSION + 1 }) });
    expect(await t.run()).toBe(true);
  });

  it('remembers ?stay, takes it out of the address, and stays on later visits', async () => {
    const t = setup({ search: '?oauth=connected&stay', hash: '#/settings/accounts' });
    expect(await t.run()).toBe(false);
    expect(t.items.get(stayKey('/portly/'))).toBe('1');
    expect(t.replaceState).toHaveBeenCalledWith(null, '', '/portly/?oauth=connected#/settings/accounts');
    const later = setup({ local: t.deps.local });
    expect(await later.run()).toBe(false);
    expect(later.fetch).not.toHaveBeenCalled();
  });

  it.each([
    [
      'does not answer',
      async () => {
        throw new TypeError('offline');
      },
    ],
    ['takes this PC for its own', async () => health({ remote: false })],
    ['is not Portly', async () => new Response('<html>', { headers: { 'Content-Type': 'text/html' } })],
  ])('stays when the main PC %s', async (_case, fetch) => {
    const t = setup({ fetch });
    expect(await t.run()).toBe(false);
    expect(t.replace).not.toHaveBeenCalled();
  });
});
