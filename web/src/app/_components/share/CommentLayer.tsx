// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { toScreen } from "../../_lib/board/camera";
import { charsOver, type CommentRecord, type Thread } from "../../_lib/board/comments";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import type { Point } from "../../_lib/board/types";
import { initials } from "../../_lib/share/logic";
import { useSafetyStrings } from "../../_lib/share/safetyStrings";
import { useTeachingStrings, type TeachingStrings } from "../../_lib/share/teachingStrings";
import { getApp } from "../../_lib/store/account";
import { boardExtras } from "../../_lib/store/boardExtras";
import type { AuthorShown, CommentsStore } from "../../_lib/store/comments";
import { useCamera } from "../board/useEngineState";
import { colourOf, inkOn } from "./PresenceLayer";
import { useSafety, type ReportTarget } from "./Safety";
import styles from "./teaching.module.css";

/**
 * Comment pins (spec/collaboration.md §7.6.5) on every board, shared or
 * not: a marker per thread at its anchor (resolved ones only when "Show
 * resolved comments" is on), the draft pin and its composer while the
 * Comment tool places one, and the open thread beside its pin. Pins are
 * buttons over the board, so a press on one never reaches a tool.
 */

const GREY = "#8a8d99";

function useComments(): CommentsStore | null {
  const store = getApp().account?.comments ?? null;
  useSyncExternalStore(
    (listener) => store?.subscribe(listener) ?? (() => {}),
    () => store?.getVersion() ?? 0,
    () => 0
  );
  return store;
}

function shownName(author: AuthorShown, t: TeachingStrings): string {
  if (author.kind === "former") return t.former;
  if (author.kind === "self") return author.name || t.you;
  return author.name || t.former;
}

function shownColour(author: AuthorShown, store: CommentsStore): string {
  if (author.kind === "former") return GREY;
  if (author.kind === "self") return colourOf(getApp().account?.sharing.profile?.colour ?? null);
  void store;
  return colourOf(author.colour);
}

/** "now", "{n} min", "{n} h", then the date (§7.6.5). */
function when(at: number, now: number, t: TeachingStrings, lang: string): string {
  const minutes = Math.floor((now - at) / 60_000);
  if (minutes < 1) return t.now;
  if (minutes < 60) return t.minutes(minutes);
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return t.hours(hours);
  return new Date(at).toLocaleDateString(lang === "sv" ? "sv-SE" : "en-GB", { day: "numeric", month: "short", year: "numeric" });
}

/** The text field with the over-limit note, posting on Cmd/Ctrl+Enter and cancelling on Escape. */
function Field({
  initial = "",
  label,
  onCancel,
  onSubmit,
  placeholder,
  submit,
  testId,
}: {
  initial?: string;
  label: string;
  onCancel?: () => void;
  onSubmit: (text: string) => boolean | void;
  placeholder: string;
  submit: string;
  testId: string;
}) {
  const t = useTeachingStrings();
  const [text, setText] = useState(initial);
  const ref = useRef<HTMLTextAreaElement | null>(null);
  useEffect(() => {
    ref.current?.focus();
  }, []);
  const over = charsOver(text);
  const empty = text.trim().length === 0;
  const send = () => {
    if (empty || over > 0) return;
    if (onSubmit(text) !== false) setText("");
  };
  return (
    <div className={styles.comment}>
      <textarea
        aria-label={label}
        className={styles.field}
        data-testid={`${testId}-field`}
        onChange={(event) => setText(event.target.value)}
        onKeyDown={(event) => {
          event.stopPropagation();
          if (event.key === "Escape" && onCancel) {
            event.preventDefault();
            onCancel();
          } else if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
            event.preventDefault();
            send();
          }
        }}
        placeholder={placeholder}
        ref={ref}
        value={text}
      />
      {over > 0 ? <span className={styles.over}>{t.tooLong(over)}</span> : null}
      <div className={styles.actions}>
        <button className={styles.primary} data-testid={`${testId}-submit`} disabled={empty || over > 0} onClick={send} type="button">
          {submit}
        </button>
        {onCancel ? (
          <button className={styles.action} data-testid={`${testId}-cancel`} onClick={onCancel} type="button">
            {t.cancel}
          </button>
        ) : null}
      </div>
    </div>
  );
}

