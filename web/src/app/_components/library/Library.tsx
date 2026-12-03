// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import {
  ChevronRight,
  Folder,
  FolderInput,
  FolderPlus,
  Pencil,
  Plus,
  RotateCcw,
  Trash2,
} from "lucide-react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import type { Board } from "../../_lib/board/types";
import { getApp } from "../../_lib/store/account";
import { useStrings } from "../../_lib/i18n";
import { resolveParent, TRASH_DAYS, type LibraryItem, type TrashItem } from "../../_lib/store/library";
import { openPaywall } from "../../_lib/ui/dialogs";
import {
  useAppState,
  useBoardsVersion,
  useIsClient,
  useLibraryItems,
  useTrash,
  useWatchLibrary,
} from "../../_lib/store/useStore";
import { AccountButton } from "../AccountButton";
import { BoardThumbnail } from "../BoardThumbnail";
import { ItemMenu } from "./ItemMenu";
import styles from "./library.module.css";

export const canvasHref = (id: string) => `/c/${encodeURIComponent(id)}`;
export const folderHref = (id: string | null) =>
  id ? `/app?folder=${encodeURIComponent(id)}` : "/app";
export const TRASH_HREF = "/app?trash=1";

const byName = (a: LibraryItem, b: LibraryItem) =>
  a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });

type Dialog =
  | { item: LibraryItem; type: "move" }
  | { item: LibraryItem; type: "delete" }
  | { item: TrashItem; type: "purge" }
  | { type: "empty-trash" }
  | null;

/** The account's library: the single place canvases and folders are changed. */
const library = () => getApp().account!.library;

