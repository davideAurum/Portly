/**
 * This browser's own copy of Portly (the in-browser backend's database, `STATIC_DB_NAME`) as seen
 * from a page that uses Portly on the main PC (B.11 phase 2, ARCHITECTURE §16). Such a page never
 * runs the in-browser backend, so its copy is old: the owner's answer of 2026-12-09 is that it
 * goes, after an export offered once. Settings -> Import & export offers it
 * (`settings/sections/OldCopyCard.tsx`); nothing here runs on its own.
 *
 * - {@link findOldCopy}: whether the database exists and holds anything. It never creates it (an
 *   open that would is aborted).
 * - {@link exportOldCopy}: the same export file Settings -> Export makes on a browser-backend page
 *   (`buildExport`), read straight from the stored data: no first-run data, no backend start-up, no
 *   launch pad sync, no messages to other tabs. Tokens and sign-ins are never part of it.
 * - {@link removeOldCopy}: deletes the database. An open connection in another tab (a page still
 *   on this browser's copy) closes itself when asked (`IndexedDbStorage`'s `onversionchange`) and
 *   that page asks for a reload; if one does not, the browser finishes the delete once it is gone.
 *
 * Imported dynamically by the card, so none of it reaches the server build's bundle.
 */
import { AssetRegistry } from './assets.ts';
import { defaultAppUrl, type StaticContext } from './context.ts';
import { buildExport } from './handlers/transfer.ts';
import { StaticState } from './state.ts';
import { IndexedDbStorage, STATIC_DB_NAME } from './storage/idb.ts';

/** How long {@link removeOldCopy} waits for other tabs to let go before it reports `pending`. */
export const REMOVE_WAIT_MS = 10_000;

export interface OldCopyOptions {
  /** The browser's IndexedDB (null: none, so there is no copy). */
  indexedDB?: IDBFactory | null;
  name?: string;
  now?: () => number;
}

function factoryOf(options: OldCopyOptions): IDBFactory | null {
  if (options.indexedDB !== undefined) return options.indexedDB;
  return typeof indexedDB === 'undefined' ? null : indexedDB;
}

function wrap<T>(req: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error ?? new Error('IndexedDB request failed'));
  });
}

/** Opens a database only when it exists (an open that would create it is aborted); null when missing. */
function openExisting(factory: IDBFactory, name: string): Promise<IDBDatabase | null> {
  return new Promise((resolve, reject) => {
    const req = factory.open(name);
    let missing = false;
    req.onupgradeneeded = () => {
      missing = true;
      req.transaction?.abort();
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => (missing ? resolve(null) : reject(req.error ?? new Error('IndexedDB open failed')));
    req.onblocked = () => reject(new Error('IndexedDB open blocked by another tab'));
  });
}

/** True when this browser holds its own copy with anything in it. Never creates the database. */
export async function findOldCopy(options: OldCopyOptions = {}): Promise<boolean> {
  const factory = factoryOf(options);
  if (factory === null) return false;
  const db = await openExisting(factory, options.name ?? STATIC_DB_NAME);
  if (db === null) return false;
  try {
    const stores = Array.from(db.objectStoreNames);
    if (stores.length === 0) return false;
    const tx = db.transaction(stores, 'readonly');
    for (const store of stores) {
      if ((await wrap(tx.objectStore(store).count())) > 0) return true;
    }
    return false;
  } finally {
    db.close();
  }
}

/** The export file of this browser's copy, as the JSON text to save (null when there is no copy). */
export async function exportOldCopy(options: OldCopyOptions = {}): Promise<string | null> {
  if (!(await findOldCopy(options))) return null;
  const factory = factoryOf(options);
  if (factory === null) return null;
  const storage = await IndexedDbStorage.open(factory, options.name ?? STATIC_DB_NAME);
  const state = new StaticState(storage, { channel: null });
  try {
    await state.loadAll();
    const assets = new AssetRegistry({ createObjectUrl: () => '', revokeObjectUrl: () => {} });
    const ctx: StaticContext = {
      state,
      assets,
      version: __APP_VERSION__,
      now: options.now ?? (() => Date.now()),
      newId: () => globalThis.crypto.randomUUID(),
      appUrl: defaultAppUrl(),
    };
    return JSON.stringify(await buildExport(ctx), null, 2);
  } finally {
    state.close();
    storage.close();
  }
}

/**
 * Deletes this browser's copy: `removed`, or `pending` when another tab still holds it open after
 * {@link REMOVE_WAIT_MS} (the browser deletes it once that tab lets go). Rejects when the browser
 * refuses.
 */
export function removeOldCopy(options: OldCopyOptions = {}): Promise<'removed' | 'pending'> {
  const factory = factoryOf(options);
  if (factory === null) return Promise.resolve('removed');
  return new Promise((resolve, reject) => {
    const req = factory.deleteDatabase(options.name ?? STATIC_DB_NAME);
    let timer: ReturnType<typeof setTimeout> | null = null;
    const done = (): void => {
      if (timer !== null) clearTimeout(timer);
    };
    req.onsuccess = () => {
      done();
      resolve('removed');
    };
    req.onerror = () => {
      done();
      reject(req.error ?? new Error('IndexedDB delete failed'));
    };
    req.onblocked = () => {
      timer ??= setTimeout(() => resolve('pending'), REMOVE_WAIT_MS);
    };
  });
}
