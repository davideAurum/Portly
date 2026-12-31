import { describe, expect, it } from 'vitest';
import { memoryStorage } from './__fixtures__/fakes.ts';
import { forgetHub, hubFromHash, hubLink, hubsKey, readHubs, rememberHub, remoteAddressKey } from './hubs.ts';

const DESK = 'https://desk.tail1234.ts.net';
const pc = (n: number) => `https://pc${n}.tail1234.ts.net`;

describe('remembered main PCs', () => {
  it('keeps the newest first, without repeats, at most five', () => {
    const local = memoryStorage();
    for (let n = 1; n <= 6; n += 1) rememberHub(local, pc(n));
    rememberHub(local, pc(4));
    expect(readHubs(local)).toEqual([pc(4), pc(6), pc(5), pc(3), pc(2)]);
  });

  it('starts from the single address stored before, and a forgotten one stays forgotten', () => {
    const local = memoryStorage();
    local.setItem(remoteAddressKey(), DESK);
    expect(readHubs(local)).toEqual([DESK]);
    forgetHub(local, DESK);
    expect(readHubs(local)).toEqual([]);
  });

  it('drops anything it would not accept from the field', () => {
    const local = memoryStorage();
    local.setItem(hubsKey(), JSON.stringify([DESK, 'https://evil.example', 7, `${DESK}/x`, DESK]));
    expect(readHubs(local)).toEqual([DESK]);
    local.setItem(hubsKey(), '{not json');
    expect(readHubs(local)).toEqual([]);
  });

  it('is empty when the browser gives no storage', () => {
    expect(() => rememberHub(null, DESK)).not.toThrow();
    expect(readHubs(null)).toEqual([]);
  });
});

describe('the link to a main PC', () => {
  it('round-trips through the site address', () => {
    const link = hubLink('https://site.example/portly/', DESK);
    expect(link).toBe('https://site.example/portly/#/connect?hub=desk.tail1234.ts.net');
    expect(hubFromHash(new URL(link!).hash)).toBe(DESK);
  });

  it('is not made without a usable address', () => {
    expect(hubLink(null, DESK)).toBeNull();
    expect(hubLink('https://site.example/portly/', null)).toBeNull();
    expect(hubLink('https://site.example/portly/', 'https://pc.tailnet.example')).toBeNull();
    expect(hubLink('javascript:alert(1)', DESK)).toBeNull();
  });

  it('reads nothing from other hashes or bad values', () => {
    for (const hash of ['', '#/connect', '#/connect?hub=', '#/connect?hub=evil.example', '#/settings/devices?hub=desk.tail1234.ts.net']) {
      expect(hubFromHash(hash), hash).toBeNull();
    }
  });
});