/** The home page: the account's folders and canvases. */
export function Library() {
  const isClient = useIsClient();
  const items = useLibraryItems();
  const { accountReady: ready, billing, legacyRefused } = useAppState();
  // The boards that are read-only on the free plan (spec §17.8).
  const readOnly = useMemo(
    () => new Set(billing && billing.billing_enabled && !billing.entitled ? (billing.read_only_canvases ?? []) : []),
    [billing]
  );
  useWatchLibrary();
  const router = useRouter();
  const params = useSearchParams();
  const requestedFolder = params.get("folder");
  const showTrash = params.get("trash") === "1";
  const trash = useTrash();
  const { t } = useStrings();

  const byId = useMemo(
    () => new Map(items.map((item) => [item.id, item])),
    [items]
  );
  // A folder that's gone (deleted here or on another device) falls back to
  // the top level rather than showing an empty page.
  const folderId =
    requestedFolder && byId.get(requestedFolder)?.kind === "folder"
      ? requestedFolder
      : null;

  const children = useMemo(() => {
    const inHere = items.filter(
      (item) => resolveParent(item, byId) === folderId
    );
    return {
      canvases: inHere.filter((item) => item.kind === "canvas").sort(byName),
      folders: inHere.filter((item) => item.kind === "folder").sort(byName),
    };
  }, [byId, folderId, items]);

  const trail = useMemo(() => {
    const out: LibraryItem[] = [];
    let id = folderId;
    while (id) {
      const folder = byId.get(id);
      if (!folder || out.includes(folder)) break;
      out.unshift(folder);
      id = resolveParent(folder, byId);
    }
    return out;
  }, [byId, folderId]);

  const [renaming, setRenaming] = useState<string | null>(null);
  const [dialog, setDialog] = useState<Dialog>(null);
  const [dropTarget, setDropTarget] = useState<string | null | undefined>(
    undefined
  );

  const thumbnails = useThumbnails(children.canvases);

  /**
   * Whether the plan has room for `more` canvases; shows the paywall when
   * not. The server decides in the end (its SQL refuses a canvas over the
   * limit); asking first saves making a canvas that would be held back.
   */
  const roomFor = (more: number) => {
    const account = getApp().account!;
    if (account.billing.canAddCanvases(account.library.liveCanvases(), more)) return true;
    openPaywall("canvases");
    return false;
  };

  const newCanvas = () => {
    if (!roomFor(1)) return;
    const id = library().create("canvas", "Untitled board", folderId);
    router.push(canvasHref(id));
  };

  const newFolder = () => {
    setRenaming(library().create("folder", "New folder", folderId));
  };

  const moveInto = (target: string | null) => (event: React.DragEvent) => {
    event.preventDefault();
    setDropTarget(undefined);
    const id = event.dataTransfer.getData("application/x-canvas-item");
    if (id && id !== target && canMoveInto(id, target, byId)) {
      library().update(id, { parentId: target });
    }
  };

  const dropProps = (target: string | null) => ({
    "data-drop": dropTarget === target ? "" : undefined,
    onDragLeave: () => setDropTarget(undefined),
    onDragOver: (event: React.DragEvent) => {
      if (!event.dataTransfer.types.includes("application/x-canvas-item")) {
        return;
      }
      event.preventDefault();
      setDropTarget(target);
    },
    onDrop: moveInto(target),
  });

  const empty =
    children.folders.length === 0 && children.canvases.length === 0;

  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <nav aria-label="Folders" className={styles.breadcrumb}>
          <Link
            className={styles.crumb}
            href={folderHref(null)}
            {...dropProps(null)}
          >
            Boards
          </Link>
          {trail.map((folder) => (
            <span className={styles.crumbGroup} key={folder.id}>
              <ChevronRight aria-hidden="true" size={16} />
              <Link
                aria-current={folder.id === folderId ? "page" : undefined}
                className={styles.crumb}
                href={folderHref(folder.id)}
                {...dropProps(folder.id)}
              >
                {folder.name}
              </Link>
            </span>
          ))}
        </nav>
        <div className={styles.actions}>
          <Link
            aria-current={showTrash ? "page" : undefined}
            className={styles.trashLink}
            data-testid="open-trash"
            href={TRASH_HREF}
            title={t.trash}
          >
            <Trash2 aria-hidden="true" size={17} />
            <span>{t.trash}</span>
            {trash.length > 0 ? <span className={styles.trashCount}>{trash.length}</span> : null}
          </Link>
          <button
            className={styles.secondary}
            disabled={!ready}
            onClick={newFolder}
            type="button"
          >
            <FolderPlus aria-hidden="true" size={17} />
            <span>New folder</span>
          </button>
          <button
            className={styles.primary}
            disabled={!ready}
            onClick={newCanvas}
            type="button"
          >
            <Plus aria-hidden="true" size={17} />
            <span>New board</span>
          </button>
          <div className={styles.syncSlot}>
            {isClient ? <AccountButton /> : null}
          </div>
        </div>
      </header>

      <main className={styles.main}>
        {ready && legacyRefused > 0 && billing && billing.billing_enabled && !billing.entitled && billing.limits.max_canvases !== null ? (
          <div className={styles.notice} data-testid="legacy-not-imported" role="status">
            <p>{t.legacyNotImported(legacyRefused, billing.limits.max_canvases)}</p>
            <button className={styles.secondary} onClick={() => openPaywall("settings")} type="button">
              {t.readOnlySubscribe}
            </button>
          </div>
        ) : null}
        {!ready ? null : showTrash ? (
          <TrashList
            items={trash}
            onEmpty={() => setDialog({ type: "empty-trash" })}
            onPurge={(item) => setDialog({ item, type: "purge" })}
            onRestore={(item) => {
              if (roomFor(library().canvasesIn(item.id))) library().restore(item.id);
            }}
          />
        ) : empty ? (
          <div className={styles.empty}>
            <p>{folderId ? "This folder is empty." : "No boards yet."}</p>
            <button className={styles.primary} onClick={newCanvas} type="button">
              <Plus aria-hidden="true" size={17} />
              <span>New board</span>
            </button>
          </div>
        ) : (
          <ul className={styles.grid}>
            {[...children.folders, ...children.canvases].map((item) => (
              <li
                className={styles.card}
                data-kind={item.kind}
                data-read-only={readOnly.has(item.id) ? "" : undefined}
                draggable={renaming !== item.id}
                key={item.id}
                onDragStart={(event) => {
                  event.dataTransfer.setData(
                    "application/x-canvas-item",
                    item.id
                  );
                  event.dataTransfer.effectAllowed = "move";
                }}
                {...(item.kind === "folder" ? dropProps(item.id) : {})}
              >
                <Link
                  aria-label={item.name}
                  className={styles.cardLink}
                  draggable={false}
                  href={
                    item.kind === "folder"
                      ? folderHref(item.id)
                      : canvasHref(item.id)
                  }
                >
                  <span className={styles.preview}>
                    {item.kind === "folder" ? (
                      <Folder
                        aria-hidden="true"
                        className={styles.folderIcon}
                        size={44}
                        strokeWidth={1.6}
                      />
                    ) : thumbnails.get(item.id) ? (
                      <BoardThumbnail
                        className={styles.thumbnail}
                        content={thumbnails.get(item.id)!}
                      />
                    ) : null}
                  </span>
                </Link>
                <div className={styles.cardFooter}>
                  {renaming === item.id ? (
                    <RenameField
                      initial={item.name}
                      onDone={(name) => {
                        setRenaming(null);
                        if (name && name !== item.name) {
                          library().update(item.id, { name });
                        }
                      }}
                    />
                  ) : (
                    <span className={styles.name} title={item.name}>
                      {item.name}
                    </span>
                  )}
                  {readOnly.has(item.id) ? (
                    <span className={styles.readOnlyBadge} data-testid="read-only-badge">
                      {t.readOnlyBadge}
                    </span>
                  ) : null}
                  <div className={styles.menu}>
                    <ItemMenu closeOnSelect>
                      <button
                        disabled={readOnly.has(item.id)}
                        onClick={() => setRenaming(item.id)}
                        title={readOnly.has(item.id) ? t.readOnlyNoRename : undefined}
                        type="button"
                      >
                        <Pencil aria-hidden="true" size={15} /> Rename
                      </button>
                      <button
                        onClick={() => setDialog({ item, type: "move" })}
                        type="button"
                      >
                        <FolderInput aria-hidden="true" size={15} /> Move to…
                      </button>
                      <button
                        className={styles.danger}
                        onClick={() => setDialog({ item, type: "delete" })}
                        type="button"
                      >
                        <Trash2 aria-hidden="true" size={15} /> Delete
                      </button>
                    </ItemMenu>
                  </div>
                </div>
              </li>
            ))}
          </ul>
        )}
      </main>

      {dialog?.type === "move" ? (
        <MoveDialog
          byId={byId}
          item={dialog.item}
          items={items}
          onClose={() => setDialog(null)}
        />
      ) : null}
      {dialog?.type === "purge" || dialog?.type === "empty-trash" ? (
        <Modal onClose={() => setDialog(null)} title={dialog.type === "purge" ? `${t.deleteNow}?` : `${t.emptyTrash}?`}>
          <p className={styles.dialogText}>
            {dialog.type === "purge" ? t.deleteNowConfirm(dialog.item.name) : t.emptyTrashConfirm}
          </p>
          <div className={styles.dialogActions}>
            <button className={styles.secondary} onClick={() => setDialog(null)} type="button">
              {t.cancel}
            </button>
            <button
              className={styles.destructive}
              data-testid="purge-confirm"
              onClick={() => {
                if (dialog.type === "purge") library().purgeNow(dialog.item.id);
                else library().emptyTrash();
                setDialog(null);
              }}
              type="button"
            >
              {dialog.type === "purge" ? t.deleteNow : t.emptyTrash}
            </button>
          </div>
        </Modal>
      ) : null}
      {dialog?.type === "delete" ? (
        <DeleteDialog
          item={dialog.item}
          items={items}
          onClose={() => setDialog(null)}
        />
      ) : null}
    </div>
  );
}

