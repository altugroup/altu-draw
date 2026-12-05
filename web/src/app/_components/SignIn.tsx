// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useState } from "react";
import { isHosted, legalLinks, useStrings } from "../_lib/i18n";
import { getApp } from "../_lib/store/account";
import { codeAfterInput } from "../_lib/signInCode";
import { AUTH_PROVIDERS } from "../_lib/store/auth";
import type { Provider } from "../_lib/store/oauth";
import { useAppState } from "../_lib/store/useStore";
import { SOURCE_URL } from "./AccountButton";
import { BrandMark, SQUIGGLE_PATH } from "./BrandMark";
import { ProviderButton } from "./ProviderButton";
import { RichText } from "./settings/Modal";
import styles from "./account.module.css";

/**
 * Seconds before "Send a new code" can be pressed: Supabase Auth's minimum
 * interval between two codes to one address (docs/SUPABASE-CLOUD-SETUP.md
 * §1.4, "Minimum interval per user", 60 s on the hosted service).
 */
export const RESEND_SECONDS = 60;

/** The board in the picture beside the form (an App Store screenshot's screen). */
const BOARD = "/signin/board";

/**
 * Sign-in (docs/PLAN.md §5 "Accounts"; spec §17.1): type your email, get a
 * 6-digit code by email, type the code. The same two steps create the
 * account the first time.
 *
 * Where the deployment offers them (NEXT_PUBLIC_AUTH_PROVIDERS), "Sign in
 * with Apple" and "Sign in with Google" stand above the email form as the
 * main way in. They are ordinary buttons drawn here: nothing of Apple's or
 * Google's is loaded, and nothing is asked of either until one is pressed.
 *
 * The page is a split: the product (headline, three benefits, a picture of a
 * board) on navy, the form beside it; stacked on a narrow screen.
 */
