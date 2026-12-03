// SPDX-License-Identifier: AGPL-3.0-or-later

import { randomId } from "../codec/ids";
import type { LocalDb } from "./local";

/**
 * The device id this tab stamps its changes with (spec/board-format.md §3):
 * 8 random bytes. It appears only in records' stamps, where all that matters
 * is that two writers never share one.
 *
 * An id belongs to **one account on this device** and never outlives it: the
 * (short) list of ids is kept in the account's own database on the device
 * (`meta` → `devices`), which sign-out deletes. So a new sign-in — by the
 * same person or by the next one on a shared computer — starts with fresh
 * random ids, and nothing that identifies the device is left in
 * localStorage or carried from one account's boards into another's.
 *
 * Two tabs writing with the same id and separate clocks could give two
 * different changes the same stamp, and then neither would win. So a tab
 * holds a Web Lock on the id it uses; a second tab open at the same time
 * takes another id from the account's list, creating one only when all are
 * in use.
 */

const DEVICES_KEY = "devices";

/** Keys of earlier versions that held a device identifier; removed on start. */
export const OLD_DEVICE_KEYS = ["altu-draw.devices", "canvas.sync.device", "canvas.sync.room"];

/** Remove device identifiers earlier versions left in localStorage. */
export function forgetOldDeviceIds() {
  try {
    for (const key of OLD_DEVICE_KEYS) window.localStorage.removeItem(key);
  } catch {
    // Blocked storage: nothing was kept either.
  }
}

async function readIds(db: LocalDb): Promise<string[]> {
  const value = await db.get<unknown>("meta", DEVICES_KEY).catch(() => undefined);
  return Array.isArray(value) ? value.filter((id): id is string => typeof id === "string" && /^[0-9a-f]{16}$/.test(id)) : [];
}

const held = new WeakMap<LocalDb, Promise<string>>();

/** The device id for this tab and account. The same promise on every call. */
export function acquireDeviceId(db: LocalDb): Promise<string> {
  let promise = held.get(db);
  if (!promise) {
    promise = acquire(db);
    held.set(db, promise);
  }
  return promise;
}

async function acquire(db: LocalDb): Promise<string> {
  const ids = await readIds(db);
  const add = async (id: string) => {
    await db.write([{ key: DEVICES_KEY, store: "meta", value: [...(await readIds(db)), id] }]).catch(() => {});
    return id;
  };
  const locks = typeof navigator !== "undefined" ? navigator.locks : undefined;
  if (!locks) return ids[0] ?? add(randomId());
  const take = (id: string) =>
    new Promise<boolean>((resolve) => {
      void locks
        .request(`altu-draw-device-${id}`, { ifAvailable: true }, (lock) => {
          resolve(lock !== null);
          // Held until the tab goes away.
          return lock ? new Promise<void>(() => {}) : undefined;
        })
        .catch(() => resolve(true));
    });
  for (const id of ids) {
    if (await take(id)) return id;
  }
  const created = await add(randomId());
  await take(created);
  return created;
}