function CommentItem({
  comment,
  isRoot,
  lang,
  now,
  onDeleted,
  onReport,
  resolved,
  store,
  writable,
}: {
  comment: CommentRecord;
  isRoot: boolean;
  lang: string;
  now: number;
  onDeleted: () => void;
  onReport: (target: ReportTarget) => void;
  resolved: boolean;
  store: CommentsStore;
  writable: boolean;
}) {
  const t = useTeachingStrings();
  const ss = useSafetyStrings();
  const [editing, setEditing] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const author = store.author(comment.d.author);
  const name = shownName(author, t);
  const reportable = getApp().account?.sharing.enabled ? store.reportable(comment.d.author) : null;
  const can = (action: "resolve" | "edit" | "delete") => store.allowed(action, writable, comment.d.author);
  return (
    <div className={styles.comment} data-comment-id={comment.id} data-testid={isRoot ? "comment-root" : "comment-reply"}>
      <div className={styles.commentHead}>
        <span className={styles.small} style={{ background: shownColour(author, store), color: inkOn(shownColour(author, store)) }}>
          {author.kind === "former" ? "?" : initials(name) || "?"}
        </span>
        <span className={styles.author} data-testid="comment-author">
          {name}
        </span>
        <span className={styles.time}>
          {when(comment.d.at, now, t, lang)}
          {comment.d.edited ? ` ${t.edited}` : ""}
        </span>
      </div>
      {editing ? (
        <Field
          initial={comment.d.text}
          label={t.edit}
          onCancel={() => setEditing(false)}
          onSubmit={(text) => {
            const ok = store.edit(comment.id, text);
            if (ok) setEditing(false);
            return ok;
          }}
          placeholder={t.composer}
          submit={t.save}
          testId="comment-edit"
        />
      ) : (
        <p className={styles.text} data-testid="comment-text">
          {comment.d.text}
        </p>
      )}
      {confirming ? (
        <div className={styles.actions}>
          <span>{t.confirmDelete}</span>
          <button
            className={styles.action}
            data-danger=""
            data-testid="comment-confirm-delete"
            onClick={() => {
              store.remove(comment.id);
              setConfirming(false);
              onDeleted();
            }}
            type="button"
          >
            {t.deleteThread}
          </button>
          <button className={styles.action} onClick={() => setConfirming(false)} type="button">
            {t.cancel}
          </button>
        </div>
      ) : editing ? null : (
        <div className={styles.actions}>
          {isRoot && can("resolve") ? (
            <button className={styles.action} data-testid="comment-resolve" onClick={() => store.setResolved(comment.id, !resolved)} type="button">
              {resolved ? t.reopen : t.resolve}
            </button>
          ) : null}
          {can("edit") ? (
            <button className={styles.action} data-testid="comment-edit" onClick={() => setEditing(true)} type="button">
              {t.edit}
            </button>
          ) : null}
          {can("delete") ? (
            <button
              className={styles.action}
              data-danger=""
              data-testid="comment-delete"
              onClick={() => (isRoot ? setConfirming(true) : store.remove(comment.id))}
              type="button"
            >
              {isRoot ? t.deleteThread : t.delete}
            </button>
          ) : null}
          {reportable && store.boardId ? (
            <button
              className={styles.action}
              data-testid="comment-report"
              onClick={() =>
                onReport({
                  boardId: store.boardId!,
                  itemId: comment.id,
                  kind: "comment",
                  name: reportable.userId && author.kind === "person" ? name : null,
                  userId: reportable.userId,
                })
              }
              type="button"
            >
              {ss.reportComment}
            </button>
          ) : null}
        </div>
      )}
    </div>
  );
}

function ThreadPopover({
  at,
  lang,
  onClose,
  onReport,
  store,
  thread,
  writable,
}: {
  at: Point;
  lang: string;
  onClose: () => void;
  onReport: (target: ReportTarget) => void;
  store: CommentsStore;
  thread: Thread;
  writable: boolean;
}) {
  const t = useTeachingStrings();
  const now = Date.now();
  return (
    <div
      aria-label={t.commentBy(shownName(store.author(thread.root.d.author), t))}
      className={styles.thread}
      data-board-ui=""
      data-palm-guard=""
      data-testid="comment-thread"
      onKeyDown={(event) => {
        if (event.key === "Escape") onClose();
      }}
      onPointerDown={(event) => event.stopPropagation()}
      role="dialog"
      style={{ left: at.x, top: at.y }}
    >
      <div className={styles.commentHead}>
        <span className={styles.author}>{t.comment}</span>
        <button className={styles.action} data-testid="comment-close" onClick={onClose} type="button">
          {t.close}
        </button>
      </div>
      {[thread.root, ...thread.replies].map((comment, index) => (
        <CommentItem
          comment={comment}
          isRoot={index === 0}
          key={comment.id}
          lang={lang}
          now={now}
          onDeleted={onClose}
          onReport={onReport}
          resolved={thread.resolved}
          store={store}
          writable={writable}
        />
      ))}
      {store.allowed("reply", writable) ? (
        <Field label={t.reply} onSubmit={(text) => store.reply(thread.root.id, text) !== null} placeholder={t.replyPlaceholder} submit={t.reply} testId="comment-reply" />
      ) : null}
    </div>
  );
}

