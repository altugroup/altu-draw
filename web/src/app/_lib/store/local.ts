// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The device's copy of one account: library, boards, stickers, cached image
 * files and the outbox of changes not yet sent (docs/PLAN.md §5 "Offline").
 *
 * One IndexedDB database per account, `altu-draw:<user id>`, with six
 * key → value stores. Where IndexedDB is missing or refuses (some private
 * windows) — and in unit tests — everything lives in memory instead.
 */

export const STORES = ["meta", "nodes", "boards", "outbox", "stickers", "files"] as const;
export type StoreName = (typeof STORES)[number];

/** One entry of an atomic write; `value: undefined` deletes the key. */
export type Write = { key: string; store: StoreName; value: unknown };

export interface LocalDb {
  /** Every entry of a store, in key order. */
  all<T>(store: StoreName): Promise<{ key: string; value: T }[]>;
  /** Delete the whole database (sign-out). */
  destroy(): Promise<void>;
  get<T>(store: StoreName, key: string): Promise<T | undefined>;
  keys(store: StoreName): Promise<string[]>;
  /** Several writes at once, all or nothing. */
  write(writes: Write[]): Promise<void>;
}

export const DB_PREFIX = "altu-draw:";
export const dbNameFor = (userId: string) => `${DB_PREFIX}${userId}`;

export class MemoryDb implements LocalDb {
  private readonly stores = new Map<StoreName, Map<string, unknown>>(STORES.map((name) => [name, new Map()]));

  async all<T>(store: StoreName) {
    const map = this.stores.get(store)!;
    return [...map.keys()].sort().map((key) => ({ key, value: map.get(key) as T }));
  }

  async destroy() {
    for (const map of this.stores.values()) map.clear();
  }

  async get<T>(store: StoreName, key: string) {
    return this.stores.get(store)!.get(key) as T | undefined;
  }

  async keys(store: StoreName) {
    return [...this.stores.get(store)!.keys()].sort();
  }

  async write(writes: Write[]) {
    for (const { key, store, value } of writes) {
      if (value === undefined) this.stores.get(store)!.delete(key);
      else this.stores.get(store)!.set(key, value);
    }
  }
}

const request = <T>(req: IDBRequest<T>) =>
  new Promise<T>((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });

export class IndexedDb implements LocalDb {
  private constructor(
    private readonly name: string,
    private db: IDBDatabase
  ) {}

  /** Open (creating if needed); null where IndexedDB is unavailable. */
  static open(name: string): Promise<IndexedDb | null> {
    return new Promise((resolve) => {
      try {
        const req = indexedDB.open(name, 1);
        req.onupgradeneeded = () => {
          for (const store of STORES) {
            if (!req.result.objectStoreNames.contains(store)) req.result.createObjectStore(store);
          }
        };
        req.onsuccess = () => {
          // Another tab deleting the database (sign-out) must not be blocked.
          req.result.onversionchange = () => req.result.close();
          resolve(new IndexedDb(name, req.result));
        };
        req.onerror = () => resolve(null);
        req.onblocked = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
  }

  async all<T>(store: StoreName) {
    const os = this.db.transaction(store, "readonly").objectStore(store);
    const [keys, values] = await Promise.all([request(os.getAllKeys()), request(os.getAll())]);
    return keys.map((key, index) => ({ key: String(key), value: values[index] as T }));
  }

  destroy() {
    this.db.close();
    return new Promise<void>((resolve) => {
      const req = indexedDB.deleteDatabase(this.name);
      req.onsuccess = () => resolve();
      req.onerror = () => resolve();
      req.onblocked = () => resolve();
    });
  }

  async get<T>(store: StoreName, key: string) {
    return (await request(this.db.transaction(store, "readonly").objectStore(store).get(key))) as T | undefined;
  }

  async keys(store: StoreName) {
    const keys = await request(this.db.transaction(store, "readonly").objectStore(store).getAllKeys());
    return keys.map(String);
  }

  write(writes: Write[]) {
    if (writes.length === 0) return Promise.resolve();
    return new Promise<void>((resolve, reject) => {
      const tx = this.db.transaction([...new Set(writes.map((entry) => entry.store))], "readwrite");
      for (const { key, store, value } of writes) {
        if (value === undefined) tx.objectStore(store).delete(key);
        else tx.objectStore(store).put(value, key);
      }
      tx.oncomplete = () => resolve();
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error);
    });
  }
}

/** The account's database, or an in-memory stand-in for this session. */
export async function openLocalDb(userId: string): Promise<LocalDb> {
  if (typeof indexedDB === "undefined") return new MemoryDb();
  return (await IndexedDb.open(dbNameFor(userId))) ?? new MemoryDb();
}
