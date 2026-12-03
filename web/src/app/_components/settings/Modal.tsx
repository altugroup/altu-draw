// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { X } from "lucide-react";
import { useEffect, useRef, type ReactNode } from "react";
import { legalLinks, type Lang, type Rich } from "../../_lib/i18n";
import styles from "./settings.module.css";

/** A modal dialog with a title and a close button; Escape and a click outside close it. */
export function Modal({
  children,
  closeLabel,
  onClose,
  testId,
  title,
}: {
  children: ReactNode;
  closeLabel: string;
  onClose: () => void;
  testId: string;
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
      data-palm-guard=""
      data-testid={testId}
      onClick={(event) => {
        if (event.target === ref.current) onClose();
      }}
      onClose={onClose}
      // The board listens for keys on the window; nothing typed here is for it.
      onKeyDown={(event) => event.stopPropagation()}
      ref={ref}
    >
      <div className={styles.frame}>
        <div className={styles.head}>
          <h2 className={styles.title}>{title}</h2>
          <button aria-label={closeLabel} className={styles.close} onClick={onClose} title={closeLabel} type="button">
            <X aria-hidden="true" size={18} />
          </button>
        </div>
        <div className={styles.body}>{children}</div>
      </div>
    </dialog>
  );
}

/** A sentence with Terms / Privacy links in it. Without a link target the words stay plain. */
export function RichText({ lang, parts }: { lang: Lang; parts: Rich }) {
  const links = legalLinks(lang);
  return (
    <>
      {parts.map((part, index) => {
        if (typeof part === "string") return part;
        const href = links[part.link];
        return href ? (
          <a href={href} key={index} rel="noreferrer" target="_blank">
            {part.text}
          </a>
        ) : (
          part.text
        );
      })}
    </>
  );
}

/** A six-digit code field. */
export function CodeField({ label, onChange, value }: { label: string; onChange: (value: string) => void; value: string }) {
  return (
    <label className={styles.label}>
      {label}
      <input
        aria-label={label}
        autoComplete="one-time-code"
        autoFocus
        className={`${styles.input} ${styles.codeInput}`}
        inputMode="numeric"
        maxLength={6}
        name="code"
        onChange={(event) => onChange(event.target.value.replace(/\D/g, "").slice(0, 6))}
        placeholder="000000"
        value={value}
      />
    </label>
  );
}
