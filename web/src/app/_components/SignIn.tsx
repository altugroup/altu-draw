// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useState } from "react";
import { legalLinks, useStrings } from "../_lib/i18n";
import { getApp } from "../_lib/store/account";
import { SOURCE_URL } from "./AccountButton";
import { RichText } from "./settings/Modal";
import styles from "./account.module.css";

/**
 * Sign-in (docs/PLAN.md §5 "Accounts"): type your email, get a 6-digit code
 * by email, type the code. The same two steps create the account the first
 * time.
 */
export function SignIn({ sessionEnded }: { sessionEnded: boolean }) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [step, setStep] = useState<"email" | "code">("email");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const { lang, t } = useStrings();
  // The terms line (checklist §H1) is about the service's own terms: shown
  // on Altu's hosted service, and on a self-hosted copy only when its
  // operator has set links to their own.
  const legal = legalLinks(lang);
  const showTerms = Boolean(legal.terms || legal.privacy);

  const address = email.trim();
  const digits = code.replace(/\D/g, "").slice(0, 6);

  const send = async () => {
    setBusy(true);
    setError(null);
    const problem = await getApp().auth.sendCode(address);
    setBusy(false);
    if (problem) {
      setError(friendly(problem));
      return;
    }
    setCode("");
    setStep("code");
  };

  const verify = async () => {
    setBusy(true);
    setError(null);
    const problem = await getApp().auth.verifyCode(address, digits);
    setBusy(false);
    if (problem) setError(friendly(problem));
  };

  return (
    <div className={styles.signPage}>
      <header className={styles.signHeader}>Altu Draw</header>
      <main className={styles.signMain}>
        {step === "email" ? (
          <form
            className={styles.signCard}
            onSubmit={(event) => {
              event.preventDefault();
              if (address && !busy) void send();
            }}
          >
            <h1 className={styles.signTitle}>Sign in</h1>
            <p className={styles.signText}>
              {sessionEnded
                ? "You were signed out. Sign in again to carry on — what you drew on this device is still here."
                : "Your boards are saved to your account and open on every device you sign in on."}
            </p>
            <label className={styles.signLabel}>
              Email
              <input
                autoComplete="email"
                autoFocus
                className={styles.signInput}
                inputMode="email"
                name="email"
                onChange={(event) => setEmail(event.target.value)}
                placeholder="you@example.com"
                required
                type="email"
                value={email}
              />
            </label>
            {error ? (
              <p className={styles.signError} role="alert">
                {error}
              </p>
            ) : null}
            {showTerms ? (
              <p className={styles.signTerms} data-testid="sign-in-terms">
                <RichText lang={lang} parts={t.signInTerms} />
              </p>
            ) : null}
            <button className={styles.signSubmit} disabled={!address || busy} type="submit">
              {busy ? "Sending…" : "Email me a code"}
            </button>
            <p className={styles.signFooter}>
              Altu Draw is open source.{" "}
              <a href={SOURCE_URL} rel="noreferrer" target="_blank">
                Source code
              </a>
            </p>
          </form>
        ) : (
          <form
            className={styles.signCard}
            onSubmit={(event) => {
              event.preventDefault();
              if (digits.length === 6 && !busy) void verify();
            }}
          >
            <h1 className={styles.signTitle}>Enter the code</h1>
            <p className={styles.signText}>
              We sent a 6-digit code to <strong>{address}</strong>. It works for 15 minutes.
            </p>
            <label className={styles.signLabel}>
              Code
              <input
                aria-label="Code"
                autoComplete="one-time-code"
                autoFocus
                className={`${styles.signInput} ${styles.signCode}`}
                inputMode="numeric"
                maxLength={6}
                name="code"
                onChange={(event) => setCode(event.target.value)}
                pattern="[0-9]{6}"
                placeholder="000000"
                value={digits}
              />
            </label>
            {error ? (
              <p className={styles.signError} role="alert">
                {error}
              </p>
            ) : null}
            <button className={styles.signSubmit} disabled={digits.length !== 6 || busy} type="submit">
              {busy ? "Signing in…" : "Sign in"}
            </button>
            <button
              className={styles.signBack}
              onClick={() => {
                setError(null);
                setStep("email");
              }}
              type="button"
            >
              Use another email
            </button>
          </form>
        )}
      </main>
    </div>
  );
}

/** Supabase's messages, in the app's words where they are common. */
function friendly(message: string): string {
  if (/expired|invalid/i.test(message)) return "That code is wrong or has expired. Check it, or ask for a new one.";
  if (/rate limit|security purposes|too many/i.test(message)) return "Too many tries. Wait a minute and try again.";
  if (/fetch|network|load failed/i.test(message)) return "No connection. Signing in needs the internet.";
  return message;
}
