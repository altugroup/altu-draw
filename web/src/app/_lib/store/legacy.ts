// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BoardImage, FileRef, Stroke, TextBox } from "../board/types";
import { isGeometry } from "../board/validate";
import { idFromLegacy } from "../codec/ids";
import { toRecordSet, type RecordMap } from "../codec/records";
import type { CodecItem, LiveRecord, RecordSet } from "../codec/types";
import type { Sticker } from "../stickers";
import { uuidFromName } from "./bytes";
import type { NodeRow } from "./remote";

/**
 * Data from before accounts (spec/board-format.md §3.2): the library, boards
 * and stickers the web app kept in the IndexedDB database `altu-canvas`, with
 * UUID item ids, no stroke precision and pictures as data URLs.
 *
 * It is imported into the account that first signs in on the device, once.
 * Every id is derived from the old one, and row ids from the account and the
 * old id, so two devices importing the same data make the same rows and the
 * same items: the copies merge instead of doubling. The old database is
 * never changed or deleted.
 */

export const LEGACY_DB = "altu-canvas";

type LegacyMeta = { c: number; id: string; k: string; oc: number; op: string; p: string; x?: 1 };

export type LegacyBoard = {
  meta: { clock: number; records: LegacyMeta[] } | null;
  snapshot: { images?: unknown[]; strokes?: unknown[]; texts?: unknown[] } | null;
};

export type LegacyLibraryRecord = {
  c: number;
  d?: { createdAt: number; name: string; parentId: string | null };
  id: string;
  k: "folder" | "canvas";
  x?: 1;
};

export type LegacyData = {
  boards: Map<string, LegacyBoard>;
  library: LegacyLibraryRecord[];
  stickers: unknown[];
};

/** Turns a picture's data URL into a stored file; null if it cannot be read. */
export type ImageConverter = (src: string) => Promise<FileRef | null>;

/** The device that "wrote" items the old metadata does not know. */
const LEGACY_DEVICE = idFromLegacy("legacy-import");

const isObj = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null;
const isNum = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);

function legacyStroke(raw: unknown): Stroke | null {
  if (!isObj(raw) || typeof raw.id !== "string" || !isGeometry(raw.geometry)) return null;
  // Old boards could hold the neon brush, which was removed before launch:
  // its strokes come in as pen.
  const brush = raw.brush === "neon" ? "pen" : raw.brush;
  if ((brush !== "pen" && brush !== "highlighter") || typeof raw.color !== "string") return null;
  if (!isNum(raw.width) || raw.width <= 0 || !isNum(raw.opacity)) return null;
  return {
    brush,
    color: raw.color,
    ...(typeof raw.fill === "string" ? { fill: raw.fill } : {}),
    geometry: raw.geometry,
    id: idFromLegacy(raw.id),
    opacity: raw.opacity,
    // No precision: the encoder infers one from the geometry (§4.4).
    width: raw.width,
  };
}

function legacyText(raw: unknown): TextBox | null {
  if (!isObj(raw) || typeof raw.id !== "string" || typeof raw.text !== "string" || typeof raw.color !== "string") return null;
  const { fontSize, height, width, x, y } = raw;
  if (![fontSize, height, width, x, y].every(isNum)) return null;
  return { color: raw.color, fontSize, height, id: idFromLegacy(raw.id), text: raw.text, width, x, y } as TextBox;
}

async function legacyImage(raw: unknown, convert: ImageConverter): Promise<BoardImage | null> {
  if (!isObj(raw) || typeof raw.id !== "string" || typeof raw.src !== "string") return null;
  const { height, order, width, x, y } = raw;
  if (![height, order, width, x, y].every(isNum)) return null;
  const file = await convert(raw.src);
  if (!file) return null;
  return {
    file,
    height,
    id: idFromLegacy(raw.id),
    layer: raw.layer === "front" ? "front" : "behind",
    order,
    width,
    x,
    y,
  } as BoardImage;
}

/** An old board as records in the new model, stamps kept. */
export async function legacyBoardRecords(board: LegacyBoard, convert: ImageConverter): Promise<RecordSet> {
  const items = new Map<string, CodecItem>();
  for (const raw of board.snapshot?.strokes ?? []) {
    const d = legacyStroke(raw);
    if (d) items.set(d.id, { d, id: d.id, k: "stroke" });
  }
  for (const raw of board.snapshot?.texts ?? []) {
    const d = legacyText(raw);
    if (d) items.set(d.id, { d, id: d.id, k: "text" });
  }
  for (const raw of board.snapshot?.images ?? []) {
    const d = await legacyImage(raw, convert);
    if (d) items.set(d.id, { d, id: d.id, k: "image" });
  }

  const map: RecordMap = new Map();
  let clock = 0;
  for (const meta of board.meta?.records ?? []) {
    if (!isObj(meta) || typeof meta.id !== "string" || !isNum(meta.c)) continue;
    const id = idFromLegacy(meta.id);
    const c = Math.max(0, Math.floor(meta.c));
    const p = idFromLegacy(String(meta.p));
    clock = Math.max(clock, c);
    if (meta.x === 1) {
      map.set(id, { c, id, p, x: 1 });
      continue;
    }
    const item = items.get(id);
    if (!item) continue;
    const oc = Math.min(c, isNum(meta.oc) ? Math.max(0, Math.floor(meta.oc)) : c);
    map.set(id, { ...item, c, oc, op: idFromLegacy(String(meta.op)), p } as LiveRecord);
  }
  // Items the metadata does not know (a board from before sync): written
  // once by a fixed device, in list order, after everything else.
  for (const item of items.values()) {
    if (map.has(item.id)) continue;
    clock += 1;
    map.set(item.id, { ...item, c: clock, oc: clock, op: LEGACY_DEVICE, p: LEGACY_DEVICE } as LiveRecord);
  }
  return toRecordSet(map);
}

