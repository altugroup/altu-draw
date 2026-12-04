// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { REPORT_DETAILS_MAX, REPORT_REASONS, useSafetyStrings } from "../../_lib/share/safetyStrings";
import { getApp } from "../../_lib/store/account";
import { shareFailure } from "../../_lib/store/shareRemote";
import { useSharing } from "../../_lib/store/useShare";
import type { ReportReason } from "../../_lib/store/supabase";
import libraryStyles from "../library/library.module.css";
import { Avatar, ShareModal, Toast, useToast } from "./ShareBits";
import styles from "./share.module.css";

/**
 * Reporting and blocking (spec/collaboration.md §13): the report sheet and
 * the block confirmation. A component that offers Report or Block uses
 * `useSafety()` and renders its `dialogs`.
 */

/** What a report is about. `userId` names the person (Report user, a comment's resolved author). */
export type ReportTarget = {
  boardId: string;
  itemId?: string;
  kind: "board" | "comment" | "user";
  name?: string | null;
  userId?: string | null;
};

export type BlockTarget = { name: string; userId: string };

/** Block someone now (§13.2): the open board learns first if its access went with it. */
export async function blockPerson(userId: string): Promise<void> {
  const account = getApp().account;
  if (!account) return;
  await account.sharing.block(userId, () => account.live.refresh());
}

/**
 * `options.toast` shows the notes in the host's own toast (a host inside a
 * modal dialog: a toast outside it would be hidden behind it);
 * `options.onBlocked` runs after a block (to read a list again).
 */
export function useSafety(options: { onBlocked?: (target: BlockTarget) => void; toast?: (text: string) => void } = {}): {
  block: (target: BlockTarget) => void;
  dialogs: ReactNode;
  report: (target: ReportTarget) => void;
} {
  const [reporting, setReporting] = useState<ReportTarget | null>(null);
  const [blocking, setBlocking] = useState<BlockTarget | null>(null);
  const [ownToast, showOwnToast] = useToast();
  const showToast = options.toast ?? showOwnToast;
  const toast = options.toast ? null : ownToast;
  const s = useSafetyStrings();

  const doBlock = async (target: BlockTarget) => {
    try {
      await blockPerson(target.userId);
      showToast(s.blocked(target.name));
      options.onBlocked?.(target);
    } catch {
      showToast(s.blockFailed);
    }
  };

  // On document.body: hosts sit inside the board, whose input must not see these.
  const open = reporting !== null || blocking !== null || toast !== null;
  const dialogs = !open || typeof document === "undefined" ? null : createPortal(
    <>
      {reporting ? (
        <ReportSheet
          onAlsoBlock={(target) => {
            setReporting(null);
            void doBlock(target);
          }}
          onClose={() => setReporting(null)}
          target={reporting}
        />
      ) : null}
      {blocking ? (
        <BlockConfirm
          onCancel={() => setBlocking(null)}
          onConfirm={() => {
            const target = blocking;
            setBlocking(null);
            void doBlock(target);
          }}
          target={blocking}
        />
      ) : null}
      <Toast text={toast} />
    </>,
    document.body
  );

  return {
    block: (target) => setBlocking(target),
    dialogs,
    report: (target) => {
      // Whether "Also block" is offered depends on the blocked list.
      const sharing = getApp().account?.sharing;
      if (sharing && sharing.blocked === null) void sharing.loadBlocked().catch(() => {});
      setReporting(target);
    },
  };
}