/** The Trash ("Recently deleted"): restore, delete now, or empty it. */
function TrashList({
  items,
  onEmpty,
  onPurge,
  onRestore,
}: {
  items: TrashItem[];
  onEmpty: () => void;
  onPurge: (item: TrashItem) => void;
  onRestore: (item: TrashItem) => void;
}) {
  const { t } = useStrings();
  // Read once per render of the list; a day's precision is all it shows.
  const [now] = useState(() => Date.now());
  const daysLeft = (item: TrashItem) =>
    Math.max(0, Math.ceil((item.deletedAt + TRASH_DAYS * 24 * 60 * 60 * 1000 - now) / (24 * 60 * 60 * 1000)));
  return (
    <div className={styles.trash} data-testid="trash">
      <div className={styles.trashHead}>
        <div>
          <h1 className={styles.trashTitle}>{t.trash}</h1>
          <p className={styles.trashIntro}>{items.length > 0 ? t.trashIntro : t.trashEmpty}</p>
        </div>
        {items.length > 0 ? (
          <button className={styles.destructive} data-testid="empty-trash" onClick={onEmpty} type="button">
            {t.emptyTrash}
          </button>
        ) : null}
      </div>
      <ul className={styles.trashList}>
        {items.map((item) => (
          <li className={styles.trashRow} data-kind={item.kind} key={item.id}>
            {item.kind === "folder" ? <Folder aria-hidden="true" size={18} /> : <Pencil aria-hidden="true" size={18} />}
            <span className={styles.trashName} title={item.name}>
              {item.name}
              {item.inside > 0 ? ` (+${item.inside})` : ""}
            </span>
            <span className={styles.trashDays}>{t.daysLeft(daysLeft(item))}</span>
            <button className={styles.secondary} onClick={() => onRestore(item)} type="button">
              <RotateCcw aria-hidden="true" size={15} /> {t.restore}
            </button>
            <button className={styles.secondary} onClick={() => onPurge(item)} type="button">
              <Trash2 aria-hidden="true" size={15} /> {t.deleteNow}
            </button>
          </li>
        ))}
      </ul>
    </div>
  );
}

