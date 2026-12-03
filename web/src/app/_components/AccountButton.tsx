// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { CircleUser } from "lucide-react";
import { useState } from "react";
import { getApp } from "../_lib/store/account";
import { useAppState } from "../_lib/store/useStore";
import { useStrings } from "../_lib/i18n";
import { openSettings } from "../_lib/ui/dialogs";
import styles from "./account.module.css";
import { Popover } from "./ui/Popover";

type AccountButtonProps = {
  /** Class for the trigger button (the toolbar's icon button). */
  triggerClassName?: string;
};

/**
 * Where the app's source code is offered (AGPL-3.0 §13: users of a hosted
 * copy must be able to get the source of what they are using). Whoever runs
 * a changed copy sets NEXT_PUBLIC_SOURCE_URL to their own repository.
 */
export const SOURCE_URL = process.env.NEXT_PUBLIC_SOURCE_URL || "https://github.com/altugroup/altu-draw";

type SaveState = "saved" | "waiting" | "offline";

/**
 * The account menu (spec §14.6): who is signed in, whether everything has
 * reached the server, the source code link and sign-out.
 */
export function AccountButton({ triggerClassName }: AccountButtonProps) {
  const { blocked, failed, pending, user } = useAppState();
  /** "unsaved": the device holds changes the account does not have, and says so first. */
  const [confirming, setConfirming] = useState<false | "plain" | "unsaved">(false);
  const [checking, setChecking] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const { t } = useStrings();

  const state: SaveState = pending === 0 ? "saved" : blocked ? "offline" : "waiting";
  const status =
    state === "saved"
      ? "All changes saved to your account."
      : state === "offline"
        ? `Offline. ${pending} ${pending === 1 ? "change is" : "changes are"} kept on this device and sent when you reconnect.`
        : `Saving ${pending} ${pending === 1 ? "change" : "changes"}…`;

  /** Sends what can be sent, then asks: with a warning when something would be lost. */
  const askSignOut = async () => {
    setChecking(true);
    const unsaved = await getApp().unsavedBeforeSignOut().catch(() => 0);
    setChecking(false);
    setConfirming(unsaved > 0 ? "unsaved" : "plain");
  };

  const signOut = async () => {
    setLeaving(true);
    await getApp().signOut();
  };

  const trigger = (
    <span className={styles.accountTrigger}>
      <CircleUser aria-hidden="true" size={18} strokeWidth={2.6} />
      <span className={styles.accountDot} data-state={state} />
    </span>
  );

  return (
    <Popover
      ariaLabel="Account"
      panelClassName={styles.accountPanel}
      title="Account"
      trigger={trigger}
      triggerClassName={triggerClassName ?? styles.accountButton}
    >
      {(close: () => void) => (
        <>
      <p className={styles.accountHeading}>Signed in as</p>
      <p className={styles.accountEmail}>{user?.email || "your account"}</p>
      <p className={styles.accountStatus} data-state={state} data-testid="save-state">
        {status}
      </p>
      {failed > 0 ? (
        <p className={styles.accountStatus}>
          {failed} {failed === 1 ? "change" : "changes"} could not be saved to your account.
        </p>
      ) : null}
      <p className={styles.accountHint}>
        Your boards are saved to your account and open on every device you sign in on. This device keeps a
        copy, so you can keep working offline.
      </p>
      <button
        className={styles.accountSecondary}
        data-testid="open-settings"
        onClick={() => {
          close();
          openSettings("account");
        }}
        type="button"
      >
        {t.settings}…
      </button>
      <a className={styles.accountLink} href={SOURCE_URL} rel="noreferrer" target="_blank">
        Source code
      </a>
      {confirming === "unsaved" ? (
        <>
          <p className={styles.accountStatus} data-testid="sign-out-unsaved">
            {t.signOutUnsaved}
          </p>
          <div className={styles.accountRow}>
            <button
              className={styles.accountPrimary}
              data-testid="sign-out-export"
              disabled={leaving}
              onClick={() => {
                setConfirming(false);
                close();
                openSettings("export");
              }}
              type="button"
            >
              {t.signOutExport}
            </button>
            <button className={styles.accountSecondary} data-testid="sign-out-anyway" disabled={leaving} onClick={() => void signOut()} type="button">
              {t.signOutAnyway}
            </button>
          </div>
        </>
      ) : confirming ? (
        <>
          <p className={styles.accountStatus}>Signing out removes this device&apos;s copy of your boards.</p>
          <div className={styles.accountRow}>
            <button className={styles.accountPrimary} disabled={leaving} onClick={() => void signOut()} type="button">
              Sign out
            </button>
            <button className={styles.accountSecondary} disabled={leaving} onClick={() => setConfirming(false)} type="button">
              Cancel
            </button>
          </div>
        </>
      ) : (
        <button className={styles.accountSecondary} disabled={checking} onClick={() => void askSignOut()} type="button">
          Sign out…
        </button>
      )}
        </>
      )}
    </Popover>
  );
}
