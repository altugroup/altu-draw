// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import type { Board } from "../../_lib/board/types";
import { getApp } from "../../_lib/store/account";
import { BoardUnavailable } from "../../_lib/store/boards";
import { useAppState, useIsClient, useLibraryItems } from "../../_lib/store/useStore";
import { pendingKey } from "../../_lib/share/pendingLink";
import { useSharing } from "../../_lib/store/useShare";
import { CanvasBoard } from "../board/CanvasBoard";
import { ShareButton, SharedCanvas } from "../share/SharedCanvas";
import { folderHref } from "./Library";
import styles from "./library.module.css";

/** One canvas from the library, open for drawing. */
export function CanvasPage({ id }: { id: string }) {
  const isClient = useIsClient();
  const items = useLibraryItems();
  const { accountReady: ready, billing, blocked, failed } = useAppState();
  // Read-only on the free plan (spec §17.8), as the server last said.
  const readOnly =
    billing !== null && billing.billing_enabled && !billing.entitled && (billing.read_only_canvases ?? []).includes(id);
  // Saves the server refused for that reason: they are on this device only.
  const unsynced = failed > 0 && (getApp().account?.unsyncedReadOnly(id) ?? false);
  const item = items.find((entry) => entry.id === id && entry.kind === "canvas");
  const exists = Boolean(item);
  // Someone else's board (spec/collaboration.md §1.4): shared with this
  // account, or a link with a key. Only while the service has sharing on.
  const sharing = useSharing();
  // An own board in the Trash keeps its "deleted" page.
  const ownDeleted = !item && (getApp().account?.library.isDeleted(id) ?? false);
  const shared = !item && ready && !ownDeleted && (sharing?.enabled === true || pendingKey(id) !== null || sharing?.isShared(id) === true);
  const [loaded, setLoaded] = useState<{
    board: Board;
    id: string;
  } | null>(null);
  const [problem, setProblem] = useState<{ id: string; text: string } | null>(null);

  // Open the board for as long as it's on screen: the device's copy first,
  // then other devices' changes as the store finds them.
  useEffect(() => {
    const account = getApp().account;
    if (!exists || !account) return;
    const opened = account.openBoard(id);
    let live = true;
    opened.board.then(
      (board) => live && setLoaded({ board, id }),
      (error) =>
        live &&
        setProblem({
          id,
          text: error instanceof BoardUnavailable ? error.message : "This board could not be opened.",
        })
    );
    return () => {
      live = false;
      opened.release();
    };
  }, [exists, id, ready]);

  // A canvas made on another device that this one has not heard of yet.
  useEffect(() => {
    if (ready && !exists) void getApp().account?.library.refresh().catch(() => {});
  }, [exists, ready]);

  useEffect(() => {
    if (!item) return;
    // The route's metadata <title> ("Altu Draw") can land in the head after
    // this effect on a client-side navigation, and document.title reads the
    // first <title>. Keep every title element on the canvas name while open.
    const title = `${item.name} · Altu Draw`;
    const apply = () => {
      for (const element of document.head.querySelectorAll("title")) {
        if (element.textContent !== title) element.textContent = title;
      }
      if (document.title !== title) document.title = title;
    };
    apply();
    const observer = new MutationObserver(apply);
    observer.observe(document.head, { characterData: true, childList: true, subtree: true });
    return () => {
      observer.disconnect();
      for (const element of document.head.querySelectorAll("title")) {
        element.textContent = "Altu Draw";
      }
      document.title = "Altu Draw";
    };
  }, [item]);

  if (!isClient || !ready) return null;

  if (!item && shared) return <SharedCanvas id={id.toLowerCase()} key={id} />;

  if (!item) {
    const library = getApp().account?.library;
    const deleted = library?.isDeleted(id) ?? false;
    // Until the library has been read from the server once, "not found" is
    // not known yet.
    if (!deleted && !library?.synced && !blocked) return null;
    return (
      <div className={styles.notice}>
        <h1>{deleted ? "This board was deleted" : "Board not found"}</h1>
        <p>
          {deleted
            ? "It was deleted here or on another of your devices."
            : blocked
              ? "This device has no copy of it. Connect to the internet and open it again."
              : "It is not in your account. It may belong to another account."}
        </p>
        <Link href={folderHref(null)}>All boards</Link>
      </div>
    );
  }

  if (problem?.id === id && loaded?.id !== id) {
    return (
      <div className={styles.notice}>
        <h1>This board can&apos;t be opened right now</h1>
        <p>{problem.text}</p>
        <Link href={folderHref(item.parentId)}>All boards</Link>
      </div>
    );
  }

  if (!loaded || loaded.id !== id) return null;

  return (
    <CanvasBoard
      canvasId={id}
      initialBoard={loaded.board}
      key={id}
      libraryHref={folderHref(item.parentId)}
      readOnly={readOnly}
      share={
        sharing?.enabled
          ? { extra: <ShareButton target={{ id, kind: "canvas", name: item.name }} />, people: { id, kind: "canvas", name: item.name } }
          : undefined
      }
      unsynced={unsynced}
    />
  );
}
