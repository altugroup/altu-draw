// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { Users } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import type { Board } from "../../_lib/board/types";
import { usePresenceStrings } from "../../_lib/share/presenceStrings";
import { useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { BoardUnavailable } from "../../_lib/store/boards";
import { duplicateToMine, saveAsCopy } from "../../_lib/store/duplicate";
import { useLiveBoard, useSharing } from "../../_lib/store/useShare";
import { openPaywall } from "../../_lib/ui/dialogs";
import { CanvasBoard } from "../board/CanvasBoard";
import toolbarStyles from "../board/toolbar/toolbar.module.css";
import { ShareDialog, type ShareTarget } from "./ShareDialog";
import { OpenProblemPage, ProfileGate, SHARED_HREF, sharedFolderHref, useOpenShared } from "./SharedOpen";
import styles from "./share.module.css";

/**
 * The Share button on a board (spec/collaboration.md §1.6): the owner's
 * share dialog, or — for a member — the people with access, read only. An
 * owner without Plus who shares nothing yet gets the paywall (§3.1).
 */
export function ShareButton({ target }: { target: ShareTarget }) {
  const s = useShareStrings();
  const [open, setOpen] = useState(false);
  const press = () => {
    const account = getApp().account!;
    const own = account.library.get(target.id) !== null;
    if (own && account.billing.limited && !account.ownShared(target.id)) {
      openPaywall("sharing");
      return;
    }
    setOpen(true);
  };
  return (
    <>
      <button aria-label={s.share} className={toolbarStyles.iconButton} data-testid="share-button" onClick={press} title={s.share} type="button">
        <Users aria-hidden="true" size={18} strokeWidth={2.6} />
      </button>
      {open ? <ShareDialog onClose={() => setOpen(false)} target={target} /> : null}
    </>
  );
}

/** A board someone else shares with this account, opened by its URL (§1.4). */
export function SharedCanvas({ id }: { id: string }) {
  const [state, retry] = useOpenShared(id, "canvas");
  if (state.phase === "profile") return <ProfileGate onDone={retry} />;
  if (state.phase === "problem") return <OpenProblemPage full={state.full} problem={state.problem} />;
  if (state.phase !== "open") return null;
  return <SharedBoardView id={id} />;
}

function SharedBoardView({ id }: { id: string }) {
  const s = useShareStrings();
  const p = usePresenceStrings();
  const router = useRouter();
  const sharing = useSharing();
  const live = useLiveBoard();
  const account = getApp().account!;
  const [loaded, setLoaded] = useState<{ board: Board; id: string } | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const opened = getApp().account?.openBoard(id);
    if (!opened) return;
    let alive = true;
    opened.board.then(
      (board) => alive && setLoaded({ board, id }),
      (error) => alive && setProblem(error instanceof BoardUnavailable ? error.message : "This board could not be opened.")
    );
    return () => {
      alive = false;
      opened.release();
    };
  }, [id]);

  const row = sharing?.row(id) ?? null;
  const entry = sharing?.rootOf(id) ?? null;
  const title = row?.name ?? sharing?.getAccess(id)?.title ?? entry?.title ?? "";

  useEffect(() => {
    if (!title) return;
    const previous = document.title;
    document.title = `${title} · Altu Draw`;
    return () => {
      document.title = previous;
    };
  }, [title]);

  if (live?.lost?.id === id) {
    return (
      <div className={styles.page} data-testid="share-lost">
        <h1>{live.lost.reason === "deleted" ? s.deletedTitle : s.lostTitle}</h1>
        {live.lost.reason === "deleted" ? null : <p>{s.lostText}</p>}
        <Link href="/app">{s.allBoards}</Link>
      </div>
    );
  }
  if (problem && loaded?.id !== id) return <OpenProblemPage problem="offline" />;
  if (!loaded || loaded.id !== id || !sharing) return null;

  const access = sharing.getAccess(id);
  // The live-editor limit (§6.1): past it, this device watches until a place frees up.
  // Only while joined: a device offline or without its channel is not limited.
  const limit = live?.boardId === id && live.room && live.state === "joined" ? live.room.editorLimit() : null;
  const watching = limit?.past === true && !account.sharedReadOnly(id);
  const readOnly = account.sharedReadOnly(id) || watching;
  const paused = access ? access.state === "paused" : entry?.state === "paused";
  const viewer = (access?.role ?? entry?.role) === "viewer";
  const setAside = sharing.hasSetAside(id);
  const parent = row?.parent_id && sharing.row(row.parent_id) ? row.parent_id : null;

  const copy = async (save: boolean) => {
    setBusy(true);
    const result = save ? await saveAsCopy(account, id, s.copySuffix) : await duplicateToMine(account, id, s.copySuffix);
    setBusy(false);
    if (result.outcome === "paywall") openPaywall("canvases");
    else router.push(`/c/${result.id}`);
  };

  const notice =
    readOnly || setAside || access?.liveEligible === false ? (
      <div className={styles.banner}>
        {paused ? <p>{s.pausedNotice}</p> : viewer ? <p>{s.viewerNotice}</p> : null}
        {watching ? <p data-testid="share-editor-limit">{p.editorLimit(limit!.count)}</p> : null}
        {setAside ? <p data-testid="share-set-aside">{s.setAsideLine}</p> : null}
        {access?.liveEligible === false ? <p>{s.liveSetFull(sharing.maxMembers ?? 30)}</p> : null}
        {setAside || paused || viewer ? (
          <div className={styles.access}>
            <button className={toolbarStyles.confirmDanger} data-testid="share-duplicate" disabled={busy} onClick={() => void copy(setAside)} type="button">
              {setAside ? s.saveAsCopy : s.duplicate}
            </button>
          </div>
        ) : null}
      </div>
    ) : undefined;

  return (
    <CanvasBoard
      canvasId={id}
      initialBoard={loaded.board}
      key={id}
      libraryHref={parent ? sharedFolderHref(parent) : SHARED_HREF}
      readOnly={readOnly}
      share={{
        extra: <ShareButton target={{ id, kind: "canvas", name: title }} />,
        notice,
        people: { id, kind: "canvas", name: title },
        readOnlyLabel: paused ? s.pausedChip : watching ? p.watchingChip : s.viewOnlyChip,
      }}
    />
  );
}