export function SignIn({ lead, sessionEnded }: { /** In place of "New here?" (a shared board's link, collaboration §1.4). */ lead?: string; sessionEnded: boolean }) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [step, setStep] = useState<"email" | "code">("email");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const { lang, t } = useStrings();
  const { signInProblem } = useAppState();
  const [leaving, setLeaving] = useState<Provider | null>(null);
  const [resendAt, setResendAt] = useState(0);
  const [now, setNow] = useState(() => Date.now());
  // The terms line (checklist §H1) is about the service's own terms: shown
  // on Altu's hosted service, and on a self-hosted copy only when its
  // operator has set links to their own.
  const legal = legalLinks(lang);
  const showTerms = Boolean(legal.terms || legal.privacy);
  // Where Altu made it and where it keeps the data are Altu's facts: a
  // self-hosted copy says neither.
  const hosted = isHosted();
  const hasProviders = AUTH_PROVIDERS.length > 0;

  const address = email.trim();
  const digits = code;
  const wait = Math.max(0, Math.ceil((resendAt - now) / 1000));

  // The countdown under the code, while there is one.
  useEffect(() => {
    if (step !== "code" || resendAt <= Date.now()) return;
    const timer = window.setInterval(() => {
      const at = Date.now();
      setNow(at);
      if (at >= resendAt) window.clearInterval(timer);
    }, 250);
    return () => window.clearInterval(timer);
  }, [step, resendAt]);

  const send = async () => {
    setBusy(true);
    setError(null);
    setNotice(null);
    getApp().auth.clearProblem();
    const problem = await getApp().auth.sendCode(address);
    setBusy(false);
    if (problem) {
      setError(friendly(problem));
      return;
    }
    setCode("");
    setNow(Date.now());
    setResendAt(Date.now() + RESEND_SECONDS * 1000);
    setStep("code");
  };

  const resend = async () => {
    setBusy(true);
    setError(null);
    setNotice(null);
    const problem = await getApp().auth.sendCode(address);
    setBusy(false);
    if (problem) {
      setError(friendly(problem));
      return;
    }
    setCode("");
    setNow(Date.now());
    setResendAt(Date.now() + RESEND_SECONDS * 1000);
    setNotice(t.signInResent);
  };

  /** Off to Apple or Google, by way of the Auth server; the page comes back to this address. */
  const leave = (provider: Provider) => {
    setError(null);
    setLeaving(provider);
    const problem = getApp().auth.startProvider(provider);
    if (problem) {
      setLeaving(null);
      setError(problem);
    }
  };

  // A provider sign-in that did not work is said here, until something else is tried.
  const providerProblem = signInProblem
    ? signInProblem.kind === "offline"
      ? "No connection. Signing in needs the internet."
      : t.signInFailed(signInProblem.provider === "apple" ? "Apple" : "Google")
    : null;
  const shown = error ?? providerProblem;

  const verify = async () => {
    setBusy(true);
    setError(null);
    setNotice(null);
    const problem = await getApp().auth.verifyCode(address, digits);
    setBusy(false);
    if (problem) setError(friendly(problem));
  };

  return (
    <div className={styles.signPage} data-testid="sign-in-page">
      <div className={styles.signBrand}>
        <BrandMark className={styles.signMark} size={32} />
        <span>Altu Draw</span>
      </div>
      <section className={styles.signPitch} aria-labelledby="sign-in-headline">
        <h1 className={styles.signHeadline} id="sign-in-headline">
          {t.signInHeadline}
        </h1>
        <ul className={styles.signBenefits} data-testid="sign-in-benefits">
          {t.signInBenefits.map((benefit) => (
            <li key={benefit}>
              <svg aria-hidden="true" className={styles.signTick} viewBox="160 280 700 480">
                <path d={SQUIGGLE_PATH} fill="none" stroke="currentColor" strokeLinecap="round" strokeLinejoin="round" strokeWidth="110" />
              </svg>
              {benefit}
            </li>
          ))}
        </ul>
      </section>
      <figure className={styles.signVisual} aria-hidden="true">
        <svg className={styles.signSwoosh} viewBox="160 300 700 420">
          <path d={SQUIGGLE_PATH} fill="none" pathLength={1} stroke="currentColor" strokeLinecap="round" strokeLinejoin="round" strokeWidth="44" />
        </svg>
        <picture>
          <source sizes="(min-width: 960px) 46vw, 92vw" srcSet={`${BOARD}-800.avif 800w, ${BOARD}-1280.avif 1280w`} type="image/avif" />
          <source sizes="(min-width: 960px) 46vw, 92vw" srcSet={`${BOARD}-800.webp 800w, ${BOARD}-1280.webp 1280w`} type="image/webp" />
          <img alt="" className={styles.signShot} decoding="async" height={600} loading="lazy" src={`${BOARD}-800.webp`} width={800} />
        </picture>
      </figure>

      <main className={styles.signSide}>
        {step === "email" ? (
          <form
            className={styles.signForm}
            onSubmit={(event) => {
              event.preventDefault();
              if (address && !busy) void send();
            }}
          >
            <h2 className={styles.signTitle}>{t.signInTitle}</h2>
            <p className={sessionEnded ? `${styles.signText} ${styles.signEnded}` : styles.signText} data-testid="sign-text">
              {sessionEnded ? t.signInSessionEnded : (lead ?? t.signInLead)}
            </p>
            {hasProviders ? (
              <div className={styles.signProviders} data-testid="sign-in-providers">
                {AUTH_PROVIDERS.map((provider) => (
                  <ProviderButton
                    disabled={busy || leaving !== null}
                    key={provider}
                    label={provider === "apple" ? t.signInApple : t.signInGoogle}
                    onClick={() => leave(provider)}
                    provider={provider}
                    testId={`sign-in-${provider}`}
                  />
                ))}
                {AUTH_PROVIDERS.includes("apple") ? (
                  <p className={styles.signNote} data-testid="sign-in-relay-note">
                    {t.signInRelayNote}
                  </p>
                ) : null}
                <p className={styles.signOr}>
                  <span>{t.signInOr}</span>
                </p>
              </div>
            ) : null}
            <label className={styles.signLabel}>
              {t.signInEmail}
              {/* "username", not "email": the account's sign-in name. Password
                  managers (Firefox/Zen, Safari, Chrome, 1Password) fill a
                  username-only form only when the field says so. */}
              <input
                autoComplete="username"
                autoFocus={!hasProviders}
                className={styles.signInput}
                inputMode="email"
                name="email"
                onChange={(event) => setEmail(event.target.value)}
                placeholder={t.signInEmailPlaceholder}
                required
                type="email"
                value={email}
              />
            </label>
            {shown ? (
              <p className={styles.signError} data-testid="sign-in-error" role="alert">
                {shown}
              </p>
            ) : null}
            <button
              className={hasProviders ? `${styles.signSubmit} ${styles.signSubmitQuiet}` : styles.signSubmit}
              data-testid="sign-submit"
              disabled={!address || busy}
              type="submit"
            >
              {busy ? t.sending : t.sendCode}
            </button>
            <Trust hosted={hosted} t={t} />
            {showTerms ? (
              <p className={styles.signTerms} data-testid="sign-in-terms">
                <RichText lang={lang} parts={t.signInTerms} />
              </p>
            ) : null}
          </form>
        ) : (
          <form
            className={styles.signForm}
            onSubmit={(event) => {
              event.preventDefault();
              if (digits.length === 6 && !busy) void verify();
            }}
          >
            <h2 className={styles.signTitle}>{t.signInCodeTitle}</h2>
            <p className={styles.signText} data-testid="sign-text">
              {t.signInCodeSent[0]}
              <strong>{address}</strong>
              {t.signInCodeSent[1]}
            </p>
            <CodeInput onChange={setCode} value={digits} />
            <p className={styles.signHint} data-testid="sign-spam-hint">
              {t.signInSpamHint}
            </p>
            {error ? (
              <p className={styles.signError} data-testid="sign-in-error" role="alert">
                {error}
              </p>
            ) : null}
            <button className={styles.signSubmit} data-testid="sign-submit" disabled={digits.length !== 6 || busy} type="submit">
              {busy ? t.signInSubmitting : t.signInSubmit}
            </button>
            <div className={styles.signCodeLinks}>
              <button className={styles.signBack} data-testid="sign-resend" disabled={wait > 0 || busy} onClick={() => void resend()} type="button">
                {wait > 0 ? t.signInResendIn(wait) : t.signInResend}
              </button>
              <button
                className={styles.signBack}
                data-testid="sign-back"
                onClick={() => {
                  setError(null);
                  setNotice(null);
                  setStep("email");
                }}
                type="button"
              >
                {t.signInOtherEmail}
              </button>
            </div>
            <p aria-live="polite" className={styles.signNotice} data-testid="sign-resent" role="status">
              {notice}
            </p>
          </form>
        )}
      </main>
    </div>
  );
}

