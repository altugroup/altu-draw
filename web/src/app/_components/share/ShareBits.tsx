// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { useStrings } from "../../_lib/i18n";
import { cleanDisplayName, initials, PRESENCE_COLOURS } from "../../_lib/share/logic";
import { PRESENCE_STRINGS } from "../../_lib/share/presenceStrings";
import { useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { useSharing } from "../../_lib/store/useShare";
import type { Profile } from "../../_lib/store/shareRemote";
import libraryStyles from "../library/library.module.css";
import { inkOn } from "./PresenceLayer";
import styles from "./share.module.css";

/** An initials avatar in a presence colour (spec/collaboration.md §2.1). */
export function Avatar({ colour, name }: { colour: number | null; name: string | null }) {
  const background = PRESENCE_COLOURS[(colour ?? 0) % PRESENCE_COLOURS.length] ?? "#171c38";
  return (
    <span aria-hidden="true" className={styles.avatar} style={{ background, color: inkOn(background) }}>
      {initials(name ?? "") || "?"}
    </span>
  );
}

/** A modal dialog (the native `<dialog>`), closed by Escape or a click outside. */
export function ShareModal({
  children,
  onClose,
  testId,
  title,
}: {
  children: ReactNode;
  onClose: () => void;
  testId?: string;
  title: string;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    if (dialog && !dialog.open) dialog.showModal();
  }, []);
  return (
    <dialog
      aria-label={title}
      className={styles.dialog}
      data-testid={testId}
      onClick={(event) => {
        if (event.target === ref.current) onClose();
      }}
      onClose={onClose}
      ref={ref}
    >
      <h2 className={styles.title}>{title}</h2>
      {children}
    </dialog>
  );
}

/** A short note at the bottom of the screen. */
export function useToast(): [string | null, (text: string) => void] {
  const [toast, setToast] = useState<{ key: number; text: string } | null>(null);
  useEffect(() => {
    if (!toast) return;
    const timer = window.setTimeout(() => setToast(null), 3000);
    return () => window.clearTimeout(timer);
  }, [toast]);
  return [toast?.text ?? null, (text) => setToast({ key: Date.now(), text })];
}

export function Toast({ text }: { text: string | null }) {
  return text ? (
    <div className={styles.toast} data-testid="share-toast" role="status">
      {text}
    </div>
  ) : null;
}

/**
 * "How should others see you?" (§1.4 step 2): before a shared board opens
 * the first time and before the first share. A display name of 1–40
 * characters and one of the eight colours; Continue saves the profile.
 */
export function ProfileDialog({ onDone }: { onDone: (profile: Profile | null) => void }) {
  const s = useShareStrings();
  const sharing = getApp().account?.sharing;
  const [name, setName] = useState(sharing?.profile?.displayName ?? "");
  const [colour, setColour] = useState(sharing?.profile?.colour ?? sharing?.defaultColour() ?? 0);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const save = async () => {
    const clean = cleanDisplayName(name);
    if (!clean || !sharing) {
      setError(s.nameRequired);
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const profile = { colour, displayName: clean };
      await sharing.saveProfile(profile);
      onDone(profile);
    } catch {
      setBusy(false);
      setError(s.shareOffline);
    }
  };
  return (
    <ShareModal onClose={() => onDone(null)} testId="profile-dialog" title={s.profileTitle}>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <label className={styles.field}>
          {s.displayName}
          <input
            autoFocus
            className={styles.input}
            data-testid="profile-name"
            maxLength={40}
            onChange={(event) => setName(event.target.value)}
            value={name}
          />
        </label>
        <div aria-label={s.colour} className={styles.colours} role="radiogroup">
          {PRESENCE_COLOURS.map((hex, index) => (
            <button
              aria-checked={colour === index}
              aria-label={`${s.colour} ${index + 1}`}
              className={styles.colour}
              key={hex}
              onClick={() => setColour(index)}
              role="radio"
              style={{ background: hex }}
              type="button"
            />
          ))}
        </div>
        {error ? <p className={styles.error}>{error}</p> : null}
        <div className={styles.actions}>
          <button className={libraryStyles.secondary} onClick={() => onDone(null)} type="button">
            {s.cancel}
          </button>
          <button className={libraryStyles.primary} data-testid="profile-continue" disabled={busy} type="submit">
            {s.continue}
          </button>
        </div>
      </form>
    </ShareModal>
  );
}

/** Copy text to the clipboard; false when the browser refuses. */
export async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    return false;
  }
}

/**
 * Settings → Account → "Name others see" (spec/collaboration.md §2.1): the
 * display name and colour shown to people on shared boards, changed with
 * the profile dialog. Only while the service has sharing on.
 */
export function NameOthersSee() {
  const p = PRESENCE_STRINGS[useStrings().lang];
  const sharing = useSharing();
  const [editing, setEditing] = useState(false);
  const enabled = sharing?.enabled === true;
  useEffect(() => {
    if (enabled) void getApp().account?.sharing.ensureProfile().catch(() => {});
  }, [enabled]);
  if (!enabled || !sharing) return null;
  const profile = sharing.profile ?? null;
  return (
    <div className={styles.nameOthersSee} data-testid="settings-profile">
      <span className={styles.nameOthersSeeLabel}>{p.nameOthersSee}</span>
      <span className={styles.nameOthersSeeValue}>
        {profile ? <Avatar colour={profile.colour} name={profile.displayName} /> : null}
        <span data-testid="settings-profile-name">{profile?.displayName ?? p.notSetYet}</span>
        <button className={styles.linkButton} data-testid="settings-profile-change" onClick={() => setEditing(true)} type="button">
          {p.change}
        </button>
      </span>
      <span className={styles.nameOthersSeeNote}>{p.nameOthersSeeNote}</span>
      {editing ? <ProfileDialog onDone={() => setEditing(false)} /> : null}
    </div>
  );
}
