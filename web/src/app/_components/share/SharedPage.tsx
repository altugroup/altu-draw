// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { ChevronRight, Folder, FolderPlus, Plus } from "lucide-react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import type { Board } from "../../_lib/board/types";
import { useStrings } from "../../_lib/i18n";
import { shareMarks, sortShared, type SharedSort } from "../../_lib/share/logic";
import { useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { duplicateToMine, saveAsCopy } from "../../_lib/store/duplicate";
import type { NodeRow } from "../../_lib/store/remote";
import type { SharedEntry } from "../../_lib/store/sharing";
import { useSharing } from "../../_lib/store/useShare";
import { useBoardsVersion, useIsClient, useWatchLibrary } from "../../_lib/store/useStore";
import { openPaywall } from "../../_lib/ui/dialogs";
import { AccountButton } from "../AccountButton";
import { BoardThumbnail } from "../BoardThumbnail";
import { BrandMark } from "../BrandMark";
import { ItemMenu } from "../library/ItemMenu";
import libraryStyles from "../library/library.module.css";
import { Avatar, ShareModal, Toast, useToast } from "./ShareBits";
import { SHARED_HREF, sharedFolderHref } from "./SharedOpen";
import styles from "./share.module.css";

/** Where the page's sort is remembered (this browser, until sign-out). */
const SORT_KEY = "altu-draw.sharedSort";

const readSort = (): SharedSort => {
  try {
    return window.localStorage.getItem(SORT_KEY) === "dateShared" ? "dateShared" : "lastOpened";
  } catch {
    return "lastOpened";
  }
};

type Dialog =
  | { kind: "leave"; entry: SharedEntry }
  | { kind: "delete"; row: NodeRow }
  | { kind: "move"; row: NodeRow }
  | null;

/**
 * Shared with me (spec/collaboration.md §1.9): the share roots of this
 * account, flat, with their owners and roles; inside a shared folder, its
 * items like the library, with breadcrumbs from the share root.
 */
export function SharedPage() {
  const isClient = useIsClient();
  const sharing = useSharing();
  const params = useSearchParams();
  const router = useRouter();
  const s = useShareStrings();
  const { t } = useStrings();
  useWatchLibrary();
  const [sort, setSort] = useState<SharedSort>("lastOpened");
  const [dialog, setDialog] = useState<Dialog>(null);
  const [renaming, setRenaming] = useState<string | null>(null);
  const [toast, showToast] = useToast();
  const requested = params.get("folder");
  const folder = requested && sharing?.row(requested)?.kind === "folder" ? sharing.row(requested) : null;

  useEffect(() => setSort(readSort()), []);
  // Fresh lists when the page opens (and on the 30 s timer while it shows).
  useEffect(() => {
    const account = getApp().account;
    if (!account) return;
    void account.sharing.refresh().catch(() => {});
    void account.library.refresh().catch(() => {});
  }, []);
  // Opening a shared folder counts as opening the share (§2.8).
  useEffect(() => {
    if (folder) void getApp().account?.sharing.api.markNodeOpened(folder.id).catch(() => {});
  }, [folder?.id]); // eslint-disable-line react-hooks/exhaustive-deps
  const notice = sharing?.notice?.key;
  useEffect(() => {
    if (notice) showToast(s.ownerOnly);
  }, [notice]); // eslint-disable-line react-hooks/exhaustive-deps

  const entries = useMemo(() => (sharing ? sortShared(sharing.getEntries(), sort) : []), [sharing, sharing?.version, sort]); // eslint-disable-line react-hooks/exhaustive-deps
  const children = useMemo(() => {
    if (!sharing || !folder) return [];
    const byName = (a: NodeRow, b: NodeRow) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" });
    const rows = sharing.childrenOf(folder.id);
    return [...rows.filter((row) => row.kind === "folder").sort(byName), ...rows.filter((row) => row.kind === "canvas").sort(byName)];
  }, [sharing, sharing?.version, folder]); // eslint-disable-line react-hooks/exhaustive-deps
  const canvasIds = folder ? children.filter((row) => row.kind === "canvas").map((row) => row.id) : entries.filter((e) => e.kind === "canvas").map((e) => e.nodeId);
  const thumbnails = useSharedThumbnails(canvasIds);

  if (!isClient || !sharing) return null;
  if (!sharing.enabled) {
    return (
      <div className={styles.page}>
        <h1>{s.disabledTitle}</h1>
        <Link href="/app">{s.allBoards}</Link>
      </div>
    );
  }

  const account = getApp().account!;
  const root = folder ? sharing.rootOf(folder.id) : null;
  const editor = folder ? sharing.canEdit(folder.id) : false;
  const trail = folder ? sharing.trail(folder.id) : [];

  const duplicate = async (id: string) => {
    const result = await duplicateToMine(account, id, s.copySuffix);
    if (result.outcome === "paywall") openPaywall("canvases");
    else showToast(s.duplicated);
  };

  const pickSort = (next: SharedSort) => {
    setSort(next);
    try {
      window.localStorage.setItem(SORT_KEY, next);
    } catch {
      // Blocked storage: the choice lasts for this page.
    }
  };

  return (
    <div className={libraryStyles.page} data-testid="shared-page">
      <header className={libraryStyles.header}>
        <div className={libraryStyles.titleRow}>
          <Link className={libraryStyles.brand} href="/app">
            <BrandMark className={libraryStyles.brandMark} size={30} />
            <span className={libraryStyles.wordmark}>Altu Draw</span>
          </Link>
          <nav aria-label={s.sharedWithMe} className={libraryStyles.breadcrumb}>
            <Link className={libraryStyles.crumb} href={SHARED_HREF}>
              {s.sharedWithMe}
            </Link>
            {trail.map((row) => (
              <span className={libraryStyles.crumbGroup} key={row.id}>
                <ChevronRight aria-hidden="true" size={16} />
                <Link aria-current={row.id === folder?.id ? "page" : undefined} className={libraryStyles.crumb} href={sharedFolderHref(row.id)}>
                  {row.name}
                </Link>
              </span>
            ))}
          </nav>
        </div>
        <div className={libraryStyles.actions}>
          {folder && editor ? (
            <>
              <button className={libraryStyles.secondary} data-testid="shared-new-folder" onClick={() => setRenaming(sharing.create("folder", t.newFolderName, folder.id))} type="button">
                <FolderPlus aria-hidden="true" size={17} />
                <span>{t.newFolderName}</span>
              </button>
              <button
                className={libraryStyles.primary}
                data-testid="shared-new-board"
                onClick={() => {
                  const id = sharing.create("canvas", t.untitledBoard, folder.id);
                  if (id) router.push(`/c/${id}`);
                }}
                type="button"
              >
                <Plus aria-hidden="true" size={17} />
                <span>{t.newBoard}</span>
              </button>
            </>
          ) : null}
          <div className={libraryStyles.syncSlot}>
            <AccountButton />
          </div>
        </div>
      </header>

      <main className={libraryStyles.main}>
        {folder ? null : (
          <div className={styles.sharedHead}>
            <h1 className={styles.sharedTitle}>{s.sharedWithMe}</h1>
            <div className={styles.sortToggle} role="group">
              <button aria-pressed={sort === "lastOpened"} data-testid="shared-sort-opened" onClick={() => pickSort("lastOpened")} type="button">
                {s.lastOpened}
              </button>
              <button aria-pressed={sort === "dateShared"} data-testid="shared-sort-shared" onClick={() => pickSort("dateShared")} type="button">
                {s.dateShared}
              </button>
            </div>
          </div>
        )}

        {!folder && entries.length === 0 && sharing.getLost().length === 0 ? (
          <div className={libraryStyles.empty} data-testid="shared-empty">
            <BrandMark className={libraryStyles.emptyMark} size={72} />
            <p>{s.sharedEmpty}</p>
          </div>
        ) : (
          <ul className={libraryStyles.grid}>
            {folder
              ? children.map((row) => (
                  <SharedCard
                    href={row.kind === "folder" ? sharedFolderHref(row.id) : `/c/${row.id}`}
                    key={row.id}
                    kind={row.kind}
                    count={row.kind === "folder" ? sharing.countIn(row.id) : 0}
                    renaming={renaming === row.id}
                    onRenamed={(name) => {
                      setRenaming(null);
                      if (name && name !== row.name) sharing.rename(row.id, name);
                    }}
                    thumbnail={thumbnails.get(row.id) ?? null}
                    title={row.name}
                  >
                    <button onClick={() => router.push(row.kind === "folder" ? sharedFolderHref(row.id) : `/c/${row.id}`)} type="button">
                      {s.open}
                    </button>
                    {editor ? (
                      <>
                        <button onClick={() => setRenaming(row.id)} type="button">
                          {t.rename}
                        </button>
                        <button onClick={() => setDialog({ kind: "move", row })} type="button">
                          {t.moveTo}
                        </button>
                        <button className={libraryStyles.danger} onClick={() => setDialog({ kind: "delete", row })} type="button">
                          {t.deleteAction}
                        </button>
                      </>
                    ) : null}
                    <button onClick={() => void duplicate(row.id)} type="button">
                      {s.duplicate}
                    </button>
                  </SharedCard>
                ))
              : [
                  ...sharing.getLost().map((lost) => (
                    <SharedCard href={null} key={`lost:${lost.nodeId}`} kind="canvas" count={0} marks={[s.markNotSaved]} owner={{ colour: null, name: lost.ownerName }} thumbnail={thumbnails.get(lost.nodeId) ?? null} title={lost.title}>
                      <button
                        onClick={async () => {
                          const result = await saveAsCopy(account, lost.nodeId, s.copySuffix);
                          if (result.outcome === "paywall") openPaywall("canvases");
                          else showToast(s.duplicated);
                        }}
                        type="button"
                      >
                        {s.saveAsCopy}
                      </button>
                      <button className={libraryStyles.danger} onClick={() => void sharing.discardLost(lost.nodeId)} type="button">
                        {s.discard}
                      </button>
                    </SharedCard>
                  )),
                  ...entries.map((entry) => {
                    const notSaved = entry.kind === "canvas" && sharing.hasSetAside(entry.nodeId);
                    const marks = shareMarks({ openedAt: entry.openedAt, setAside: notSaved, state: entry.state }).map((mark) =>
                      mark === "new" ? s.markNew : mark === "paused" ? s.markPaused : s.markNotSaved
                    );
                    const href = entry.kind === "folder" ? sharedFolderHref(entry.nodeId) : `/c/${entry.nodeId}`;
                    return (
                      <SharedCard
                        count={entry.kind === "folder" ? sharing.countIn(entry.nodeId) : 0}
                        href={href}
                        key={entry.nodeId}
                        kind={entry.kind}
                        marks={marks}
                        owner={{ colour: entry.ownerColour, name: entry.ownerName }}
                        role={entry.role === "editor" ? s.canEdit : s.canView}
                        thumbnail={thumbnails.get(entry.nodeId) ?? null}
                        title={entry.title}
                      >
                        <button onClick={() => router.push(href)} type="button">
                          {s.open}
                        </button>
                        {notSaved ? (
                          <button
                            onClick={async () => {
                              const result = await saveAsCopy(account, entry.nodeId, s.copySuffix);
                              if (result.outcome === "paywall") openPaywall("canvases");
                              else showToast(s.duplicated);
                            }}
                            type="button"
                          >
                            {s.saveAsCopy}
                          </button>
                        ) : null}
                        <button onClick={() => void duplicate(entry.nodeId)} type="button">
                          {s.duplicate}
                        </button>
                        <button className={libraryStyles.danger} onClick={() => setDialog({ entry, kind: "leave" })} type="button">
                          {s.leave}
                        </button>
                      </SharedCard>
                    );
                  }),
                ]}
          </ul>
        )}
      </main>

      {dialog?.kind === "leave" ? (
        <ConfirmDialog
          confirm={s.leave}
          onCancel={() => setDialog(null)}
          onConfirm={() => {
            setDialog(null);
            void sharing.leave(dialog.entry.nodeId).catch(() => showToast(s.shareOffline));
          }}
          text={s.leaveConfirm(dialog.entry.title)}
          title={s.leave}
        />
      ) : null}
      {dialog?.kind === "delete" ? (
        <ConfirmDialog
          confirm={t.deleteAction}
          onCancel={() => setDialog(null)}
          onConfirm={() => {
            setDialog(null);
            sharing.remove(dialog.row.id);
          }}
          text={s.editorDelete(dialog.row.name, root?.ownerName ?? s.theOwner)}
          title={t.deleteOneTitle(dialog.row.name)}
        />
      ) : null}
      {dialog?.kind === "move" && root ? (
        <MoveWithinDialog
          onClose={() => setDialog(null)}
          onMove={(target) => {
            setDialog(null);
            sharing.move(dialog.row.id, target);
          }}
          root={root.nodeId}
          row={dialog.row}
        />
      ) : null}
      <Toast text={toast} />
    </div>
  );
}

function SharedCard({
  children,
  count,
  href,
  kind,
  marks = [],
  onRenamed,
  owner,
  renaming = false,
  role,
  thumbnail,
  title,
}: {
  children: React.ReactNode;
  count: number;
  href: string | null;
  kind: "folder" | "canvas";
  marks?: string[];
  onRenamed?: (name: string | null) => void;
  owner?: { colour: number | null; name: string | null };
  renaming?: boolean;
  role?: string;
  thumbnail: Board | null;
  title: string;
}) {
  const s = useShareStrings();
  const preview = (
    <span className={libraryStyles.preview}>
      {kind === "folder" ? (
        <>
          <Folder aria-hidden="true" className={libraryStyles.folderIcon} size={44} strokeWidth={1.6} />
          {count > 0 ? <span className={libraryStyles.folderCount}>{count}</span> : null}
        </>
      ) : thumbnail ? (
        <BoardThumbnail className={libraryStyles.thumbnail} content={thumbnail} paper />
      ) : null}
    </span>
  );
  return (
    <li className={libraryStyles.card} data-kind={kind} data-testid="shared-card">
      {href ? (
        <Link aria-label={title} className={libraryStyles.cardLink} href={href}>
          {preview}
        </Link>
      ) : (
        <span className={libraryStyles.cardLink}>{preview}</span>
      )}
      <div className={libraryStyles.cardFooter}>
        {renaming && onRenamed ? (
          <input
            aria-label={title}
            autoFocus
            className={libraryStyles.renameInput}
            defaultValue={title}
            onBlur={(event) => onRenamed(event.target.value.trim() || null)}
            onKeyDown={(event) => {
              if (event.key === "Enter") onRenamed(event.currentTarget.value.trim() || null);
              if (event.key === "Escape") onRenamed(null);
            }}
          />
        ) : (
          <span className={libraryStyles.name} title={title}>
            {title}
          </span>
        )}
        <div className={libraryStyles.menu}>
          <ItemMenu closeOnSelect>{children}</ItemMenu>
        </div>
      </div>
      {owner || role || marks.length > 0 ? (
        <div className={styles.cardMeta}>
          {owner ? (
            <span className={styles.ownerLine}>
              <Avatar colour={owner.colour} name={owner.name} />
              <span>{owner.name ?? s.someone}</span>
            </span>
          ) : null}
          {role ? <span className={styles.badge}>{role}</span> : null}
          {marks.map((mark) => (
            <span className={`${styles.badge} ${mark === s.markNew ? styles.badgeNew : styles.badgeWarn}`} data-testid="shared-mark" key={mark}>
              {mark}
            </span>
          ))}
        </div>
      ) : null}
    </li>
  );
}

function ConfirmDialog({ confirm, onCancel, onConfirm, text, title }: { confirm: string; onCancel: () => void; onConfirm: () => void; text: string; title: string }) {
  const s = useShareStrings();
  return (
    <ShareModal onClose={onCancel} testId="shared-confirm" title={title}>
      <p className={libraryStyles.dialogText}>{text}</p>
      <div className={styles.actions}>
        <button className={libraryStyles.secondary} onClick={onCancel} type="button">
          {s.cancel}
        </button>
        <button className={libraryStyles.destructive} data-testid="shared-confirm-ok" onClick={onConfirm} type="button">
          {confirm}
        </button>
      </div>
    </ShareModal>
  );
}

/** Move within the shared tree: its folders only, never out of it (§1.8). */
function MoveWithinDialog({ onClose, onMove, root, row }: { onClose: () => void; onMove: (target: string) => void; root: string; row: NodeRow }) {
  const s = useShareStrings();
  const { t } = useStrings();
  const sharing = getApp().account!.sharing;
  const below = new Set(sharing.subtree(row.id).map((node) => node.id));
  const folders = sharing.subtree(root).filter((node) => node.kind === "folder" && !below.has(node.id));
  const path = (id: string) => sharing.trail(id).map((node) => node.name).join(" / ");
  return (
    <ShareModal onClose={onClose} testId="shared-move" title={t.moveOneTitle(row.name)}>
      <ul className={libraryStyles.moveList}>
        {folders.map((node) => (
          <li key={node.id}>
            <button disabled={node.id === row.parent_id} onClick={() => onMove(node.id)} type="button">
              <Folder aria-hidden="true" size={16} />
              {path(node.id)}
            </button>
          </li>
        ))}
      </ul>
      <div className={styles.actions}>
        <button className={libraryStyles.secondary} onClick={onClose} type="button">
          {s.cancel}
        </button>
      </div>
    </ShareModal>
  );
}

/** The device's copies of shared boards, for thumbnails; boards not looked at lately are caught up. */
function useSharedThumbnails(ids: string[]) {
  const [snapshots, setSnapshots] = useState(new Map<string, Board>());
  const version = useBoardsVersion();
  const key = ids.join(",");
  useEffect(() => {
    const boards = getApp().account?.boards;
    if (!key || !boards) return;
    let live = true;
    void Promise.all(key.split(",").map(async (id) => [id, await boards.stored(id).catch(() => null)] as const)).then((loaded) => {
      if (live) setSnapshots(new Map(loaded.filter((entry): entry is readonly [string, Board] => entry[1] !== null)));
    });
    return () => {
      live = false;
    };
  }, [key, version]);
  useEffect(() => {
    if (key) void getApp().account?.boards.refresh(key.split(","));
  }, [key]);
  return snapshots;
}