/** Free to start; on Altu's own service, where it is made and kept; open source, with the link (§14.6). */
function Trust({ hosted, t }: { hosted: boolean; t: ReturnType<typeof useStrings>["t"] }) {
  return (
    <ul className={styles.signTrust} data-testid="sign-in-trust">
      <li data-tone="lime">{t.signInTrustFree}</li>
      {hosted ? <li data-tone="white">{t.signInTrustChalmers}</li> : null}
      {hosted ? <li data-tone="lavender">{t.signInTrustEu}</li> : null}
      <li data-tone="navy">
        {t.signInOpenSource}{" "}
        <a href={SOURCE_URL} rel="noreferrer" target="_blank">
          {t.sourceCode}
        </a>
      </li>
    </ul>
  );
}

/**
 * The six digits as six boxes. Underneath it is one ordinary field (so a
 * code can be pasted, filled from the keyboard's suggestion or by a password
 * manager); what arrives is read by codeAfterInput (digits only, a pasted
 * code replaces a half-typed one), and the highlighted box moves on with
 * each digit.
 */
function CodeInput({ onChange, value }: { onChange: (value: string) => void; value: string }) {
  const { t } = useStrings();
  const [focused, setFocused] = useState(false);
  const active = Math.min(value.length, 5);
  return (
    <div className={styles.signCodeBox} data-active={value.length} data-testid="sign-code-boxes">
      <div aria-hidden="true" className={styles.signCells}>
        {Array.from({ length: 6 }, (_, index) => (
          <span className={styles.signCell} data-active={focused && index === active ? "" : undefined} data-filled={index < value.length ? "" : undefined} key={index}>
            {value[index] ?? ""}
          </span>
        ))}
      </div>
      <input
        aria-label={t.code}
        autoComplete="one-time-code"
        autoFocus
        className={styles.signCodeInput}
        data-testid="sign-code"
        inputMode="numeric"
        name="code"
        onBlur={() => setFocused(false)}
        onChange={(event) => onChange(codeAfterInput(value, event.target.value))}
        onFocus={() => setFocused(true)}
        onSelect={(event) => {
          // The caret stays after the last digit, as the boxes show.
          const field = event.currentTarget;
          const end = field.value.length;
          if (field.selectionStart !== end || field.selectionEnd !== end) field.setSelectionRange(end, end);
        }}
        spellCheck={false}
        type="text"
        value={value}
      />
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
