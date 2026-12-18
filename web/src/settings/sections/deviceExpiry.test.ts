import { describe, expect, it } from 'vitest';
import { daysUntilIdleExpiry, expiryText } from './deviceExpiry.ts';

const DAY = 86_400_000;
const NOW = Date.parse('2026-12-17T12:00:00Z');
const device = (usedDaysAgo: number | null, current = false) => ({
  createdAt: new Date(NOW - 40 * DAY).toISOString(),
  lastUsedAt: usedDaysAgo === null ? null : new Date(NOW - usedDaysAgo * DAY).toISOString(),
  current,
});

describe('daysUntilIdleExpiry', () => {
  it('stays quiet until the last week', () => {
    expect(daysUntilIdleExpiry(device(1), NOW)).toBeNull();
    expect(daysUntilIdleExpiry(device(22), NOW)).toBeNull();
  });

  it('counts the whole days left in the last week, and 0 under a day', () => {
    expect(daysUntilIdleExpiry(device(24), NOW)).toBe(6);
    expect(daysUntilIdleExpiry(device(29.5), NOW)).toBe(0);
  });

  it('never warns for the device whose page this is, and counts from connecting when never used', () => {
    expect(daysUntilIdleExpiry(device(28, true), NOW)).toBeNull();
    expect(daysUntilIdleExpiry({ createdAt: new Date(NOW - 27 * DAY).toISOString(), lastUsedAt: null, current: false }, NOW)).toBe(3);
  });

  it('reads out the days', () => {
    expect(expiryText(0)).toBe('Disconnects within a day unless used');
    expect(expiryText(1)).toBe('Disconnects in 1 day unless used');
    expect(expiryText(5)).toBe('Disconnects in 5 days unless used');
  });
});