/**
 * The canvases on screen as this device has them, re-read when a stored
 * board changes. The ones it has not looked at lately are caught up with
 * the server in the background, so a canvas drawn on another device gets
 * its picture (and can then be opened offline).
 */
function useThumbnails(canvases: LibraryItem[]) {
  const [snapshots, setSnapshots] = useState(new Map<string, Board>());
  const version = useBoardsVersion();
  const ids = canvases.map((canvas) => canvas.id).join(",");
  useEffect(() => {
    const boards = getApp().account?.boards;
    if (!ids || !boards) return;
    let live = true;
    void Promise.all(
      ids.split(",").map(async (id) => [id, await boards.stored(id).catch(() => null)] as const)
    ).then((loaded) => {
      if (!live) return;
      setSnapshots(new Map(loaded.filter((entry): entry is readonly [string, Board] => entry[1] !== null)));
    });
    return () => {
      live = false;
    };
  }, [ids, version]);
  useEffect(() => {
    if (ids) void getApp().account?.boards.refresh(ids.split(","));
  }, [ids]);
  return snapshots;
}

/** Whether `id` may go into folder `target`: never into itself or below. */
function canMoveInto(
  id: string,
  target: string | null,
  byId: Map<string, LibraryItem>
): boolean {
  let at = target;
  const seen = new Set<string>();
  while (at) {
    if (at === id || seen.has(at)) return false;
    seen.add(at);
    at = byId.get(at)?.parentId ?? null;
  }
  return true;
}

