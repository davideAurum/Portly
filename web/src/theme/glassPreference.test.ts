import { act, renderHook } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';
import { FROSTED_GLASS_KEY, effectiveFrostedGlass, frostedGlassOverride } from './glassPreference.ts';

describe('frosted glass: the shared setting and this PC', () => {
  afterEach(() => {
    window.localStorage.removeItem(FROSTED_GLASS_KEY);
  });

  it('follows the shared setting unless this PC overrides it', () => {
    expect(effectiveFrostedGlass(undefined, null)).toBe(false);
    expect(effectiveFrostedGlass(true, null)).toBe(true);
    expect(effectiveFrostedGlass(true, false)).toBe(false);
    expect(effectiveFrostedGlass(false, true)).toBe(true);
  });

  it('stores on and off for this PC, and removes the key for "same as every PC"', () => {
    expect(frostedGlassOverride.read()).toBeNull();
    frostedGlassOverride.write(true);
    expect(window.localStorage.getItem(FROSTED_GLASS_KEY)).toBe('1');
    expect(frostedGlassOverride.read()).toBe(true);
    frostedGlassOverride.write(false);
    expect(window.localStorage.getItem(FROSTED_GLASS_KEY)).toBe('0');
    expect(frostedGlassOverride.read()).toBe(false);
    frostedGlassOverride.write(null);
    expect(window.localStorage.getItem(FROSTED_GLASS_KEY)).toBeNull();
  });

  it('keeps a browser that had it on (the old per-browser "1") on, as this PC\'s override', () => {
    window.localStorage.setItem(FROSTED_GLASS_KEY, '1');
    expect(effectiveFrostedGlass(false, frostedGlassOverride.read())).toBe(true);
  });

  it('counts unreadable, unwritable or unknown storage as no override and never throws', () => {
    const broken = {
      getItem: () => {
        throw new Error('blocked');
      },
      setItem: () => {
        throw new Error('full');
      },
      removeItem: () => {
        throw new Error('blocked');
      },
    };
    expect(frostedGlassOverride.read(broken)).toBeNull();
    expect(() => frostedGlassOverride.write(true, broken)).not.toThrow();
    expect(frostedGlassOverride.read({ getItem: () => 'yes' })).toBeNull();
  });

  it('keeps the hook current for this page and for other tabs', () => {
    const { result } = renderHook(() => frostedGlassOverride.use());
    expect(result.current).toBeNull();
    act(() => frostedGlassOverride.write(true));
    expect(result.current).toBe(true);

    // Another tab went back to "same as every PC".
    act(() => {
      window.localStorage.removeItem(FROSTED_GLASS_KEY);
      window.dispatchEvent(new StorageEvent('storage', { key: FROSTED_GLASS_KEY }));
    });
    expect(result.current).toBeNull();
  });
});
