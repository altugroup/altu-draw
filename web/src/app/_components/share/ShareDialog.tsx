// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useCallback, useEffect, useState } from "react";
import { itemUrl, normaliseEmail, type ItemKind, type ShareRole } from "../../_lib/share/logic";
import { useSafetyStrings, type SafetyStrings } from "../../_lib/share/safetyStrings";
import { fullCount, useShareStrings, type ShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { shareFailure } from "../../_lib/store/shareRemote";
import type { LinkAccessJson, NodePersonRow } from "../../_lib/store/supabase";
import { openPaywall } from "../../_lib/ui/dialogs";
import libraryStyles from "../library/library.module.css";
import { useSafety, type BlockTarget, type ReportTarget } from "./Safety";
import { Avatar, copyText, ProfileDialog, ShareModal, Toast, useToast } from "./ShareBits";
import styles from "./share.module.css";

export type ShareTarget = { id: string; kind: ItemKind; name: string };

type Confirm =
  | { kind: "link"; mode: "restricted" | "link"; role: ShareRole; text: string }
  | { kind: "reset" }
  | null;

const origin = () => (typeof window === "undefined" ? "" : window.location.origin);

/** Words for a refused sharing call. */
function problemText(error: unknown, s: ShareStrings): string {
  const failure = shareFailure(error);
  if (!failure) return s.shareOffline;
  if (failure.message === "sharing_disabled") return s.disabledTitle;
  if (failure.message === "board_full") return `${s.fullTitle} — ${s.fullText(fullCount(failure.details) ?? 30)}`;
  if (failure.message === "invite_rate_limited") return s.inviteRateLimited;
  if (failure.code === "22023") return s.invalidEmail;
  return s.shareFailed;
}

/**
 * The share dialog (spec/collaboration.md §1.6, §1.8): for the owner,
 * people by email with roles, invites, general access, the link and the
 * invite message; for a member, the people with access, read only.
 */
export function ShareDialog({ onClose, target }: { onClose: () => void; target: ShareTarget }) {
  const s = useShareStrings();
  const account = getApp().account!;
  const owner = account.library.get(target.id) !== null;
  const paused = owner && account.billing.limited;
  const [people, setPeople] = useState<NodePersonRow[] | null>(null);
  const [invites, setInvites] = useState<{ email: string; id: string }[]>([]);
  const [link, setLink] = useState<LinkAccessJson | null>(null);
  const [email, setEmail] = useState("");
  const [role, setRole] = useState<ShareRole>("editor");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState<Confirm>(null);
  const [needProfile, setNeedProfile] = useState(false);
  const [lastInvited, setLastInvited] = useState<string | null>(null);
  const [suggestions, setSuggestions] = useState<{ display_name: string | null; email: string }[]>([]);
  const [toast, showToast] = useToast();
  const share = account.sharing;
  const ss = useSafetyStrings();
  const safetyHost = useSafety({ onBlocked: () => void load(), toast: showToast });
  // Report and block (§13): not on oneself, not on invites; reload the list after a block.
  const safety: Safety = {
    block: (person) => safetyHost.block(person),
    boardId: target.kind === "canvas" ? target.id : null,
    report: safetyHost.report,
    self: account.user.id,
    ss,
  };

  const load = useCallback(async () => {
    const api = shareApi();
    try {
      const [rows, access, pending] = await Promise.all([
        api.nodePeople(target.id),
        owner ? api.getSharing(target.id) : Promise.resolve(null),
        owner ? api.pendingInvites(target.id) : Promise.resolve([]),
      ]);
      setPeople(rows);
      setLink(access);
      setInvites(pending);
    } catch (problem) {
      setError(problemText(problem, s));
    }
  }, [owner, s, target.id]);

  useEffect(() => {
    void load();
  }, [load]);

  // Suggestions while typing: people already on the owner's other items (§1.3).
  useEffect(() => {
    if (!owner || email.trim().length < 1 || email.includes(",")) {
      setSuggestions([]);
      return;
    }
    let live = true;
    const timer = window.setTimeout(() => {
      void shareApi()
        .shareSuggestions(email)
        .then((rows) => live && setSuggestions(rows.filter((row) => row.email !== email.trim().toLowerCase())))
        .catch(() => {});
    }, 150);
    return () => {
      live = false;
      window.clearTimeout(timer);
    };
  }, [email, owner]);

  const run = async (work: () => Promise<unknown>) => {
    setBusy(true);
    setError(null);
    try {
      await work();
      await load();
      void share.refresh().catch(() => {});
    } catch (problem) {
      const failure = shareFailure(problem);
      if (failure?.message === "profile_required") setNeedProfile(true);
      else if (failure?.message === "plan_required_sharing") openPaywall("sharing");
      else setError(problemText(problem, s));
    } finally {
      setBusy(false);
    }
  };

  /**
   * After removing someone or changing their role: `kick` on the open
   * board's channel when the board is this item or inside it (§4.3), so
   * their device asks the server at once. A courtesy; the rotation decides.
   */
  const kick = (user: string, reason: "removed" | "role") => {
    const seen = new Set<string>();
    for (let at = account.live.boardId; at && !seen.has(at); at = account.library.get(at)?.parentId ?? null) {
      seen.add(at);
      if (at === target.id) {
        account.live.kick(user, reason);
        return;
      }
    }
  };

  const invite = (address = email) => {
    const normal = normaliseEmail(address);
    if (!normal) {
      setError(s.invalidEmail);
      return;
    }
    void run(async () => {
      await shareApi().inviteToNode(target.id, normal, role);
      setLastInvited(normal);
      setEmail("");
      setSuggestions([]);
    });
  };

  const direct = (people ?? []).filter((row) => row.role !== "owner" && row.via === null);
  const inherited = (people ?? []).filter((row) => row.role !== "owner" && row.via !== null);
  const ownerRow = (people ?? []).find((row) => row.role === "owner");
  const linkMembers = direct.filter((row) => row.source === "link" && row.user_id !== null).length;
  const count = direct.length;

  const changeAccess = (mode: "restricted" | "link", nextRole: ShareRole) => {
    const losing = mode === "restricted" && link?.mode === "link";
    const lowering = mode === "link" && link?.mode === "link" && link.role === "editor" && nextRole === "viewer";
    if ((losing || lowering) && linkMembers > 0) {
      setConfirm({ kind: "link", mode, role: nextRole, text: losing ? s.linkMembersLose(linkMembers) : s.linkMembersViewOnly(linkMembers) });
      return;
    }
    void run(() => shareApi().setLinkAccess(target.id, mode, nextRole));
  };

  const url = (withKey: boolean) => itemUrl(origin(), { id: target.id, key: withKey ? (link?.key ?? null) : null, kind: target.kind });

  const copyLink = async () => {
    if (await copyText(url(owner))) showToast(s.linkCopied);
  };

  const copyInvite = async (address: string) => {
    if (await copyText(s.inviteMessage(address, url(false)))) showToast(s.inviteCopied);
  };

  const title = target.kind === "folder" ? s.shareFolderTitle(target.name) : s.shareTitle(target.name);

  if (needProfile) {
    return (
      <ProfileDialog
        onDone={(profile) => {
          setNeedProfile(false);
          if (profile && email) invite();
        }}
      />
    );
  }

  return (
    <ShareModal onClose={onClose} testId="share-dialog" title={owner ? title : s.peopleWithAccess}>
      {paused ? (
        <div className={styles.paused} data-testid="share-paused">
          <p style={{ margin: "0 0 8px" }}>{s.ownerPaused}</p>
          <button className={libraryStyles.primary} onClick={() => openPaywall("sharing")} type="button">
            {s.subscribe}
          </button>
        </div>
      ) : null}

      {owner ? (
        <>
          <h3 className={styles.section}>{s.addPeople}</h3>
          {target.kind === "folder" ? <p className={styles.note}>{s.folderAddNote}</p> : null}
          <form
            className={styles.addRow}
            onSubmit={(event) => {
              event.preventDefault();
              invite();
            }}
          >
            <input
              aria-label={s.addPeoplePlaceholder}
              autoComplete="off"
              className={styles.input}
              data-testid="share-email"
              disabled={paused}
              inputMode="email"
              onChange={(event) => setEmail(event.target.value)}
              placeholder={s.addPeoplePlaceholder}
              type="email"
              value={email}
            />
            <RolePicker disabled={paused} onChange={setRole} s={s} testId="share-role" value={role} />
            <button className={libraryStyles.primary} data-testid="share-invite" disabled={paused || busy || !email.trim()} type="submit">
              {s.invite}
            </button>
            {suggestions.length > 0 ? (
              <ul className={styles.suggestions} data-testid="share-suggestions">
                {suggestions.map((row) => (
                  <li key={row.email}>
                    <button onClick={() => invite(row.email)} type="button">
                      <strong>{row.display_name ?? row.email}</strong>
                      {row.display_name ? <span className={styles.personSub}>{row.email}</span> : null}
                    </button>
                  </li>
                ))}
              </ul>
            ) : null}
          </form>
        </>
      ) : null}

      {error ? (
        <p className={styles.error} data-testid="share-error" role="alert">
          {error}
        </p>
      ) : null}

      <h3 className={styles.section}>{s.peopleWithAccess}</h3>
      <ul className={styles.people} data-testid="share-people">
        <li className={styles.person} data-testid="share-owner">
          <Avatar colour={ownerRow?.colour ?? null} name={ownerRow?.display_name ?? null} />
          <span className={styles.personText}>
            <span className={styles.personName}>{owner ? s.youOwner : `${ownerRow?.display_name ?? s.someone} · ${s.owner}`}</span>
            {owner && ownerRow?.email ? <span className={styles.personSub}>{ownerRow.email}</span> : null}
          </span>
          {!owner && ownerRow ? (
            <span className={styles.personActions}>
              <SafetyButtons row={ownerRow} safety={safety} someone={s.someone} />
            </span>
          ) : null}
        </li>
        {direct.map((row) => (
          <PersonRow
            busy={busy}
            invites={invites}
            key={row.user_id ?? `invite:${row.email}`}
            onCancel={(id) => run(() => shareApi().cancelInvite(id))}
            onCopyInvite={copyInvite}
            onRemove={(user) =>
              run(async () => {
                await shareApi().removeMember(target.id, user);
                kick(user, "removed");
              })
            }
            onResend={(address, as) => run(() => shareApi().inviteToNode(target.id, address, as))}
            onRole={(user, as) =>
              run(async () => {
                await shareApi().setMemberRole(target.id, user, as);
                kick(user, "role");
              })
            }
            owner={owner}
            paused={paused}
            row={row}
            s={s}
            safety={safety}
          />
        ))}
      </ul>
      {owner ? <p className={styles.note}>{s.peopleCount(count, account.sharing.maxMembers)}</p> : null}
      {groupByFolder(inherited).map(([via, rows]) => (
        <div key={via.id}>
          <h3 className={styles.section}>{s.fromFolder(via.name)}</h3>
          <ul className={styles.people}>
            {rows.map((row) => (
              <PersonRow busy owner={false} invites={[]} key={row.user_id ?? `invite:${row.email}`} paused row={row} s={s} safety={safety} />
            ))}
          </ul>
        </div>
      ))}

      {owner && link ? (
        <>
          <h3 className={styles.section}>{s.generalAccess}</h3>
          <div className={styles.access}>
            <select
              aria-label={s.generalAccess}
              className={styles.select}
              data-testid="share-general"
              disabled={busy}
              onChange={(event) => changeAccess(event.target.value as "restricted" | "link", link.role)}
              value={link.mode}
            >
              <option value="restricted">{s.restricted}</option>
              <option disabled={paused} value="link">
                {s.anyoneWithLink}
              </option>
            </select>
            {link.mode === "link" ? (
              <RolePicker disabled={busy || paused} onChange={(next) => changeAccess("link", next)} s={s} testId="share-link-role" value={link.role} />
            ) : null}
          </div>
          <p className={styles.note}>{link.mode === "link" ? s.anyoneHint : s.restrictedHint}</p>
        </>
      ) : null}

      {confirm ? (
        <div className={styles.confirm} data-testid="share-confirm" role="alertdialog">
          <p style={{ margin: "0 0 8px" }}>{confirm.kind === "reset" ? s.resetLinkText : confirm.text}</p>
          <div className={styles.access}>
            <button className={libraryStyles.secondary} onClick={() => setConfirm(null)} type="button">
              {s.cancel}
            </button>
            <button
              className={libraryStyles.primary}
              data-testid="share-confirm-ok"
              onClick={() => {
                const pending = confirm;
                setConfirm(null);
                if (pending.kind === "reset") void run(() => shareApi().resetLink(target.id));
                else void run(() => shareApi().setLinkAccess(target.id, pending.mode, pending.role));
              }}
              type="button"
            >
              {confirm.kind === "reset" ? s.resetLink : s.confirm}
            </button>
          </div>
        </div>
      ) : null}

      <div className={styles.actions}>
        {owner ? (
          <>
            <button className={libraryStyles.secondary} data-testid="share-reset" disabled={busy || !link} onClick={() => setConfirm({ kind: "reset" })} type="button">
              {s.resetLink}
            </button>
            <button
              className={libraryStyles.secondary}
              data-testid="share-copy-invite"
              disabled={!lastInvited && !normaliseEmail(email)}
              onClick={() => void copyInvite(normaliseEmail(email) ?? lastInvited!)}
              type="button"
            >
              {s.copyInvite}
            </button>
          </>
        ) : null}
        <button className={libraryStyles.secondary} data-testid="share-copy-link" disabled={owner && !link} onClick={() => void copyLink()} type="button">
          {s.copyLink}
        </button>
        <button className={libraryStyles.primary} onClick={onClose} type="button">
          {s.close}
        </button>
      </div>
      <Toast text={toast} />
      {safetyHost.dialogs}
    </ShareModal>
  );
}

const shareApi = () => getApp().account!.sharing.api;

function groupByFolder(rows: NodePersonRow[]): [{ id: string; name: string }, NodePersonRow[]][] {
  const out = new Map<string, [{ id: string; name: string }, NodePersonRow[]]>();
  for (const row of rows) {
    const key = row.via!;
    if (!out.has(key)) out.set(key, [{ id: key, name: row.via_name ?? "" }, []]);
    out.get(key)![1].push(row);
  }
  return [...out.values()];
}

function RolePicker({
  disabled,
  onChange,
  s,
  testId,
  value,
}: {
  disabled?: boolean;
  onChange: (role: ShareRole) => void;
  s: ShareStrings;
  testId?: string;
  value: ShareRole;
}) {
  return (
    <select
      aria-label={s.canEdit}
      className={styles.select}
      data-testid={testId}
      disabled={disabled}
      onChange={(event) => onChange(event.target.value as ShareRole)}
      value={value}
    >
      <option value="editor">{s.canEdit}</option>
      <option value="viewer">{s.canView}</option>
    </select>
  );
}

function PersonRow({
  busy,
  invites,
  onCancel,
  onCopyInvite,
  onRemove,
  onResend,
  onRole,
  owner,
  paused,
  row,
  s,
  safety,
}: {
  busy: boolean;
  invites: { email: string; id: string }[];
  onCancel?: (inviteId: string) => void;
  onCopyInvite?: (email: string) => void;
  onRemove?: (user: string) => void;
  onResend?: (email: string, role: ShareRole) => void;
  onRole?: (user: string, role: ShareRole) => void;
  owner: boolean;
  paused: boolean;
  row: NodePersonRow;
  s: ShareStrings;
  safety: Safety;
}) {
  const invited = row.status === "invited";
  const name = invited ? s.invited : (row.display_name ?? s.someone);
  const subs = [owner && row.email ? row.email : null, row.source === "link" ? s.joinedWithLink : null].filter(Boolean);
  const role = row.role === "owner" ? "editor" : row.role;
  const invite = row.user_id === null ? invites.find((entry) => entry.email === row.email) : undefined;
  return (
    <li className={styles.person} data-status={row.status} data-testid="share-person">
      <Avatar colour={row.colour} name={invited ? null : row.display_name} />
      <span className={styles.personText}>
        <span className={styles.personName}>{name}</span>
        {subs.length > 0 ? <span className={styles.personSub}>{subs.join(" · ")}</span> : null}
      </span>
      <span className={styles.personActions}>
        {owner && row.user_id !== null && onRole ? (
          <RolePicker disabled={busy || paused} onChange={(next) => onRole(row.user_id!, next)} s={s} value={role} />
        ) : (
          <span className={styles.personSub}>{role === "editor" ? s.canEdit : s.canView}</span>
        )}
        {owner && invited && row.email && onResend ? (
          <button className={styles.linkButton} disabled={busy || paused} onClick={() => onResend(row.email!, role)} type="button">
            {s.resend}
          </button>
        ) : null}
        {owner && invited && row.email && onCopyInvite ? (
          <button className={styles.linkButton} onClick={() => onCopyInvite(row.email!)} type="button">
            {s.copyInvite}
          </button>
        ) : null}
        {owner && row.user_id === null && invite && onCancel ? (
          <button className={styles.linkButton} data-testid="share-cancel-invite" disabled={busy} onClick={() => onCancel(invite.id)} type="button">
            {s.cancelInvite}
          </button>
        ) : null}
        {owner && row.user_id !== null && onRemove ? (
          <button className={styles.linkButton} data-testid="share-remove" disabled={busy} onClick={() => onRemove(row.user_id!)} type="button">
            {s.remove}
          </button>
        ) : null}
        {invited ? null : <SafetyButtons row={row} safety={safety} someone={s.someone} />}
      </span>
    </li>
  );
}

type Safety = {
  block: (person: BlockTarget) => void;
  boardId: string | null;
  report: (target: ReportTarget) => void;
  self: string;
  ss: SafetyStrings;
};

/** Report user… and Block user beside a person (§13.1, §13.2): never oneself or an invite. */
function SafetyButtons({ row, safety, someone }: { row: NodePersonRow; safety: Safety; someone: string }) {
  const userId = row.user_id;
  if (!userId || userId === safety.self || row.status === "invited") return null;
  const name = row.display_name ?? someone;
  return (
    <>
      {safety.boardId ? (
        <button
          className={styles.linkButton}
          data-testid="people-report"
          onClick={() => safety.report({ boardId: safety.boardId!, kind: "user", name, userId })}
          type="button"
        >
          {safety.ss.reportUser}
        </button>
      ) : null}
      <button className={styles.linkButton} data-testid="people-block" onClick={() => safety.block({ name, userId })} type="button">
        {safety.ss.blockUser}
      </button>
    </>
  );
}
