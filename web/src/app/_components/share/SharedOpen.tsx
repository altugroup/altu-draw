// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { clearPendingLink, pendingKey } from "../../_lib/share/pendingLink";
import type { ItemKind } from "../../_lib/share/logic";
import { fullCount, useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { RemoteError } from "../../_lib/store/remote";
import { shareFailure } from "../../_lib/store/shareRemote";
import { ProfileDialog } from "./ShareBits";
import styles from "./share.module.css";

/**
 * Opening a board or folder that is not the account's own
 * (spec/collaboration.md §1.4): with the link key, `open_node_link`; else
 * `board_access` (or the folder's rows). The profile dialog comes first
 * when the account has none. Every refusal has its page; "not a member"
 * and "does not exist" look the same.
 */

export type OpenProblem = "access" | "paused" | "full" | "disabled" | "offline" | "notFound";

export type OpenState =
  | { phase: "checking" }
  | { phase: "profile" }
  | { phase: "open" }
  | { full?: number; phase: "problem"; problem: OpenProblem };

export const SHARED_HREF = "/app/shared";
export const sharedFolderHref = (id: string) => `${SHARED_HREF}?folder=${encodeURIComponent(id)}`;

/** Whether the account may hold a copy of a shared board to open offline. */
async function heldHere(id: string): Promise<boolean> {
  const account = getApp().account;
  if (!account) return false;
  return account.sharing.isShared(id) && (await account.boards.stored(id).catch(() => null)) !== null;
}

/** The state of opening `id`, and a function to try again (after the profile dialog). */
export function useOpenShared(id: string, kind: ItemKind): [OpenState, () => void] {
  const [state, setState] = useState<OpenState>({ phase: "checking" });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    const account = getApp().account;
    if (!account) return;
    let live = true;
    const set = (next: OpenState) => live && setState(next);
    const { sharing } = account;
    void (async () => {
      const key = pendingKey(id);
      if (!sharing.enabled) await sharing.refresh().catch(() => {});
      if (!sharing.enabled) {
        if (key) clearPendingLink();
        set({ phase: "problem", problem: key ? "disabled" : "notFound" });
        return;
      }
      // A display name is needed only to join through a link (§1.4 step 2):
      // without a key nothing is joined, so the access check comes first and
      // a stranger never sees the name prompt for a board they cannot open.
      if (key) {
        const profile = sharing.profile === undefined ? await sharing.ensureProfile() : sharing.profile;
        if (profile === null && navigator.onLine) {
          set({ phase: "profile" });
          return;
        }
      }
      try {
        if (key) {
          const opened = await sharing.api.openNodeLink(id, key);
          clearPendingLink();
          if (opened.kind !== kind && kind === "canvas") {
            set({ phase: "problem", problem: "access" });
            return;
          }
          await Promise.all([sharing.refresh().catch(() => {}), account.library.refresh().catch(() => {})]);
        } else if (kind === "canvas") {
          const access = await sharing.boardAccessOf(id);
          if (access.state === "gone") {
            set({ phase: "problem", problem: "access" });
            return;
          }
          if (access.role === "owner") {
            // The account's own board, made on another device: the library
            // brings it in and the page opens it as its own.
            await account.library.refresh().catch(() => {});
            return;
          }
        } else {
          // A folder: the rows say whether it is shared with this account.
          if (!sharing.row(id)) await Promise.all([sharing.refresh().catch(() => {}), account.library.refresh().catch(() => {})]);
          if (!sharing.row(id) && !sharing.entry(id)) {
            set({ phase: "problem", problem: "access" });
            return;
          }
        }
        if (!key) {
          // Shared by email: the name others see is asked for before the first open.
          const profile = sharing.profile === undefined ? await sharing.ensureProfile() : sharing.profile;
          if (profile === null && navigator.onLine) return set({ phase: "profile" });
        }
        void sharing.api.markNodeOpened(id).then(() => sharing.refresh()).catch(() => {});
        set({ phase: "open" });
      } catch (error) {
        const failure = shareFailure(error);
        if (failure?.message === "profile_required") return set({ phase: "profile" });
        if (failure) clearPendingLink();
        if (failure?.message === "sharing_paused") return set({ phase: "problem", problem: "paused" });
        if (failure?.message === "board_full") return set({ full: fullCount(failure.details) ?? 30, phase: "problem", problem: "full" });
        if (failure?.message === "sharing_disabled") return set({ phase: "problem", problem: "disabled" });
        if (failure) return set({ phase: "problem", problem: "access" });
        if (error instanceof RemoteError && error.failure !== "rejected") {
          // Offline: what this device holds still opens.
          if (kind === "folder" ? sharing.row(id) !== null : await heldHere(id)) return set({ phase: "open" });
          return set({ phase: "problem", problem: "offline" });
        }
        set({ phase: "problem", problem: "access" });
      }
    })();
    return () => {
      live = false;
    };
  }, [attempt, id, kind]);

  return [state, () => setAttempt((n) => n + 1)];
}

/** The profile dialog, then another attempt (§1.4 step 2). */
export function ProfileGate({ onDone }: { onDone: () => void }) {
  const router = useRouter();
  return <ProfileDialog onDone={(profile) => (profile ? onDone() : router.push("/app"))} />;
}

/** The page for a link that does not open (§1.4). */
export function OpenProblemPage({ full, problem }: { full?: number; problem: OpenProblem }) {
  const s = useShareStrings();
  const [title, text] =
    problem === "paused"
      ? [s.pausedTitle, s.pausedText]
      : problem === "full"
        ? [s.fullTitle, s.fullText(full ?? 30)]
        : problem === "disabled"
          ? [s.disabledTitle, ""]
          : problem === "offline"
            ? [s.offlineTitle, s.offlineText]
            : [s.needAccessTitle, s.needAccessText];
  return (
    <div className={styles.page} data-problem={problem} data-testid="share-open-problem">
      <h1>{title}</h1>
      {text ? <p>{text}</p> : null}
      <Link href="/app">{s.allBoards}</Link>
    </div>
  );
}

/** A folder link (`/app?folder=…#k=…`) for a folder that is not the account's own: opened, then shown on Shared with me. */
export function SharedFolderOpen({ id }: { id: string }) {
  const [state, retry] = useOpenShared(id, "folder");
  const router = useRouter();
  useEffect(() => {
    if (state.phase === "open") router.replace(sharedFolderHref(id));
  }, [id, router, state.phase]);
  if (state.phase === "profile") return <ProfileGate onDone={retry} />;
  if (state.phase === "problem") return <OpenProblemPage full={state.full} problem={state.problem} />;
  return null;
}
