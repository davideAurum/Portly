/**
 * This browser's old copy (`oldCopy.ts`): found only when the database exists with something in
 * it (and never created by looking), exported as the usual export file straight from storage
 * (nothing written, no tokens), and removed, also while another tab holds it open.
 */
import { IDBFactory } from 'fake-indexeddb';
import { describe, expect, it } from 'vitest';
import { exportOldCopy, findOldCopy, removeOldCopy } from './oldCopy.ts';
import { IndexedDbStorage } from './storage/idb.ts';

const NAME = 'portly-static:/portly/';

async function seed(factory: IDBFactory): Promise<void> {
  const storage = await IndexedDbStorage.open(factory, NAME);
  await storage.applyBatch({
    json: new Map<string, unknown>([
      ['slice:settings', { general: { frostedGlass: true } }],
      ['slice:todoist', { token: 'secret-test-token' }],
    ]),
  });
  storage.close();
}

async function databaseNames(factory: IDBFactory): Promise<string[]> {
  return (await factory.databases()).map((db) => db.name ?? '');
}

describe('findOldCopy', () => {
  it('is false with no IndexedDB, and without the database it does not create one', async () => {
    expect(await findOldCopy({ indexedDB: null })).toBe(false);
    const factory = new IDBFactory();
    expect(await findOldCopy({ indexedDB: factory, name: NAME })).toBe(false);
    expect(await databaseNames(factory)).not.toContain(NAME);
  });

  it('is false for an empty database and true once it holds anything', async () => {
    const factory = new IDBFactory();
    (await IndexedDbStorage.open(factory, NAME)).close();
    expect(await findOldCopy({ indexedDB: factory, name: NAME })).toBe(false);
    await seed(factory);
    expect(await findOldCopy({ indexedDB: factory, name: NAME })).toBe(true);
  });
});

describe('exportOldCopy', () => {
  it('is null without a copy', async () => {
    expect(await exportOldCopy({ indexedDB: new IDBFactory(), name: NAME })).toBeNull();
  });

  it('is the usual export file of the stored data, with no token, and writes nothing', async () => {
    const factory = new IDBFactory();
    await seed(factory);
    const text = await exportOldCopy({ indexedDB: factory, name: NAME, now: () => Date.UTC(2026, 11, 10) });
    const file = JSON.parse(text ?? 'null') as { format: string; exportedAt: string; data: { settings: { general: { frostedGlass: boolean } } } };
    expect(file.format).toBe('portly-export');
    expect(file.exportedAt).toBe('2026-12-10T00:00:00.000Z');
    expect(file.data.settings.general.frostedGlass).toBe(true);
    expect(text).not.toContain('secret-test-token');
    // Read only: no first-run data or anything else was added.
    const storage = await IndexedDbStorage.open(factory, NAME);
    expect(await storage.listJsonKeys()).toEqual(['slice:settings', 'slice:todoist']);
    storage.close();
  });
});

describe('removeOldCopy', () => {
  it('deletes the database', async () => {
    const factory = new IDBFactory();
    await seed(factory);
    expect(await removeOldCopy({ indexedDB: factory, name: NAME })).toBe('removed');
    expect(await databaseNames(factory)).not.toContain(NAME);
    expect(await findOldCopy({ indexedDB: factory, name: NAME })).toBe(false);
  });

  it('a tab that still has it open lets go, and the page there is told to reload', async () => {
    const factory = new IDBFactory();
    await seed(factory);
    const other = await IndexedDbStorage.open(factory, NAME);
    expect(await removeOldCopy({ indexedDB: factory, name: NAME })).toBe('removed');
    expect(other.closedReason).toMatch(/reload this page/);
  });

  it('is removed at once with no IndexedDB', async () => {
    expect(await removeOldCopy({ indexedDB: null })).toBe('removed');
  });
});
