// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import {
  Check,
  ChevronRight,
  Folder,
  FolderInput,
  FolderPlus,
  ListChecks,
  Pencil,
  Plus,
  RotateCcw,
  Trash2,
  Users,
} from "lucide-react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { flushSync } from "react-dom";
import { backgroundForNewBoard } from "../../_lib/board/lastBackground";
import type { Board } from "../../_lib/board/types";
import { pendingKey } from "../../_lib/share/pendingLink";
import { SHARE_STRINGS, useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { useSharing } from "../../_lib/store/useShare";
import { useStrings } from "../../_lib/i18n";
import { resolveParent, TRASH_DAYS, type LibraryItem, type TrashItem } from "../../_lib/store/library";
import { dropVerdict, movePlan, selectionRoots, selectRange, toggleSelected } from "../../_lib/store/librarySelection";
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
import { BrandMark } from "../BrandMark";
import { ShareDialog, type ShareTarget } from "../share/ShareDialog";
import { SHARED_HREF, SharedFolderOpen } from "../share/SharedOpen";
import shareStyles from "../share/share.module.css";
import { ItemMenu } from "./ItemMenu";
import styles from "./library.module.css";

export const canvasHref = (id: string) => `/c/${encodeURIComponent(id)}`;
export const folderHref = (id: string | null) =>
  id ? `/app?folder=${encodeURIComponent(id)}` : "/app";
export const TRASH_HREF = "/app?trash=1";

/** The drag type of library items: the ids dragged, one per line. */
const DRAG_TYPE = "application/x-canvas-item";
/** How long a dragged pile hovers over a folder before the folder opens. */
const SPRING_OPEN_MS = 700;
/** How long the Undo toast stays. */
const TOAST_MS = 6000;
/** The drop target id of the Recently deleted link. */
const TRASH_TARGET = "\u0000trash";

const byName = (a: LibraryItem, b: LibraryItem) =>
  a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });

const reducedMotion = () =>
  typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

/**
 * A change to the library with the cards gliding to their new places (a
 * view transition); at once with reduced motion or without the API.
 */
function animated(change: () => void) {
  const start = (document as Document & { startViewTransition?: (update: () => void) => unknown }).startViewTransition;
  if (reducedMotion() || !start) {
    change();
    return;
  }
  start.call(document, () => flushSync(change));
}

type Dialog =
  | { ids: string[]; type: "move" }
  | { item: LibraryItem; type: "delete" }
  | { ids: string[]; type: "delete-many" }
  | { item: TrashItem; type: "purge" }
  | { type: "empty-trash" }
  | null;