function ReportSheet({
  onAlsoBlock,
  onClose,
  target,
}: {
  onAlsoBlock: (target: BlockTarget) => void;
  onClose: () => void;
  target: ReportTarget;
}) {
  const s = useSafetyStrings();
  const [reason, setReason] = useState<ReportReason | null>(null);
  const [details, setDetails] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const sharing = getApp().account?.sharing ?? null;
  const name = target.name ?? null;
  const title = target.kind === "board" ? s.titleBoard : target.kind === "comment" ? s.titleComment : s.titleUser(name ?? s.former);

  const send = async () => {
    if (!reason || !sharing) return;
    setBusy(true);
    setError(null);
    try {
      const text = details.trim();
      await sharing.report({
        board_id: target.boardId,
        details: text ? text : null,
        item_id: target.itemId ?? null,
        reason,
        reported_user_id: target.userId ?? null,
      });
      setSent(true);
    } catch (problem) {
      const failure = shareFailure(problem);
      setError(failure ? (failure.message === "report_rate_limited" ? s.rateLimited : s.failed) : s.offline);
    } finally {
      setBusy(false);
    }
  };

  if (sent) {
    const person = target.userId && name && !sharing?.isBlocked(target.userId) ? { name, userId: target.userId } : null;
    return (
      <ShareModal onClose={onClose} testId="report-sheet" title={title}>
        <p className={libraryStyles.dialogText} data-testid="report-sent">
          {s.sent}
        </p>
        <div className={styles.actions}>
          {person ? (
            <button className={libraryStyles.destructive} data-testid="report-also-block" onClick={() => onAlsoBlock(person)} type="button">
              {s.alsoBlock(person.name)}
            </button>
          ) : null}
          <button className={libraryStyles.primary} data-testid="report-done" onClick={onClose} type="button">
            {s.done}
          </button>
        </div>
      </ShareModal>
    );
  }

  return (
    <ShareModal onClose={onClose} testId="report-sheet" title={title}>
      <form
        onKeyDown={(event) => event.stopPropagation()}
        onSubmit={(event) => {
          event.preventDefault();
          void send();
        }}
      >
        <fieldset aria-label={s.reason} className={styles.reasons}>
          {REPORT_REASONS.map((code) => (
            <label className={styles.reason} data-testid={`report-reason-${code}`} key={code}>
              <input checked={reason === code} name="reason" onChange={() => setReason(code)} type="radio" value={code} />
              {s.reasons[code]}
            </label>
          ))}
        </fieldset>
        <label className={styles.field}>
          {s.details}
          <textarea
            className={`${styles.input} ${styles.details}`}
            data-testid="report-details"
            maxLength={REPORT_DETAILS_MAX}
            onChange={(event) => setDetails(event.target.value.slice(0, REPORT_DETAILS_MAX))}
            value={details}
          />
        </label>
        {error ? (
          <p className={styles.error} data-testid="report-error" role="alert">
            {error}
          </p>
        ) : null}
        <div className={styles.actions}>
          <button className={libraryStyles.secondary} data-testid="report-cancel" onClick={onClose} type="button">
            {s.cancel}
          </button>
          <button className={libraryStyles.primary} data-testid="report-send" disabled={!reason || busy} type="submit">
            {s.send}
          </button>
        </div>
      </form>
    </ShareModal>
  );
}

function BlockConfirm({ onCancel, onConfirm, target }: { onCancel: () => void; onConfirm: () => void; target: BlockTarget }) {
  const s = useSafetyStrings();
  return (
    <ShareModal onClose={onCancel} testId="block-confirm" title={s.blockTitle(target.name)}>
      <p className={libraryStyles.dialogText}>{s.blockText}</p>
      <div className={styles.actions}>
        <button className={libraryStyles.secondary} data-testid="block-cancel" onClick={onCancel} type="button">
          {s.cancel}
        </button>
        <button className={libraryStyles.destructive} data-testid="block-confirm-button" onClick={onConfirm} type="button">
          {s.block}
        </button>
      </div>
    </ShareModal>
  );
}

/**
 * Settings → Account → Blocked users (§13.2): each blocked person with
 * Unblock. Shown while sharing is on.
 */
export function BlockedUsers() {
  const s = useSafetyStrings();
  const sharing = useSharing();
  const enabled = sharing?.enabled === true;
  const [problem, setProblem] = useState(false);
  useEffect(() => {
    if (enabled) void getApp().account?.sharing.loadBlocked().catch(() => setProblem(true));
  }, [enabled]);
  if (!enabled || !sharing) return null;
  const rows = sharing.blocked;
  return (
    <div className={styles.nameOthersSee} data-testid="blocked-users">
      <span className={styles.nameOthersSeeLabel}>{s.blockedUsers}</span>
      {rows === null ? (
        problem ? <span className={styles.nameOthersSeeNote}>{s.listFailed}</span> : null
      ) : rows.length === 0 ? (
        <span className={styles.nameOthersSeeNote} data-testid="blocked-empty">
          {s.noneBlocked}
        </span>
      ) : (
        <ul className={styles.blockedList}>
          {rows.map((row) => (
            <li className={styles.blockedRow} data-testid="blocked-user" key={row.user_id}>
              <Avatar colour={row.colour} name={row.display_name} />
              <span className={styles.personName}>{row.display_name ?? s.former}</span>
              <button
                className={styles.linkButton}
                data-testid="blocked-unblock"
                onClick={() => void sharing.unblock(row.user_id).catch(() => setProblem(true))}
                type="button"
              >
                {s.unblock}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