function RenameField({
  initial,
  onDone,
}: {
  initial: string;
  onDone: (name: string | null) => void;
}) {
  const [value, setValue] = useState(initial);
  const doneRef = useRef(false);
  const finish = (name: string | null) => {
    if (doneRef.current) return;
    doneRef.current = true;
    onDone(name);
  };
  return (
    <input
      aria-label="Name"
      autoFocus
      className={styles.renameInput}
      onBlur={() => finish(value.trim() || null)}
      onChange={(event) => setValue(event.target.value)}
      onFocus={(event) => event.target.select()}
      onKeyDown={(event) => {
        if (event.key === "Enter") finish(value.trim() || null);
        if (event.key === "Escape") finish(null);
      }}
      value={value}
    />
  );
}

function Modal({
  children,
  onClose,
  title,
}: {
  children: React.ReactNode;
  onClose: () => void;
  title: string;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    ref.current?.showModal();
  }, []);
  return (
    <dialog
      aria-label={title}
      className={styles.dialog}
      onClick={(event) => {
        if (event.target === ref.current) onClose();
      }}
      onClose={onClose}
      ref={ref}
    >
      <h2 className={styles.dialogTitle}>{title}</h2>
      {children}
    </dialog>
  );
}

function MoveDialog({
  byId,
  item,
  items,
  onClose,
}: {
  byId: Map<string, LibraryItem>;
  item: LibraryItem;
  items: LibraryItem[];
  onClose: () => void;
}) {
  const current = resolveParent(item, byId);
  const pathOf = (folder: LibraryItem) => {
    const names = [folder.name];
    let at = resolveParent(folder, byId);
    while (at && names.length < 32) {
      const parent = byId.get(at);
      if (!parent) break;
      names.unshift(parent.name);
      at = resolveParent(parent, byId);
    }
    return names.join(" / ");
  };
  const targets = items
    .filter(
      (folder) =>
        folder.kind === "folder" && canMoveInto(item.id, folder.id, byId)
    )
    .map((folder) => ({ id: folder.id, label: pathOf(folder) }))
    .sort((a, b) => a.label.localeCompare(b.label));

  const move = (target: string | null) => {
    library().update(item.id, { parentId: target });
    onClose();
  };

  return (
    <Modal onClose={onClose} title={`Move “${item.name}”`}>
      <ul className={styles.moveList}>
        {[{ id: null, label: "Boards (top level)" }, ...targets].map(
          (target) => (
            <li key={target.id ?? "root"}>
              <button
                disabled={target.id === current}
                onClick={() => move(target.id)}
                type="button"
              >
                <Folder aria-hidden="true" size={16} />
                {target.label}
              </button>
            </li>
          )
        )}
      </ul>
      <div className={styles.dialogActions}>
        <button className={styles.secondary} onClick={onClose} type="button">
          Cancel
        </button>
      </div>
    </Modal>
  );
}

function DeleteDialog({
  item,
  items,
  onClose,
}: {
  item: LibraryItem;
  items: LibraryItem[];
  onClose: () => void;
}) {
  const inside = useMemo(() => {
    if (item.kind !== "folder") return 0;
    const doomed = new Set([item.id]);
    for (let grew = true; grew; ) {
      grew = false;
      for (const other of items) {
        if (other.parentId && doomed.has(other.parentId) && !doomed.has(other.id)) {
          doomed.add(other.id);
          grew = true;
        }
      }
    }
    return doomed.size - 1;
  }, [item, items]);
  const { t } = useStrings();

  return (
    <Modal onClose={onClose} title={`Delete “${item.name}”?`}>
      <p className={styles.dialogText} data-testid="delete-text">
        {item.kind === "folder" ? t.toTrashFolder(inside) : t.toTrashCanvas}
      </p>
      <div className={styles.dialogActions}>
        <button className={styles.secondary} onClick={onClose} type="button">
          Cancel
        </button>
        <button
          className={styles.destructive}
          onClick={() => {
            library().remove(item.id);
            onClose();
          }}
          type="button"
        >
          Delete
        </button>
      </div>
    </Modal>
  );
}