/** The note at the bottom: what was just deleted, with Undo; or why a drop was refused. */
type Toast = { key: number; text: string; undo?: string[] };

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
  const s = useShareStrings();
  // Sharing (spec/collaboration.md §1): everything below is hidden while it is off.
  const sharing = useSharing();
  const sharingOn = sharing?.enabled === true;
  const [shareTarget, setShareTarget] = useState<ShareTarget | null>(null);
  const [moveShared, setMoveShared] = useState<{ folder: string; ids: string[]; target: string } | null>(null);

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

  /** How many items sit directly in each folder (the count on a folder card). */
  const counts = useMemo(() => {
    const out = new Map<string, number>();
    for (const item of items) {
      const parent = resolveParent(item, byId);
      if (parent) out.set(parent, (out.get(parent) ?? 0) + 1);
    }
    return out;
  }, [byId, items]);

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
  const [dropInvalid, setDropInvalid] = useState(false);

  // ── Selecting several (spec §17.2) ──
  const [selecting, setSelecting] = useState(false);
  const [chosen, setChosen] = useState<string[]>([]);
  const anchorRef = useRef<string | null>(null);
  const [toast, setToast] = useState<Toast | null>(null);
  const [marquee, setMarquee] = useState<{ height: number; left: number; top: number; width: number } | null>(null);
  /** The ids being dragged (also across pages, when a folder springs open). */
  const dragIds = useRef<string[]>([]);
  const [dragging, setDragging] = useState<string[]>([]);
  const spring = useRef<{ target: string; timer: number } | null>(null);
  const pileRef = useRef<HTMLDivElement>(null);
  const [pileCount, setPileCount] = useState(0);

  const order = useMemo(
    () => [...children.folders, ...children.canvases].map((item) => item.id),
    [children]
  );
  // A selection belongs to one page: leaving it ends selecting.
  const pageKey = `${folderId ?? ""}|${showTrash}`;
  const [selectionPage, setSelectionPage] = useState(pageKey);
  if (selectionPage !== pageKey) {
    setSelectionPage(pageKey);
    setSelecting(false);
    setChosen([]);
    anchorRef.current = null;
  }
  // What is selected and still on the page (another device may have moved it).
  const selected = useMemo(() => chosen.filter((id) => order.includes(id)), [chosen, order]);
  const allSelected = order.length > 0 && selected.length === order.length;

  const exitSelection = () => {
    setSelecting(false);
    setChosen([]);
    anchorRef.current = null;
  };

  const thumbnails = useThumbnails(children.canvases);

  /**
   * Whether the plan has room for `more` canvases; shows the paywall when
   * not. The server decides in the end (its SQL refuses a canvas over the
   * limit); asking first saves making a canvas that would be held back.
   */
  /** The nearest folder at or above `id` that this account shares (null: none, or sharing off). */
  const sharedAncestor = (id: string | null): string | null => {
    if (!sharingOn || !sharing) return null;
    const seen = new Set<string>();
    for (let at = id; at && !seen.has(at); at = byId.get(at)?.parentId ?? null) {
      seen.add(at);
      if (sharing.peopleOn(at) > 0) return at;
    }
    return null;
  };

  /** Share an item: the dialog, or the paywall for an account without Plus that shares nothing yet (§3.1). */
  const share = (item: LibraryItem) => {
    const account = getApp().account!;
    if (account.billing.limited && !account.ownShared(item.id)) openPaywall("sharing");
    else setShareTarget({ id: item.id, kind: item.kind, name: item.name });
  };

  const roomFor = (more: number) => {
    const account = getApp().account!;
    if (account.billing.canAddCanvases(account.library.liveCanvases(), more)) return true;
    openPaywall("canvases");
    return false;
  };

  const newCanvas = () => {
    if (!roomFor(1)) return;
    const id = library().create("canvas", t.untitledBoard, folderId, backgroundForNewBoard());
    router.push(canvasHref(id));
  };

  const newFolder = () => {
    setRenaming(library().create("folder", t.newFolderName, folderId));
  };

  /**
   * Move items to Recently deleted as one change, with an Undo toast. Undo is
   * a restore (§17.2): over the free plan's limit it is refused and the
   * paywall opens; what was deleted stays in Recently deleted.
   */
  const deleteWithUndo = (ids: string[]) => {
    const roots = selectionRoots(ids, items);
    if (roots.length === 0) return;
    animated(() => {
      const changed = library().removeMany(roots);
      if (changed.length > 0) setToast({ key: Date.now(), text: t.movedToTrash(roots.length), undo: changed });
    });
  };

  const undoDelete = (ids: string[]) => {
    setToast(null);
    const canvases = library().canvasesAmong(ids);
    if (canvases > 0 && !roomFor(canvases)) return;
    animated(() => library().undoRemove(ids));
  };

  useEffect(() => {
    if (!toast) return;
    const timer = window.setTimeout(() => setToast(null), TOAST_MS);
    return () => window.clearTimeout(timer);
  }, [toast]);

  // ⌘/Ctrl-A selects everything on the page, Escape ends selecting, Delete
  // asks to delete the selection (spec §15, the library).
  useEffect(() => {
    if (!ready || showTrash) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || document.querySelector("dialog[open]")) return;
      const target = event.target as HTMLElement | null;
      if (target?.closest("input, textarea, select, [contenteditable='true']")) return;
      const key = event.key.toLowerCase();
      if ((event.metaKey || event.ctrlKey) && !event.altKey && key === "a") {
        if (order.length === 0) return;
        event.preventDefault();
        setSelecting(true);
        setChosen(order);
      } else if (key === "escape" && selecting) {
        event.preventDefault();
        setSelecting(false);
        setChosen([]);
        anchorRef.current = null;
      } else if ((key === "delete" || key === "backspace") && selecting && selected.length > 0) {
        event.preventDefault();
        setDialog({ ids: selected, type: "delete-many" });
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [order, ready, selected, selecting, showTrash]);

  /** A click on a card: open it, or (selecting, or with ⌘/Ctrl or Shift) select it. */
  const onCardClick = (event: React.MouseEvent, id: string) => {
    if (renaming) return;
    if (event.shiftKey) {
      event.preventDefault();
      const anchor = anchorRef.current;
      setSelecting(true);
      setChosen((prev) => selectRange(order, prev, anchor, id));
      anchorRef.current ??= id;
      return;
    }
    if (event.metaKey || event.ctrlKey || selecting) {
      event.preventDefault();
      setSelecting(true);
      setChosen((prev) => toggleSelected(prev.filter((other) => order.includes(other)), id));
      anchorRef.current = id;
    }
  };

  // ── Rubber band: drag on empty space with a mouse ──
  const onMainPointerDown = (event: React.PointerEvent) => {
    if (event.button !== 0 || event.pointerType !== "mouse" || showTrash || renaming) return;
    if ((event.target as Element).closest("li, button, a, input, dialog, [role='status']")) return;
    const start = { x: event.clientX, y: event.clientY };
    const base = event.shiftKey || event.metaKey || event.ctrlKey ? selected : [];
    let started = false;
    const move = (moved: PointerEvent) => {
      const box = {
        height: Math.abs(moved.clientY - start.y),
        left: Math.min(moved.clientX, start.x),
        top: Math.min(moved.clientY, start.y),
        width: Math.abs(moved.clientX - start.x),
      };
      if (!started && Math.hypot(box.width, box.height) < 5) return;
      started = true;
      moved.preventDefault();
      setMarquee(box);
      const hits = new Set<string>();
      for (const card of document.querySelectorAll<HTMLElement>("[data-card-id]")) {
        const r = card.getBoundingClientRect();
        if (r.right >= box.left && r.left <= box.left + box.width && r.bottom >= box.top && r.top <= box.top + box.height) {
          hits.add(card.dataset.cardId!);
        }
      }
      setSelecting(true);
      setChosen(order.filter((id) => base.includes(id) || hits.has(id)));
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      setMarquee(null);
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  };

  // ── Drag and drop ──
  const cancelSpring = () => {
    if (spring.current) window.clearTimeout(spring.current.timer);
    spring.current = null;
  };

  useEffect(() => {
    // A drag that ends anywhere (or whose card left the page) is over.
    const endDrag = () => {
      if (spring.current) window.clearTimeout(spring.current.timer);
      spring.current = null;
      dragIds.current = [];
      setDragging([]);
      setDropTarget(undefined);
      setDropInvalid(false);
    };
    window.addEventListener("dragend", endDrag);
    window.addEventListener("drop", endDrag);
    return () => {
      window.removeEventListener("dragend", endDrag);
      window.removeEventListener("drop", endDrag);
      endDrag();
    };
  }, []);

  const onCardDragStart = (event: React.DragEvent, item: LibraryItem) => {
    const ids = selecting && selected.includes(item.id) ? selectionRoots(selected, items) : [item.id];
    dragIds.current = ids;
    event.dataTransfer.setData(DRAG_TYPE, ids.join("\n"));
    event.dataTransfer.effectAllowed = "move";
    if (ids.length > 1 && pileRef.current) {
      // The pile under the pointer: a stack of cards with the count.
      flushSync(() => setPileCount(ids.length));
      event.dataTransfer.setDragImage(pileRef.current, 40, 34);
    }
    // After the browser has taken its picture of the card.
    window.setTimeout(() => setDragging(ids), 0);
  };

  const draggedIds = (event: React.DragEvent) =>
    dragIds.current.length > 0 ? dragIds.current : event.dataTransfer.getData(DRAG_TYPE).split("\n").filter(Boolean);

  /** The stack flies into its target, which gives a little bounce. */
  const fly = (event: React.DragEvent, into: HTMLElement, count: number) => {
    if (reducedMotion() || count === 0) return;
    const box = into.getBoundingClientRect();
    const ghost = document.createElement("div");
    ghost.className = styles.flyPile;
    ghost.textContent = String(count);
    ghost.style.left = `${event.clientX - 24}px`;
    ghost.style.top = `${event.clientY - 20}px`;
    document.body.append(ghost);
    const dx = box.left + box.width / 2 - event.clientX;
    const dy = box.top + box.height / 2 - event.clientY;
    ghost
      .animate(
        [
          { opacity: 1, transform: "translate(0, 0) scale(1)" },
          { opacity: 0, transform: `translate(${dx}px, ${dy}px) scale(0.3)` },
        ],
        { duration: 380, easing: "cubic-bezier(0.2, 0.8, 0.2, 1)" }
      )
      .finished.finally(() => ghost.remove());
    into.animate([{ transform: "scale(1)" }, { transform: "scale(1.05)" }, { transform: "scale(1)" }], {
      delay: 260,
      duration: 320,
      easing: "cubic-bezier(0.34, 1.56, 0.64, 1)",
    });
  };

  /** A refused drop: a gentle shake (a red edge with reduced motion), and why. */
  const refuse = (element: HTMLElement) => {
    element.classList.remove(styles.shake);
    void element.offsetWidth;
    element.classList.add(styles.shake);
    window.setTimeout(() => element.classList.remove(styles.shake), 420);
    setToast({ key: Date.now(), text: t.dropRefused });
  };

  /** Move items as one change; how many move (null: refused). */
  const moveIds = (ids: string[], target: string | null, confirmed = false): number | null => {
    const plan = movePlan(ids, target, items);
    if (plan === null || plan.length === 0) return plan === null ? null : 0;
    // Into a shared folder: its people will see what moves (§1.8).
    const sharedAbove = confirmed ? null : sharedAncestor(target);
    if (sharedAbove && plan.some((id) => sharedAncestor(byId.get(id)?.parentId ?? null) !== sharedAbove)) {
      setMoveShared({ folder: sharedAbove, ids, target: target! });
      return 0;
    }
    animated(() => library().moveMany(ids, target));
    return plan.length;
  };

  const dropProps = (target: string | null, kind: "folder" | "crumb") => ({
    "data-drop": dropTarget === target ? "" : undefined,
    "data-drop-invalid": dropTarget === target && dropInvalid ? "" : undefined,
    onDragLeave: (event: React.DragEvent) => {
      if (event.currentTarget.contains(event.relatedTarget as Node | null)) return;
      if (dropTarget === target) setDropTarget(undefined);
      if (spring.current?.target === target) cancelSpring();
    },
    onDragOver: (event: React.DragEvent) => {
      if (!event.dataTransfer.types.includes(DRAG_TYPE)) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = "move";
      const verdict = dropVerdict(dragIds.current, target, items);
      if (dropTarget !== target) setDropTarget(target);
      if (dropInvalid !== (verdict === "invalid")) setDropInvalid(verdict === "invalid");
      // Hovering a folder opens it after a moment, to drop into a folder inside.
      if (kind === "folder" && target && verdict !== "invalid" && spring.current?.target !== target) {
        cancelSpring();
        spring.current = {
          target,
          timer: window.setTimeout(() => {
            spring.current = null;
            setDropTarget(undefined);
            router.push(folderHref(target));
          }, SPRING_OPEN_MS),
        };
      }
    },
    onDrop: (event: React.DragEvent<HTMLElement>) => {
      event.preventDefault();
      cancelSpring();
      setDropTarget(undefined);
      const ids = draggedIds(event);
      const element = event.currentTarget;
      const verdict = dropVerdict(ids, target, items);
      if (verdict === "invalid") {
        refuse(element);
      } else if (verdict === "move") {
        const moved = moveIds(ids, target);
        if (moved) fly(event, element, moved);
        if (selecting) exitSelection();
      }
    },
  });

  const trashDropProps = {
    "data-drop": dropTarget === TRASH_TARGET ? "" : undefined,
    onDragLeave: (event: React.DragEvent) => {
      if (event.currentTarget.contains(event.relatedTarget as Node | null)) return;
      if (dropTarget === TRASH_TARGET) setDropTarget(undefined);
    },
    onDragOver: (event: React.DragEvent) => {
      if (!event.dataTransfer.types.includes(DRAG_TYPE)) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = "move";
      if (dropTarget !== TRASH_TARGET) setDropTarget(TRASH_TARGET);
      if (dropInvalid) setDropInvalid(false);
    },
    onDrop: (event: React.DragEvent<HTMLElement>) => {
      event.preventDefault();
      setDropTarget(undefined);
      const ids = draggedIds(event);
      fly(event, event.currentTarget, selectionRoots(ids, items).length);
      deleteWithUndo(ids);
      if (selecting) exitSelection();
    },
  };

  const empty =
    children.folders.length === 0 && children.canvases.length === 0;

  // A folder link for a folder that is not this account's own (§1.4).
  if (requestedFolder && ready && !byId.has(requestedFolder) && !trash.some((gone) => gone.id === requestedFolder) && (sharingOn || pendingKey(requestedFolder))) {
    return <SharedFolderOpen id={requestedFolder.toLowerCase()} key={requestedFolder} />;
  }

  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <div className={styles.titleRow}>
          <span className={styles.brand} data-testid="library-brand">
            <BrandMark className={styles.brandMark} size={30} />
            <span className={styles.wordmark}>Altu Draw</span>
          </span>
          <nav aria-label={t.folders} className={styles.breadcrumb}>
            <Link
              className={styles.crumb}
              href={folderHref(null)}
              {...dropProps(null, "crumb")}
            >
              {t.boards}
            </Link>
            {trail.map((folder) => (
              <span className={styles.crumbGroup} key={folder.id}>
                <ChevronRight aria-hidden="true" size={16} />
                <Link
                  aria-current={folder.id === folderId ? "page" : undefined}
                  className={styles.crumb}
                  href={folderHref(folder.id)}
                  {...dropProps(folder.id, "crumb")}
                >
                  {folder.name}
                </Link>
              </span>
            ))}
          </nav>
        </div>
        <div className={styles.actions}>
          {sharingOn ? (
            <Link className={styles.trashLink} data-testid="open-shared" href={SHARED_HREF} title={s.sharedWithMe}>
              <Users aria-hidden="true" size={17} />
              <span>{s.sharedWithMe}</span>
              {sharing!.newCount() > 0 ? (
                <span className={styles.trashCount} data-testid="shared-new-count" title={s.newShares(sharing!.newCount())}>
                  {sharing!.newCount()}
                </span>
              ) : null}
            </Link>
          ) : null}
          <Link
            aria-current={showTrash ? "page" : undefined}
            className={styles.trashLink}
            data-testid="open-trash"
            href={TRASH_HREF}
            title={t.trash}
            {...trashDropProps}
          >
            <Trash2 aria-hidden="true" size={17} />
            <span>{t.trash}</span>
            {trash.length > 0 ? <span className={styles.trashCount}>{trash.length}</span> : null}
          </Link>
          {!showTrash && !empty && !selecting ? (
            <button
              className={styles.secondary}
              data-testid="select-button"
              disabled={!ready}
              onClick={() => setSelecting(true)}
              type="button"
            >
              <ListChecks aria-hidden="true" size={17} />
              <span>{t.select}</span>
            </button>
          ) : null}
          <button
            className={styles.secondary}
            disabled={!ready}
            onClick={newFolder}
            type="button"
          >
            <FolderPlus aria-hidden="true" size={17} />
            <span>{t.newFolderName}</span>
          </button>
          <button
            className={styles.primary}
            disabled={!ready}
            onClick={newCanvas}
            type="button"
          >
            <Plus aria-hidden="true" size={17} />
            <span>{t.newBoard}</span>
          </button>
          <div className={styles.syncSlot}>
            {isClient ? <AccountButton /> : null}
          </div>
        </div>
      </header>

      {selecting && !showTrash ? (
        <div aria-label={t.selectedCount(selected.length)} className={styles.selectionBar} data-testid="selection-bar" role="toolbar">
          <span aria-live="polite" className={styles.selectionCount} data-testid="selection-count">
            {t.selectedCount(selected.length)}
          </span>
          <button
            className={styles.secondary}
            data-testid="selection-all"
            disabled={order.length === 0}
            onClick={() => setChosen(allSelected ? [] : order)}
            type="button"
          >
            {allSelected ? t.deselectAll : t.selectAll}
          </button>
          <span className={styles.selectionSpacer} />
          <button
            className={styles.secondary}
            data-testid="selection-move"
            disabled={selected.length === 0}
            onClick={() => setDialog({ ids: selected, type: "move" })}
            type="button"
          >
            <FolderInput aria-hidden="true" size={16} />
            <span>{t.moveTo}</span>
          </button>
          <button
            className={styles.destructive}
            data-testid="selection-delete"
            disabled={selected.length === 0}
            onClick={() => setDialog({ ids: selected, type: "delete-many" })}
            type="button"
          >
            <Trash2 aria-hidden="true" size={16} />
            <span>{t.deleteAction}</span>
          </button>
          <button className={styles.primary} data-testid="selection-done" onClick={exitSelection} type="button">
            {t.done}
          </button>
        </div>
      ) : null}

      <main className={styles.main} data-selecting={selecting ? "" : undefined} onPointerDown={onMainPointerDown}>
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
          <div className={styles.empty} data-testid="library-empty">
            <BrandMark className={styles.emptyMark} size={72} />
            <p>{folderId ? t.folderEmpty : t.noBoardsYet}</p>
            <button className={styles.primary} onClick={newCanvas} type="button">
              <Plus aria-hidden="true" size={17} />
              <span>{t.newBoard}</span>
            </button>
          </div>
        ) : (
          <ul className={styles.grid}>
            {[...children.folders, ...children.canvases].map((item) => {
              const isSelected = selecting && selected.includes(item.id);
              return (
                <li
                  className={styles.card}
                  data-card-id={item.id}
                  data-dragging={dragging.includes(item.id) ? "" : undefined}
                  data-kind={item.kind}
                  data-read-only={readOnly.has(item.id) ? "" : undefined}
                  data-selected={isSelected ? "" : undefined}
                  draggable={renaming !== item.id}
                  key={item.id}
                  onDragStart={(event) => onCardDragStart(event, item)}
                  style={{ viewTransitionName: `card-${item.id}` }}
                  {...(item.kind === "folder" ? dropProps(item.id, "folder") : {})}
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
                    onClick={(event) => onCardClick(event, item.id)}
                  >
                    <span className={styles.preview}>
                      {selecting ? (
                        <span aria-hidden="true" className={styles.check} data-testid="select-check">
                          {isSelected ? <Check size={16} strokeWidth={3} /> : null}
                        </span>
                      ) : null}
                      {item.kind === "folder" ? (
                        <>
                          <Folder
                            aria-hidden="true"
                            className={styles.folderIcon}
                            size={44}
                            strokeWidth={1.6}
                          />
                          {counts.get(item.id) ? (
                            <span className={styles.folderCount} data-testid="folder-count" title={t.items(counts.get(item.id)!)}>
                              {counts.get(item.id)}
                            </span>
                          ) : null}
                        </>
                      ) : thumbnails.get(item.id) ? (
                        <BoardThumbnail
                          className={styles.thumbnail}
                          content={thumbnails.get(item.id)!}
                          paper
                        />
                      ) : null}
                      {sharingOn && sharedAncestor(item.id) ? (
                        <span className={shareStyles.shareCount} data-testid="shared-badge" title={s.share}>
                          <Users aria-hidden="true" size={13} />
                          {sharing!.peopleOn(item.id) > 0 ? sharing!.peopleOn(item.id) : null}
                        </span>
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
                    {selecting ? null : (
                      <div className={styles.menu}>
                        <ItemMenu closeOnSelect>
                          <button
                            disabled={readOnly.has(item.id)}
                            onClick={() => setRenaming(item.id)}
                            title={readOnly.has(item.id) ? t.readOnlyNoRename : undefined}
                            type="button"
                          >
                            <Pencil aria-hidden="true" size={15} /> {t.rename}
                          </button>
                          <button
                            onClick={() => setDialog({ ids: [item.id], type: "move" })}
                            type="button"
                          >
                            <FolderInput aria-hidden="true" size={15} /> {t.moveTo}
                          </button>
                          {sharingOn ? (
                            <button data-testid="share-item" onClick={() => share(item)} type="button">
                              <Users aria-hidden="true" size={15} /> {s.share}
                            </button>
                          ) : null}
                          <button
                            className={styles.danger}
                            onClick={() => setDialog({ item, type: "delete" })}
                            type="button"
                          >
                            <Trash2 aria-hidden="true" size={15} /> {t.deleteAction}
                          </button>
                        </ItemMenu>
                      </div>
                    )}
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </main>

      {marquee ? <div aria-hidden="true" className={styles.marquee} data-testid="marquee" style={marquee} /> : null}

      {/* The picture under the pointer while several items are dragged. */}
      <div aria-hidden="true" className={styles.dragPile} ref={pileRef}>
        <span className={styles.pileSheet} />
        <span className={styles.pileSheet} />
        <span className={styles.pileSheet} />
        <span className={styles.pileBadge}>{pileCount}</span>
      </div>

      {toast ? (
        <div className={styles.toast} data-testid="undo-toast" key={toast.key} role="status">
          <span>{toast.text}</span>
          {toast.undo ? (
            <button data-testid="undo-button" onClick={() => undoDelete(toast.undo!)} type="button">
              {t.undo}
            </button>
          ) : null}
        </div>
      ) : null}

      {dialog?.type === "move" ? (
        <MoveDialog
          byId={byId}
          ids={dialog.ids}
          items={items}
          onClose={() => setDialog(null)}
          onMove={(target) => {
            setDialog(null);
            moveIds(dialog.ids, target);
            exitSelection();
          }}
          onNewFolder={() => {
            setDialog(null);
            // The new folder is not in this render's items yet: the store moves.
            const id = library().create("folder", t.newFolderName, folderId);
            library().moveMany(dialog.ids, id);
            exitSelection();
            setRenaming(id);
          }}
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
          sharedWith={sharingOn ? (sharing?.peopleOn(dialog.item.id) ?? 0) : 0}
          onClose={() => setDialog(null)}
          onDelete={() => {
            setDialog(null);
            deleteWithUndo([dialog.item.id]);
          }}
        />
      ) : null}
      {moveShared ? (
        <Modal onClose={() => setMoveShared(null)} title={t.moveTo}>
          <p className={styles.dialogText} data-testid="move-shared-text">
            {s.moveIntoShared(byId.get(moveShared.folder)?.name ?? "")}
          </p>
          <div className={styles.dialogActions}>
            <button className={styles.secondary} onClick={() => setMoveShared(null)} type="button">
              {t.cancel}
            </button>
            <button
              className={styles.primary}
              data-testid="move-shared-confirm"
              onClick={() => {
                setMoveShared(null);
                moveIds(moveShared.ids, moveShared.target, true);
                exitSelection();
              }}
              type="button"
            >
              {t.moveTo}
            </button>
          </div>
        </Modal>
      ) : null}
      {shareTarget ? <ShareDialog onClose={() => setShareTarget(null)} target={shareTarget} /> : null}
      {dialog?.type === "delete-many" ? (
        <Modal onClose={() => setDialog(null)} title={t.deleteItemsTitle(selectionRoots(dialog.ids, items).length)}>
          <p className={styles.dialogText} data-testid="delete-text">
            {t.deleteItemsText}
          </p>
          <div className={styles.dialogActions}>
            <button className={styles.secondary} onClick={() => setDialog(null)} type="button">
              {t.cancel}
            </button>
            <button
              className={styles.destructive}
              data-testid="delete-many-confirm"
              onClick={() => {
                setDialog(null);
                deleteWithUndo(dialog.ids);
                exitSelection();
              }}
              type="button"
            >
              {t.deleteAction}
            </button>
          </div>
        </Modal>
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

function RenameField({
  initial,
  onDone,
}: {
  initial: string;
  onDone: (name: string | null) => void;
}) {
  const { t } = useStrings();
  const [value, setValue] = useState(initial);
  const doneRef = useRef(false);
  const finish = (name: string | null) => {
    if (doneRef.current) return;
    doneRef.current = true;
    onDone(name);
  };
  return (
    <input
      aria-label={t.name}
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

/**
 * "Move to…" for one item or the selection: the top level, every folder the
 * items may go into (a folder never into itself or below it; where they all
 * are already is shown but disabled), and "New folder…", which makes a
 * folder here, moves them in and starts naming it.
 */
function MoveDialog({
  byId,
  ids,
  items,
  onClose,
  onMove,
  onNewFolder,
}: {
  byId: Map<string, LibraryItem>;
  ids: string[];
  items: LibraryItem[];
  onClose: () => void;
  onMove: (target: string | null) => void;
  onNewFolder: () => void;
}) {
  const { t } = useStrings();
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
  const roots = selectionRoots(ids, items);
  const one = roots.length === 1 ? byId.get(roots[0]) : undefined;
  const targets = items
    .filter((folder) => folder.kind === "folder")
    .map((folder) => ({ id: folder.id, label: pathOf(folder), verdict: dropVerdict(roots, folder.id, items) }))
    .filter((target) => target.verdict !== "invalid")
    .sort((a, b) => a.label.localeCompare(b.label));

  return (
    <Modal onClose={onClose} title={one ? t.moveOneTitle(one.name) : t.moveItemsTitle(roots.length)}>
      <ul className={styles.moveList}>
        {[{ id: null, label: t.moveTopLevel, verdict: dropVerdict(roots, null, items) }, ...targets].map(
          (target) => (
            <li key={target.id ?? "root"}>
              <button
                data-testid="move-target"
                disabled={target.verdict !== "move"}
                onClick={() => onMove(target.id)}
                type="button"
              >
                <Folder aria-hidden="true" size={16} />
                {target.label}
              </button>
            </li>
          )
        )}
        <li>
          <button data-testid="move-new-folder" onClick={onNewFolder} type="button">
            <FolderPlus aria-hidden="true" size={16} />
            {t.moveNewFolder}
          </button>
        </li>
      </ul>
      <div className={styles.dialogActions}>
        <button className={styles.secondary} onClick={onClose} type="button">
          {t.cancel}
        </button>
      </div>
    </Modal>
  );
}

function DeleteDialog({
  item,
  items,
  onClose,
  onDelete,
  sharedWith = 0,
}: {
  item: LibraryItem;
  items: LibraryItem[];
  onClose: () => void;
  onDelete: () => void;
  /** How many people this item is shared with (the owner's warning, collaboration §1.8). */
  sharedWith?: number;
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
  const { lang, t } = useStrings();

  return (
    <Modal onClose={onClose} title={t.deleteOneTitle(item.name)}>
      <p className={styles.dialogText} data-testid="delete-text">
        {item.kind === "folder" ? t.toTrashFolder(inside) : t.toTrashCanvas}
      </p>
      {sharedWith > 0 ? (
        <p className={styles.dialogText} data-testid="delete-shared-text">
          {SHARE_STRINGS[lang].ownerDeleteShared(sharedWith)}
        </p>
      ) : null}
      <div className={styles.dialogActions}>
        <button className={styles.secondary} onClick={onClose} type="button">
          {t.cancel}
        </button>
        <button className={styles.destructive} onClick={onDelete} type="button">
          {t.deleteAction}
        </button>
      </div>
    </Modal>
  );
}
