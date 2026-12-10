/**
 * "On this PC" values: a setting that every browser shares (in `settings`, kept by the backend)
 * can be overridden for one PC. Portly knows browsers, not PCs, so the override is kept in this
 * browser's localStorage, under its own `portly:` key, and every Portly tab of this address
 * follows it (ROADMAP B.11, docs/design/one-sign-in.md). A missing, unreadable or malformed value
 * means "no override"; nothing here throws.
 */
import { useSyncExternalStore } from 'react';

export interface ThisPcValue<T> {
  readonly key: string;
  /** This browser's override, or null (none). */
  read(storage?: Pick<Storage, 'getItem'>): T | null;
  /** Saves an override (null removes it); every tab of this address follows. */
  write(value: T | null, storage?: Pick<Storage, 'setItem' | 'removeItem'>): void;
  /** The override, kept current across this page and other tabs. */
  use(): T | null;
}

function safeLocalStorage(): Storage | undefined {
  try {
    return window.localStorage;
  } catch {
    return undefined;
  }
}

/**
 * One override under `key`. `parse` turns the stored string into a value (null: not one);
 * `serialize` does the reverse. Values are compared by their stored string, so `use()` returns
 * the same object until the stored string changes.
 */
export function thisPcValue<T>(key: string, parse: (raw: string) => T | null, serialize: (value: T) => string): ThisPcValue<T> {
  const listeners = new Set<() => void>();
  let cachedRaw: string | null = null;
  let cachedValue: T | null = null;

  const readRaw = (storage: Pick<Storage, 'getItem'> | undefined): string | null => {
    try {
      return storage?.getItem(key) ?? null;
    } catch {
      return null;
    }
  };
  const parseRaw = (raw: string | null): T | null => {
    if (raw === null) return null;
    try {
      return parse(raw);
    } catch {
      return null;
    }
  };
  const snapshot = (): T | null => {
    const raw = readRaw(safeLocalStorage());
    if (raw !== cachedRaw) {
      cachedRaw = raw;
      cachedValue = parseRaw(raw);
    }
    return cachedValue;
  };
  const subscribe = (listener: () => void): (() => void) => {
    listeners.add(listener);
    // Other tabs of this address change it through localStorage.
    const onStorage = (event: StorageEvent) => {
      if (event.key === key || event.key === null) listener();
    };
    window.addEventListener('storage', onStorage);
    return () => {
      listeners.delete(listener);
      window.removeEventListener('storage', onStorage);
    };
  };

  return {
    key,
    read: (storage = safeLocalStorage()) => parseRaw(readRaw(storage)),
    write: (value, storage = safeLocalStorage()) => {
      try {
        if (value === null) storage?.removeItem(key);
        else storage?.setItem(key, serialize(value));
      } catch {
        // Storage is full or blocked: nothing is saved and the override stays as it was.
      }
      for (const listener of listeners) listener();
    },
    use: () => useSyncExternalStore(subscribe, snapshot, () => null),
  };
}