/** The row id an old library entry gets in this account. */
export const legacyNodeId = (userId: string, oldId: string) => uuidFromName(`${userId}:legacy-node:${oldId}`);
export const legacyStickerId = (userId: string, oldId: string) => uuidFromName(`${userId}:legacy-sticker:${oldId}`);

/**
 * The old library's live entries as rows, parents before children. Returns
 * the new id of every old id.
 */
export function legacyNodes(library: LegacyLibraryRecord[], userId: string): { ids: Map<string, string>; rows: NodeRow[] } {
  const live = library.filter((record) => isObj(record) && !record.x && isObj(record.d) && typeof record.id === "string");
  const byId = new Map(live.map((record) => [record.id, record]));
  const ids = new Map(live.map((record) => [record.id, legacyNodeId(userId, record.id)]));
  const rows: NodeRow[] = [];
  const done = new Set<string>();
  const add = (record: LegacyLibraryRecord, trail: Set<string>) => {
    if (done.has(record.id)) return;
    const data = record.d!;
    let parent = data.parentId ? byId.get(data.parentId) : undefined;
    // A parent that is gone, not a folder, or part of a loop: top level.
    if (parent && (parent.k !== "folder" || trail.has(parent.id))) parent = undefined;
    if (parent) add(parent, new Set([...trail, record.id]));
    done.add(record.id);
    const at = new Date(isNum(data.createdAt) ? data.createdAt : 0).toISOString();
    rows.push({
      created_at: at,
      deleted: false,
      id: ids.get(record.id)!,
      kind: record.k === "folder" ? "folder" : "canvas",
      name: String(data.name ?? "").slice(0, 500),
      parent_id: parent ? ids.get(parent.id)! : null,
      sort_order: rows.length + 1,
      updated_at: at,
    });
  };
  for (const record of live) add(record, new Set());
  return { ids, rows };
}

/** An old sticker in the new model (new row id, converted items). */
export async function legacySticker(raw: unknown, userId: string, convert: ImageConverter): Promise<Sticker | null> {
  if (!isObj(raw) || typeof raw.id !== "string" || !isNum(raw.width) || !isNum(raw.height)) return null;
  const strokes = (Array.isArray(raw.strokes) ? raw.strokes : []).map(legacyStroke).filter((item): item is Stroke => !!item);
  const texts = (Array.isArray(raw.texts) ? raw.texts : []).map(legacyText).filter((item): item is TextBox => !!item);
  const images: BoardImage[] = [];
  for (const image of Array.isArray(raw.images) ? raw.images : []) {
    const converted = await legacyImage(image, convert);
    if (converted) images.push(converted);
  }
  return {
    createdAt: isNum(raw.createdAt) ? raw.createdAt : 0,
    height: raw.height,
    id: legacyStickerId(userId, raw.id),
    images,
    number: isNum(raw.number) && raw.number > 0 ? Math.floor(raw.number) : 0,
    strokes,
    texts,
    width: raw.width,
  };
}

// ── Reading the old database (browser) ─────────────────────────────────

const request = <T>(req: IDBRequest<T>) =>
  new Promise<T>((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });

/** The old database's contents, or null when this device has none. */
export async function readLegacyDb(): Promise<LegacyData | null> {
  if (typeof indexedDB === "undefined") return null;
  // Opening a database that does not exist would create it.
  if (typeof indexedDB.databases === "function") {
    const known = await indexedDB.databases().catch(() => []);
    if (!known.some((entry) => entry.name === LEGACY_DB)) return null;
  }
  const db = await new Promise<IDBDatabase | null>((resolve) => {
    const req = indexedDB.open(LEGACY_DB);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => resolve(null);
    req.onblocked = () => resolve(null);
  });
  if (!db) return null;
  try {
    const names = ["kv", "boardMeta", "boardSnapshot"];
    if (!names.every((name) => db.objectStoreNames.contains(name))) return null;
    const tx = db.transaction(names, "readonly");
    const [library, stickers, metaKeys, metas, snapshotKeys, snapshots] = await Promise.all([
      request(tx.objectStore("kv").get("library")),
      request(tx.objectStore("kv").get("stickers")),
      request(tx.objectStore("boardMeta").getAllKeys()),
      request(tx.objectStore("boardMeta").getAll()),
      request(tx.objectStore("boardSnapshot").getAllKeys()),
      request(tx.objectStore("boardSnapshot").getAll()),
    ]);
    const boards = new Map<string, LegacyBoard>();
    snapshotKeys.forEach((key, index) => boards.set(String(key), { meta: null, snapshot: snapshots[index] }));
    metaKeys.forEach((key, index) => {
      const board = boards.get(String(key)) ?? { meta: null, snapshot: null };
      board.meta = metas[index];
      boards.set(String(key), board);
    });
    return {
      boards,
      library: Array.isArray(library?.records) ? library.records : [],
      stickers: Array.isArray(stickers) ? stickers : [],
    };
  } catch {
    return null;
  } finally {
    db.close();
  }
}