/** Where a popover beside a pin goes: to its right, inside the board. */
function beside(pin: Point, width: number, height: number): Point {
  const x = pin.x + 34 + 300 > width ? Math.max(8, pin.x - 310) : pin.x + 34;
  const y = Math.min(Math.max(8, pin.y - 28), Math.max(8, height - 320));
  return { x, y };
}

export function CommentLayer({ engine, lang, writable }: { engine: BoardEngine; lang: string; writable: boolean }) {
  const t = useTeachingStrings();
  const store = useComments();
  const camera = useCamera(engine);
  const extras = useSyncExternalStore(boardExtras.subscribe, boardExtras.get, boardExtras.get);
  const safety = useSafety();
  const size = engine.viewport;
  const width = size?.width ?? 0;
  const height = size?.height ?? 0;
  if (!store || !store.boardId) return null;

  const threads = store.threads();
  const open = extras.openThread ? (threads.find((thread) => thread.root.id === extras.openThread) ?? null) : null;
  // A thread deleted elsewhere, or resolved while resolved ones are hidden, closes (§7.6.5).
  const openHidden = open && open.resolved && !extras.showResolved;
  if (extras.openThread && (!open || openHidden)) queueMicrotask(() => boardExtras.openThread(null));
  if (!extras.showComments) return safety.dialogs;

  const shown = threads.filter((thread) => extras.showResolved || !thread.resolved);
  const pinAt = (anchor: Point) => toScreen(camera, anchor);

  return (
    <>
    <div className={styles.pins} data-testid="comment-layer">
      {shown.map((thread) => {
        const anchor = thread.root.d.anchor!;
        const at = pinAt(anchor);
        if (at.x < -40 || at.y < -40 || at.x > width + 40 || at.y > height + 40) return null;
        const author = store.author(thread.root.d.author);
        const name = shownName(author, t);
        return (
          <button
            aria-label={t.commentBy(name)}
            className={styles.pin}
            data-board-ui=""
            data-palm-guard=""
            data-resolved={thread.resolved || undefined}
            data-testid="comment-pin"
            data-thread-id={thread.root.id}
            key={thread.root.id}
            onClick={() => boardExtras.openThread(extras.openThread === thread.root.id ? null : thread.root.id)}
            onPointerDown={(event) => event.stopPropagation()}
            style={{ background: shownColour(author, store), color: inkOn(shownColour(author, store)), left: at.x, top: at.y }}
            type="button"
          >
            {author.kind === "former" ? "?" : initials(name) || "?"}
            {thread.replies.length > 0 ? (
              <span aria-label={t.replies(thread.replies.length)} className={styles.badge}>
                {thread.replies.length}
              </span>
            ) : null}
            {thread.resolved ? <span className={styles.check}>✓</span> : null}
          </button>
        );
      })}
      {extras.draft ? (
        <>
          <span
            className={styles.pin}
            data-draft=""
            data-testid="comment-draft"
            style={{ background: colourOf(getApp().account?.sharing.profile?.colour ?? null), ...(() => {
              const at = pinAt(extras.draft!);
              return { left: at.x, top: at.y };
            })() }}
          />
          <div
            className={styles.thread}
            data-board-ui=""
            data-palm-guard=""
            data-testid="comment-composer"
            onPointerDown={(event) => event.stopPropagation()}
            role="dialog"
            style={(() => {
              const at = beside(pinAt(extras.draft!), width, height);
              return { left: at.x, top: at.y };
            })()}
          >
            <Field
              label={t.comment}
              onCancel={() => {
                boardExtras.draftAt(null);
                boardExtras.setTool(null);
              }}
              onSubmit={(text) => {
                const id = store.add(extras.draft!, text);
                if (!id) return false;
                boardExtras.setTool(null);
                boardExtras.draftAt(null);
                return true;
              }}
              placeholder={t.composer}
              submit={t.post}
              testId="comment-composer"
            />
          </div>
        </>
      ) : null}
      {open && !openHidden ? (
        <ThreadPopover
          at={beside(pinAt(open.root.d.anchor!), width, height)}
          lang={lang}
          onClose={() => boardExtras.openThread(null)}
          onReport={safety.report}
          store={store}
          thread={open}
          writable={writable}
        />
      ) : null}
    </div>
    {safety.dialogs}
    </>
  );
}
